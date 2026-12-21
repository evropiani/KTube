#if canImport(AVFoundation)
import AVFoundation
import Foundation
#if canImport(UIKit)
import UIKit
#endif

/**
 * Plays a video from YouTube's plain files (see DashHLS): AVPlayer gets a
 * master playlist made on the phone, and each size's playlist is made from
 * that file's index (one small byte range, fetched once).
 *
 * Normally everything comes from KTube's own loader through a small web
 * server on the phone (LocalServer, PieceLoader): the pieces are fetched a
 * few ahead, in parallel, and sent again when YouTube's server is slow to
 * answer, and the player only ever waits on the phone. When that server
 * isn't running (or a video failed through it), the playlists come through
 * a resource loader under a scheme of KTube's own and AVPlayer fetches the
 * pieces from YouTube as byte ranges itself.
 *
 * AirPlay can't reach either: what's sent to a TV uses YouTube's HLS link as
 * it is. A dubbed video's languages are the master's audio choices, one
 * playlist each (named by DashHLS.key).
 */
public final class FilesPlayback: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    public static let shared = FilesPlayback()
    public static let scheme = "ktube-files"

    private struct Entry {
        let master: String
        let formats: [String: StreamFormat]
        let userAgent: String
        let created: Date
        /** Played through the loader on the phone (else straight from YouTube). */
        let local: Bool
    }

    struct Index: Sendable {
        let initRange: ClosedRange<Int64>
        let segments: [DashHLS.Segment]
    }

    private let queue = DispatchQueue(label: "ktube.files-playback")
    private let lock = NSLock()
    private var entries: [String: Entry] = [:]
    /** Each file's index, fetched once, by "token/key". */
    private var indexes: [String: Task<Index, Error>] = [:]
    private let session = FilesPlayback.makeSession()
    /** For the same request again when the first hangs: its own connections. */
    private let spare = FilesPlayback.makeSession()
    let loader = PieceLoader()
    private var server: LocalServer!

    override init() {
        super.init()
        server = LocalServer { [weak self] request in
            await self?.serve(request) ?? .status(404)
        }
        #if canImport(UIKit)
        NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: nil) { [weak self] _ in
            self?.server.check()
        }
        #endif
    }

    private static func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.timeoutIntervalForRequest = 10
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }

    /** Starts the loader's server on the phone (at launch, so it's ready by the first video). */
    public func startServer() {
        server.start()
    }

    /** The loader's server is listening. */
    public var serverReady: Bool { server.port != nil }

    /** How fast the loader's pieces came in lately (bits per second). */
    public var loaderSpeed: Double? { loader.meter.bitsPerSecond() }

    /**
     * An asset playing [info] from its files, starting on the biggest size
     * up to [maxShortSide] (nil: 1080p), without the sizes above [dropAbove]
     * and below [dropBelow] if given; [single]: that size only. A dubbed
     * video starts in the language [audio] asks for. Through the loader on
     * the phone, fetching ahead from [from] seconds, unless [direct] or the
     * loader isn't running. Nil when the video can't be played this way.
     */
    public func asset(for info: StreamInfo, maxShortSide: Int?, dropAbove: Int? = nil, dropBelow: Int? = nil, single: Bool = false, audio: HLSMaster.AudioPreference = .original, from: Double = 0, direct: Bool = false) -> AVURLAsset? {
        guard let choice = DashHLS.choice(info) else { return nil }
        let port = direct ? nil : server.port
        let local = port != nil
        let token = UUID().uuidString.lowercased()
        var formats: [String: StreamFormat] = [:]
        for f in choice.videos + choice.audios { formats[DashHLS.key(f, in: choice)] = f }
        let master = DashHLS.masterPlaylist(choice, maxShortSide: maxShortSide, dropAbove: dropAbove, dropBelow: dropBelow, single: single, audio: audio) { f in
            // The loader's playlists sit next to the master; the others under KTube's scheme.
            local ? "\(DashHLS.key(f, in: choice)).m3u8" : "\(Self.scheme)://local/\(token)/\(DashHLS.key(f, in: choice)).m3u8"
        }
        let agent = info.client.streamUserAgent
        var gone: Set<String> = []
        lock.withLock {
            // Links last hours; only the latest few are worth keeping.
            if entries.count > 48 {
                gone = Set(entries.sorted { $0.value.created < $1.value.created }.prefix(entries.count - 32).map(\.key))
                for key in gone { entries[key] = nil }
                indexes = indexes.filter { !gone.contains(String($0.key.prefix { $0 != "/" })) }
            }
            entries[token] = Entry(master: master, formats: formats, userAgent: agent, created: Date(), local: local)
        }
        if !gone.isEmpty { loader.forget(tokens: gone) }
        // The first size's playlist and the audio's are made at once, before AVPlayer asks,
        // and through the loader their first pieces are fetched too.
        let known = formats
        var first: [String] = []
        if let uri = DashHLS.variantURIs(master).first, let key = Self.itag(uri) { first.append(key) }
        first.append(DashHLS.key(DashHLS.startAudio(choice, preference: audio), in: choice))
        for key in first {
            Task.detached { [weak self] in
                guard let self, let index = try? await self.index(token: token, key: key), local,
                      let format = known[key] else { return }
                let n = DashHLS.piece(at: from, in: index.segments)
                self.loader.warm(from: n, of: Self.source(format, key: key, agent: agent, index: index), token: token, key: key, count: 2)
            }
        }
        if let port {
            return AVURLAsset(url: URL(string: "http://127.0.0.1:\(port)/\(token)/master.m3u8")!)
        }
        let url = URL(string: "\(Self.scheme)://local/\(token)/master.m3u8")!
        let asset = AVURLAsset(url: url, options: [AVURLAssetHTTPUserAgentKey: agent])
        asset.resourceLoader.setDelegate(self, queue: queue)
        return asset
    }

    /** The item plays from YouTube's files (through the loader or not). */
    public static func isFiles(_ item: AVPlayerItem?) -> Bool {
        guard let url = (item?.asset as? AVURLAsset)?.url else { return false }
        return url.scheme == scheme || isLocal(url)
    }

    /** The item plays through KTube's loader on the phone. */
    public static func isServed(_ item: AVPlayerItem?) -> Bool {
        guard let url = (item?.asset as? AVURLAsset)?.url else { return false }
        return isLocal(url)
    }

    public static func isLocal(_ url: URL) -> Bool {
        url.scheme == "http" && url.host == "127.0.0.1"
    }

    static func itag(_ uri: String) -> String? {
        guard let last = uri.split(separator: "/").last, last.hasSuffix(".m3u8") else { return nil }
        return String(last.dropLast(5))
    }

    private static func source(_ format: StreamFormat, key: String, agent: String, index: Index) -> PieceLoader.Source {
        PieceLoader.Source(url: format.url, agent: agent, initRange: index.initRange, segments: index.segments, name: "itag \(key)")
    }

    // ------------------------------------------------------- the indexes --

    /** A file's index (fetched once, shared by whoever asks meanwhile). */
    func index(token: String, key: String) async throws -> Index {
        let id = token + "/" + key
        let task: Task<Index, Error> = try lock.withLock {
            if let running = indexes[id] { return running }
            guard let entry = entries[token], let format = entry.formats[key] else {
                throw NSError(domain: NSURLErrorDomain, code: NSURLErrorFileDoesNotExist)
            }
            let agent = entry.userAgent
            let local = entry.local
            let task = Task { try await self.loadIndex(format, agent: agent, token: token, key: key, keepHeader: local) }
            indexes[id] = task
            return task
        }
        do {
            return try await task.value
        } catch {
            // Asked again later, it's fetched again.
            lock.withLock { if indexes[id] == task { indexes[id] = nil } }
            throw error
        }
    }

    private func loadIndex(_ format: StreamFormat, agent: String, token: String, key: String, keepHeader: Bool) async throws -> Index {
        guard let indexRange = format.indexRange, let initRange = format.initRange else {
            throw NSError(domain: NSURLErrorDomain, code: NSURLErrorCannotParseResponse, userInfo: [NSLocalizedDescriptionKey: "The video has no index."])
        }
        // The header and the index sit side by side at the file's start: for
        // the loader, one request brings both.
        let low = min(initRange.lowerBound, indexRange.lowerBound)
        let high = max(initRange.upperBound, indexRange.upperBound)
        let together = keepHeader && high - low < 512 << 10
        let range = together ? low...high : indexRange
        var failure: Error = NSError(domain: NSURLErrorDomain, code: NSURLErrorCannotParseResponse, userInfo: [NSLocalizedDescriptionKey: "The video's index couldn't be read."])
        var result: Index?
        let began = Date()
        var note = ""
        for attempt in 0..<2 {
            do {
                var request = URLRequest(url: format.url)
                request.setValue(agent, forHTTPHeaderField: "User-Agent")
                request.setValue("bytes=\(range.lowerBound)-\(range.upperBound)", forHTTPHeaderField: "Range")
                // Some of these hang for seconds while the same request sent again answers.
                let answer = try await Hedged.data(for: request, first: session, second: spare, after: 1.5)
                let data = answer.data
                let status = (answer.response as? HTTPURLResponse)?.statusCode ?? 0
                note = "answer \(status)\(answer.second ? " to the second request" : ""), \(data.count) bytes"
                guard status == 206 || status == 200 else {
                    failure = NSError(domain: NSURLErrorDomain, code: status == 403 ? NSURLErrorNoPermissionsToReadFile : NSURLErrorBadServerResponse, userInfo: [NSLocalizedDescriptionKey: "YouTube answered \(status)."])
                    if status == 403 { break }
                    continue
                }
                // A 200 is the whole file from its start.
                let base = status == 200 ? Int64(0) : range.lowerBound
                func slice(_ r: ClosedRange<Int64>) -> Data? {
                    let a = Int(r.lowerBound - base), b = Int(r.upperBound - base) + 1
                    guard a >= 0, b <= data.count, a < b else { return nil }
                    return data.subdata(in: a..<b)
                }
                if let bytes = slice(indexRange), let segments = DashHLS.segments(index: bytes, start: indexRange.lowerBound), !segments.isEmpty {
                    result = Index(initRange: initRange, segments: segments)
                    note += ", \(segments.count) pieces"
                    if together, let header = slice(initRange) {
                        loader.put(header, token: token, key: key, n: -1)
                        note += " and the header"
                    }
                } else {
                    note += ", no index in it"
                }
                break
            } catch {
                failure = error
                note = "\((error as NSError).domain) \((error as NSError).code)"
                if attempt == 0 { continue }
            }
        }
        PlaybackEvents.shared.note("files: itag \(key) index: \(note), \(Int(Date().timeIntervalSince(began) * 1000)) ms")
        guard let result else { throw failure }
        return result
    }

    // ------------------------------------------------- the loader's server --

    private func serve(_ request: LocalServer.Request) async -> LocalServer.Response {
        let parts = request.path.split(separator: "/").map(String.init)
        guard parts.count >= 2, let entry = lock.withLock({ entries[parts[0]] }) else { return .status(404) }
        let token = parts[0]
        if parts.count == 2 {
            if parts[1] == "master.m3u8" { return .playlist(entry.master) }
            guard let key = Self.itag(parts[1]), entry.formats[key] != nil else { return .status(404) }
            do {
                let index = try await index(token: token, key: key)
                return .playlist(DashHLS.localMediaPlaylist(folder: key, segments: index.segments))
            } catch {
                return .status(Self.status(error))
            }
        }
        let key = parts[1]
        guard parts.count == 3, let format = entry.formats[key] else { return .status(404) }
        let name = parts[2]
        guard let n = name == "init.mp4" ? -1 : (name.hasSuffix(".mp4") ? Int(name.dropLast(4)) : nil) else { return .status(404) }
        do {
            let index = try await index(token: token, key: key)
            guard n < index.segments.count else { return .status(404) }
            let audio = !format.hasVideo
            let data = try await loader.piece(n, of: Self.source(format, key: key, agent: entry.userAgent, index: index), token: token, key: key, ahead: audio ? 3 : 4)
            return LocalServer.Response(status: 200, type: audio ? "audio/mp4" : "video/mp4", body: data)
        } catch {
            return .status(Self.status(error))
        }
    }

    private static func status(_ error: Error) -> Int {
        if let failure = error as? PieceLoader.Failure { return failure.httpStatus }
        switch (error as NSError).code {
        case NSURLErrorNoPermissionsToReadFile: return 403
        case NSURLErrorFileDoesNotExist: return 404
        case NSURLErrorTimedOut: return 504
        default: return 502
        }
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
        guard let key = Self.itag(parts[1]), let format = entry.formats[key] else {
            loadingRequest.finishLoading(with: NSError(domain: NSURLErrorDomain, code: NSURLErrorFileDoesNotExist))
            return true
        }
        Task {
            do {
                let index = try await self.index(token: token, key: key)
                let text = DashHLS.mediaPlaylist(url: format.url, initRange: index.initRange, segments: index.segments)
                self.queue.async { self.respond(loadingRequest, text) }
            } catch {
                self.queue.async {
                    guard !loadingRequest.isCancelled, !loadingRequest.isFinished else { return }
                    loadingRequest.finishLoading(with: error)
                }
            }
        }
        return true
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
