import AVFoundation
import Foundation

/**
 * Hands AVPlayer YouTube's HLS master playlist with the version KTube wants
 * to start with at the top, and the audio language it wants as the default
 * (see HLSMaster). Only the master playlist comes
 * through here, under a scheme of KTube's own; the versions' playlists and
 * the video itself are plain links to YouTube that AVPlayer fetches as usual.
 *
 * AirPlay can't follow a scheme of KTube's own, so what's sent to a TV uses
 * YouTube's link as it is (see `plainAsset`).
 */
final class HLSRewriter: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    static let shared = HLSRewriter()
    static let scheme = "ktube-hls"

    private struct Entry {
        let url: URL
        let maxShortSide: Int?
        let dropAbove: Int?
        let audio: HLSMaster.AudioPreference
        let userAgent: String
    }

    private let queue = DispatchQueue(label: "ktube.hls-rewriter")
    private let lock = NSLock()
    private var entries: [String: Entry] = [:]
    private var tasks: [ObjectIdentifier: URLSessionDataTask] = [:]
    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.timeoutIntervalForRequest = 15
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }()

    /**
     * An asset that starts on the best H.264 version up to [maxShortSide]
     * (nil: 1080p), without the versions above [dropAbove] if given.
     */
    func asset(for url: URL, maxShortSide: Int?, dropAbove: Int? = nil, audio: HLSMaster.AudioPreference = .original, userAgent: String) -> AVURLAsset {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false), components.scheme == "https" else {
            return Self.plainAsset(for: url, userAgent: userAgent)
        }
        components.scheme = Self.scheme
        guard let custom = components.url else { return Self.plainAsset(for: url, userAgent: userAgent) }
        lock.withLock {
            // Stream links are good for hours; only the latest few are worth keeping.
            if entries.count > 64 { entries.removeAll() }
            entries[custom.absoluteString] = Entry(url: url, maxShortSide: maxShortSide, dropAbove: dropAbove, audio: audio, userAgent: userAgent)
        }
        let asset = AVURLAsset(url: custom, options: [AVURLAssetHTTPUserAgentKey: userAgent])
        asset.resourceLoader.setDelegate(self, queue: queue)
        return asset
    }

    static func plainAsset(for url: URL, userAgent: String) -> AVURLAsset {
        AVURLAsset(url: url, options: [AVURLAssetHTTPUserAgentKey: userAgent])
    }

    static func isRewritten(_ item: AVPlayerItem?) -> Bool {
        (item?.asset as? AVURLAsset)?.url.scheme == scheme
    }

    // ---------------------------------------------------- the resource loader --

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest) -> Bool {
        guard let url = loadingRequest.request.url, url.scheme == Self.scheme,
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return false }
        components.scheme = "https"
        guard let real = components.url else { return false }
        let entry = lock.withLock { entries[url.absoluteString] }
        var request = URLRequest(url: entry?.url ?? real)
        if let agent = entry?.userAgent { request.setValue(agent, forHTTPHeaderField: "User-Agent") }
        let key = ObjectIdentifier(loadingRequest)
        let task = session.dataTask(with: request) { [weak self] data, response, error in
            self?.queue.async {
                guard let self else { return }
                self.lock.withLock { _ = self.tasks.removeValue(forKey: key) }
                guard !loadingRequest.isCancelled, !loadingRequest.isFinished else { return }
                if let error {
                    PlaybackEvents.shared.note("HLS playlist: \((error as NSError).domain) \((error as NSError).code)")
                    loadingRequest.finishLoading(with: error)
                    return
                }
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                if status != 200 { PlaybackEvents.shared.note("HLS playlist: answer \(status)") }
                guard status == 200, let data else {
                    loadingRequest.finishLoading(with: NSError(domain: NSURLErrorDomain, code: status == 403 ? NSURLErrorNoPermissionsToReadFile : NSURLErrorBadServerResponse, userInfo: [NSLocalizedDescriptionKey: "YouTube answered \(status)."]))
                    return
                }
                var body = data
                if let text = String(data: data, encoding: .utf8), HLSMaster.isMaster(text) {
                    body = Data(HLSMaster.preferring(text, maxShortSide: entry?.maxShortSide, dropAbove: entry?.dropAbove, audio: entry?.audio ?? .original).utf8)
                }
                if let info = loadingRequest.contentInformationRequest {
                    info.contentType = "public.m3u-playlist"
                    info.contentLength = Int64(body.count)
                    info.isByteRangeAccessSupported = false
                }
                loadingRequest.dataRequest?.respond(with: body)
                loadingRequest.finishLoading()
            }
        }
        lock.withLock { tasks[key] = task }
        task.resume()
        return true
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, didCancel loadingRequest: AVAssetResourceLoadingRequest) {
        let task = lock.withLock { tasks.removeValue(forKey: ObjectIdentifier(loadingRequest)) }
        task?.cancel()
    }
}

/**
 * Where a video plays from, in the order they're tried: when one fails, or
 * stops loading, the player goes on with the next from where it was.
 */
enum StreamSource: Int, Comparable {
    /** YouTube's plain files, through playlists made on the phone (FilesPlayback). */
    case files
    /** YouTube's HLS playlist, with the size to start on first (HLSRewriter). */
    case hls
    /** YouTube's HLS playlist as it is. */
    case plainHLS

    static func < (a: StreamSource, b: StreamSource) -> Bool { a.rawValue < b.rawValue }

    /** The one to try after this, for a stream that has (or hasn't) an HLS playlist. */
    func next(hasHLS: Bool) -> StreamSource? {
        guard hasHLS else { return nil }
        switch self {
        case .files: return .hls
        case .hls: return .plainHLS
        case .plainHLS: return nil
        }
    }
}
