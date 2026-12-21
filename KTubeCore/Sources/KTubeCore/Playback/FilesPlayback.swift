#if canImport(AVFoundation)
import AVFoundation
import Foundation

/**
 * Plays a video from YouTube's plain files (see DashHLS): AVPlayer gets a
 * master playlist made on the phone under a scheme of KTube's own, and asks
 * here for each size's playlist, which is made from that file's index (one
 * small byte range, fetched once). The pieces themselves are byte ranges
 * AVPlayer fetches from YouTube as usual.
 *
 * AirPlay can't follow a scheme of KTube's own: what's sent to a TV uses
 * YouTube's HLS link as it is. A dubbed video's languages are the master's
 * audio choices, one playlist each (named by DashHLS.key).
 */
public final class FilesPlayback: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    public static let shared = FilesPlayback()
    public static let scheme = "ktube-files"

    private struct Entry {
        let master: String
        let formats: [String: StreamFormat]
        let userAgent: String
        let created: Date
    }

    private let queue = DispatchQueue(label: "ktube.files-playback")
    private let lock = NSLock()
    private var entries: [String: Entry] = [:]
    /** Playlists made already, by "token/itag". */
    private var playlists: [String: String] = [:]
    /** Requests waiting for a playlist being made. */
    private var waiting: [String: [AVAssetResourceLoadingRequest]] = [:]
    private let session = FilesPlayback.makeSession()
    /** For the same request again when the first hangs: its own connections. */
    private let spare = FilesPlayback.makeSession()

    private static func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.timeoutIntervalForRequest = 10
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }

    /**
     * An asset playing [info] from its files, starting on the biggest size
     * up to [maxShortSide] (nil: 1080p), without the sizes above [dropAbove]
     * and below [dropBelow] if given; [single]: that size only. A dubbed
     * video starts in the language [audio] asks for. Nil when the video can't
     * be played this way.
     */
    public func asset(for info: StreamInfo, maxShortSide: Int?, dropAbove: Int? = nil, dropBelow: Int? = nil, single: Bool = false, audio: HLSMaster.AudioPreference = .original) -> AVURLAsset? {
        guard let choice = DashHLS.choice(info) else { return nil }
        let token = UUID().uuidString.lowercased()
        var formats: [String: StreamFormat] = [:]
        for f in choice.videos + choice.audios { formats[DashHLS.key(f, in: choice)] = f }
        let master = DashHLS.masterPlaylist(choice, maxShortSide: maxShortSide, dropAbove: dropAbove, dropBelow: dropBelow, single: single, audio: audio) { f in
            "\(Self.scheme)://local/\(token)/\(DashHLS.key(f, in: choice)).m3u8"
        }
        let agent = info.client.streamUserAgent
        lock.withLock {
            // Links last hours; only the latest few are worth keeping.
            if entries.count > 48 {
                let old = entries.sorted { $0.value.created < $1.value.created }.prefix(entries.count - 32).map(\.key)
                for key in old {
                    entries[key] = nil
                    playlists = playlists.filter { !$0.key.hasPrefix(key + "/") }
                }
            }
            entries[token] = Entry(master: master, formats: formats, userAgent: agent, created: Date())
        }
        // The first size's playlist and the audio's are made at once, before AVPlayer asks.
        if let first = DashHLS.variantURIs(master).first, let itag = Self.itag(first) {
            prepare(token: token, itag: itag)
        }
        prepare(token: token, itag: DashHLS.key(DashHLS.startAudio(choice, preference: audio), in: choice))
        let url = URL(string: "\(Self.scheme)://local/\(token)/master.m3u8")!
        let asset = AVURLAsset(url: url, options: [AVURLAssetHTTPUserAgentKey: agent])
        asset.resourceLoader.setDelegate(self, queue: queue)
        return asset
    }

    public static func isFiles(_ item: AVPlayerItem?) -> Bool {
        (item?.asset as? AVURLAsset)?.url.scheme == scheme
    }

    static func itag(_ uri: String) -> String? {
        guard let last = uri.split(separator: "/").last, last.hasSuffix(".m3u8") else { return nil }
        return String(last.dropLast(5))
    }

    // ---------------------------------------------------- the resource loader --

    public func resourceLoader(_ resourceLoader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest) -> Bool {
        guard let url = loadingRequest.request.url, url.scheme == Self.scheme else { return false }
        let parts = url.path.split(separator: "/").map(String.init)
        guard parts.count == 2, let entry = lock.withLock({ entries[parts[0]] }) else {
            loadingRequest.finishLoading(with: NSError(domain: NSURLErrorDomain, code: NSURLErrorFileDoesNotExist))
            return true
        }
        let token = parts[0]
        if parts[1] == "master.m3u8" {
            respond(loadingRequest, entry.master)
            return true
        }
        guard let itag = Self.itag(parts[1]), entry.formats[itag] != nil else {
            loadingRequest.finishLoading(with: NSError(domain: NSURLErrorDomain, code: NSURLErrorFileDoesNotExist))
            return true
        }
        let key = token + "/" + itag
        // Checked and queued in one go, so a playlist finished in between isn't missed.
        let made: String? = lock.withLock {
            if let made = playlists[key] { return made }
            waiting[key, default: []].append(loadingRequest)
            return nil
        }
        if let made {
            respond(loadingRequest, made)
            return true
        }
        prepare(token: token, itag: itag)
        return true
    }

    public func resourceLoader(_ resourceLoader: AVAssetResourceLoader, didCancel loadingRequest: AVAssetResourceLoadingRequest) {
        lock.withLock {
            for (key, list) in waiting {
                waiting[key] = list.filter { $0 !== loadingRequest }
            }
        }
    }

    private func respond(_ request: AVAssetResourceLoadingRequest, _ text: String) {
        guard !request.isCancelled, !request.isFinished else { return }
        let body = Data(text.utf8)
        if let info = request.contentInformationRequest {
            info.contentType = "public.m3u-playlist"
            info.contentLength = Int64(body.count)
            info.isByteRangeAccessSupported = false
        }
        request.dataRequest?.respond(with: body)
        request.finishLoading()
    }

    /** Makes a format's playlist (once): fetches its index, then answers whoever waits for it. */
    private func prepare(token: String, itag: String) {
        let key = token + "/" + itag
        let start: (StreamFormat, String)? = lock.withLock {
            guard playlists[key] == nil, !inflight.contains(key), let entry = entries[token], let format = entry.formats[itag] else { return nil }
            inflight.insert(key)
            return (format, entry.userAgent)
        }
        guard let start, let index = start.0.indexRange, let initRange = start.0.initRange else { return }
        let (format, agent) = start
        Task.detached { [weak self] in
            guard let self else { return }
            var result: Result<String, Error> = .failure(NSError(domain: NSURLErrorDomain, code: NSURLErrorCannotParseResponse, userInfo: [NSLocalizedDescriptionKey: "The video's index couldn't be read."]))
            let began = Date()
            var note = ""
            for attempt in 0..<2 {
                do {
                    var request = URLRequest(url: format.url)
                    request.setValue(agent, forHTTPHeaderField: "User-Agent")
                    request.setValue("bytes=\(index.lowerBound)-\(index.upperBound)", forHTTPHeaderField: "Range")
                    // Some of these hang for seconds while the same request sent again answers.
                    let answer = try await Hedged.data(for: request, first: self.session, second: self.spare, after: 1.5)
                    let (data, response) = (answer.data, answer.response)
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                    note = "answer \(status)\(answer.second ? " to the second request" : ""), \(data.count) bytes"
                    guard status == 206 || status == 200 else {
                        result = .failure(NSError(domain: NSURLErrorDomain, code: status == 403 ? NSURLErrorNoPermissionsToReadFile : NSURLErrorBadServerResponse, userInfo: [NSLocalizedDescriptionKey: "YouTube answered \(status)."]))
                        if status == 403 { break }
                        continue
                    }
                    // A 200 is the whole file from its start: the index is at its own place in it.
                    let bytes = status == 200 ? data.subdata(in: Int(index.lowerBound)..<min(data.count, Int(index.upperBound) + 1)) : data
                    if let segments = DashHLS.segments(index: bytes, start: index.lowerBound), !segments.isEmpty {
                        result = .success(DashHLS.mediaPlaylist(url: format.url, initRange: initRange, segments: segments))
                        note += ", \(segments.count) pieces"
                    } else {
                        note += ", no index in it"
                    }
                    break
                } catch {
                    result = .failure(error)
                    note = "\((error as NSError).domain) \((error as NSError).code)"
                    if attempt == 0 { continue }
                }
            }
            let ms = Int(Date().timeIntervalSince(began) * 1000)
            PlaybackEvents.shared.note("files: itag \(itag) index: \(note), \(ms) ms")
            self.finish(key, result)
        }
    }

    private var inflight: Set<String> = []

    private func finish(_ key: String, _ result: Result<String, Error>) {
        let list: [AVAssetResourceLoadingRequest] = lock.withLock {
            inflight.remove(key)
            if case .success(let text) = result { playlists[key] = text }
            return waiting.removeValue(forKey: key) ?? []
        }
        queue.async {
            for request in list where !request.isCancelled && !request.isFinished {
                switch result {
                case .success(let text): self.respond(request, text)
                case .failure(let error): request.finishLoading(with: error)
                }
            }
        }
    }
}

extension DashHLS {
    /** The URIs of a master playlist's versions, in order. */
    static func variantURIs(_ master: String) -> [String] {
        let lines = master.split(separator: "\n").map(String.init)
        var out: [String] = []
        for (i, line) in lines.enumerated() where line.hasPrefix("#EXT-X-STREAM-INF:") && i + 1 < lines.count {
            out.append(lines[i + 1])
        }
        return out
    }
}
#endif
