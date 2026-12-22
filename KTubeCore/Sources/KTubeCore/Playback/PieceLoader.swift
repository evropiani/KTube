#if canImport(AVFoundation)
import Foundation

/**
 * Fetches a video's pieces (byte ranges of YouTube's files) for the local
 * server, so AVPlayer gets them from the phone itself:
 *
 * - a few pieces past the one the player asks for are fetched at once, in
 *   parallel, so the next one is usually there before it's asked for;
 * - a request with no answer after 2 seconds, or that stops coming in for
 *   3, is sent again over connections of its own, for the part still
 *   missing; whichever finishes first is used;
 * - a piece that fails is asked for again (up to 4 times) before the
 *   player hears of it;
 * - how fast pieces come in is measured here, since the player itself only
 *   sees the phone serving them (see SpeedMeter).
 */
final class PieceLoader: @unchecked Sendable {
    struct Source: Sendable {
        let url: URL
        let agent: String
        let initRange: ClosedRange<Int64>
        let segments: [DashHLS.Segment]
        /** For the log: "itag 137". */
        let name: String
    }

    enum Failure: LocalizedError {
        case status(Int)
        case short(Int, Int)
        case timedOut

        var errorDescription: String? {
            switch self {
            case .status(let status): return "YouTube answered \(status)."
            case .short(let got, let wanted): return "Only \(got) of \(wanted) bytes came."
            case .timedOut: return "The piece took too long."
            }
        }

        var httpStatus: Int {
            if case .status(let status) = self, status == 403 || status == 404 || status == 410 { return 403 }
            return 502
        }
    }

    /** Pieces kept in memory at most, in bytes: those already handed over go first. */
    static let budget = 64 << 20
    /** Pieces fetched at once ahead of what the player asked for, all videos together. */
    static let parallel = 6

    let meter = SpeedMeter()
    private let lanes = [Lane(), Lane()]
    private let lock = NSLock()
    private var cache: [String: Cached] = [:]
    private var cachedBytes = 0
    private var inflight: [String: Inflight] = [:]
    private var serial = 0

    private struct Cached {
        let data: Data
        var used: Date
        var served: Bool
    }

    private struct Inflight {
        let task: Task<Data, Error>
        let serial: Int
        let token: String
        let key: String
        let n: Int
        /** The player asked for it (a piece fetched only ahead may be called off). */
        var wanted: Bool
    }

    private static func id(_ token: String, _ key: String, _ n: Int) -> String {
        "\(token)/\(key)/\(n)"
    }

    /** A piece already at hand (the header comes with the index). */
    func put(_ data: Data, token: String, key: String, n: Int) {
        lock.withLock { store(Self.id(token, key, n), data) }
    }

    /**
     * Piece [n] of a file ([n] -1: its header), from memory or fetched now;
     * the [ahead] pieces after it are fetched meanwhile.
     */
    func piece(_ n: Int, of source: Source, token: String, key: String, ahead: Int) async throws -> Data {
        let id = Self.id(token, key, n)
        let found: Data? = lock.withLock {
            guard var hit = cache[id] else { return nil }
            hit.used = Date()
            hit.served = true
            cache[id] = hit
            return hit.data
        }
        if let found {
            prefetch(after: n, of: source, token: token, key: key, ahead: ahead)
            return found
        }
        let task: Task<Data, Error> = lock.withLock {
            if var running = inflight[id] {
                running.wanted = true
                inflight[id] = running
                return running.task
            }
            return start(n, of: source, token: token, key: key, wanted: true)
        }
        prefetch(after: n, of: source, token: token, key: key, ahead: ahead)
        let data = try await task.value
        lock.withLock {
            if var hit = cache[id] {
                hit.served = true
                cache[id] = hit
            }
        }
        return data
    }

    /** Fetches pieces from [n] on ahead of the player (at the start, or where it will start). */
    func warm(from n: Int, of source: Source, token: String, key: String, count: Int) {
        prefetch(after: n - 1, of: source, token: token, key: key, ahead: count)
    }

    /** Forgets what belongs to players gone long ago. */
    func forget(tokens: Set<String>) {
        lock.withLock {
            for (id, running) in inflight where tokens.contains(running.token) {
                running.task.cancel()
                inflight[id] = nil
            }
            for (id, piece) in cache where tokens.contains(String(id.prefix { $0 != "/" })) {
                cachedBytes -= piece.data.count
                cache[id] = nil
            }
        }
    }

    // --------------------------------------------------------- the queue --

    /** Call with the lock held. */
    private func start(_ n: Int, of source: Source, token: String, key: String, wanted: Bool) -> Task<Data, Error> {
        let id = Self.id(token, key, n)
        serial += 1
        let mine = serial
        let range: ClosedRange<Int64> = n < 0 ? source.initRange
            : source.segments[n].offset...(source.segments[n].offset + max(1, source.segments[n].size) - 1)
        let what = "\(source.name) \(n < 0 ? "header" : "#\(n)")"
        let task = Task<Data, Error> { [weak self] in
            guard let self else { throw CancellationError() }
            do {
                let data = try await self.fetch(range, from: source, what: what)
                self.lock.withLock {
                    if self.inflight[id]?.serial == mine { self.inflight[id] = nil }
                    self.store(id, data)
                }
                return data
            } catch {
                self.lock.withLock {
                    if self.inflight[id]?.serial == mine { self.inflight[id] = nil }
                }
                if !(error is CancellationError) {
                    PlaybackEvents.shared.note("pieces: \(what) failed: \(error.localizedDescription)")
                }
                throw error
            }
        }
        inflight[id] = Inflight(task: task, serial: mine, token: token, key: key, n: n, wanted: wanted)
        return task
    }

    private func prefetch(after n: Int, of source: Source, token: String, key: String, ahead: Int) {
        lock.withLock {
            // After a jump, what was fetched ahead somewhere else in this file isn't needed now.
            for (id, running) in inflight where running.token == token && running.key == key && !running.wanted
                && running.n >= 0 && (running.n <= n || running.n > n + ahead) {
                running.task.cancel()
                inflight[id] = nil
            }
            guard ahead > 0, cachedBytes < Self.budget else { return }
            var active = inflight.count
            for m in (n + 1)...(n + ahead) where m >= 0 && m < source.segments.count {
                let id = Self.id(token, key, m)
                if cache[id] != nil || inflight[id] != nil { continue }
                guard active < Self.parallel else { break }
                _ = start(m, of: source, token: token, key: key, wanted: false)
                active += 1
            }
        }
    }

    /** Call with the lock held. */
    private func store(_ id: String, _ data: Data) {
        if let old = cache[id] { cachedBytes -= old.data.count }
        cache[id] = Cached(data: data, used: Date(), served: false)
        cachedBytes += data.count
        guard cachedBytes > Self.budget * 3 / 4 else { return }
        // What the player already has goes first, down to half; then, past the
        // budget, what was fetched ahead and never asked for, the oldest first.
        let stale = Date().addingTimeInterval(-300)
        let order = cache.sorted { a, b in
            a.value.served != b.value.served ? a.value.served : a.value.used < b.value.used
        }
        for (key, piece) in order where key != id {
            let drop = piece.served ? cachedBytes > Self.budget / 2 : (cachedBytes > Self.budget || piece.used < stale)
            guard drop else { continue }
            cache[key] = nil
            cachedBytes -= piece.data.count
        }
    }

    // --------------------------------------------------------- the fetch --

    private struct Try {
        let transfer: Lane.Transfer
        /** Bytes of the piece it starts at: those before came from an earlier try. */
        let from: Int
        let prefix: Data
    }

    /**
     * One byte range, whole: sent again on the other connections when it
     * doesn't answer or stops, for what's still missing.
     */
    private func fetch(_ range: ClosedRange<Int64>, from source: Source, what: String) async throws -> Data {
        let total = Int(range.upperBound - range.lowerBound + 1)
        var tries: [Try] = []
        var sent = 0
        var failures = 0
        var lastError: Error = Failure.timedOut
        // The most of the piece that came in one go before a try stopped.
        var kept = (from: 0, prefix: Data())
        let began = Date()

        func launch(from: Int, prefix: Data) {
            var request = URLRequest(url: source.url)
            request.setValue(source.agent, forHTTPHeaderField: "User-Agent")
            request.setValue("bytes=\(range.lowerBound + Int64(from))-\(range.upperBound)", forHTTPHeaderField: "Range")
            request.timeoutInterval = 20
            let lane = lanes[sent % lanes.count]
            tries.append(Try(transfer: lane.start(request, expected: total - from), from: from, prefix: prefix))
            sent += 1
        }
        defer {
            for t in tries { t.transfer.cancel() }
        }

        launch(from: 0, prefix: Data())
        while true {
            try await Task.sleep(nanoseconds: 100_000_000)
            let now = Date()
            for (i, t) in tries.enumerated().reversed() {
                let state = t.transfer.state()
                guard state.finished else { continue }
                let wanted = total - t.from
                if state.error == nil, let status = state.status, status == 206 || (status == 200 && t.from == 0 && state.count == total) {
                    if state.count == wanted {
                        let data = t.prefix + t.transfer.data()
                        meter.add(bytes: state.count, from: state.answered ?? t.transfer.started, to: now)
                        if sent > 1 {
                            PlaybackEvents.shared.note("pieces: \(what) came on try \(sent) after \(Int(now.timeIntervalSince(began) * 1000)) ms")
                        }
                        return data
                    }
                    lastError = Failure.short(state.count, wanted)
                } else if let status = state.status, status != 206, status != 200 {
                    lastError = Failure.status(status)
                    // Gone or refused: fresh links are needed, not another try.
                    if status == 403 || status == 404 || status == 410 { throw lastError }
                } else {
                    lastError = state.error ?? Failure.timedOut
                }
                // What came before it stopped is kept; the rest is asked for next.
                if state.status == 206 {
                    let got = t.transfer.data()
                    if !got.isEmpty, t.from + got.count > kept.from { kept = (t.from + got.count, t.prefix + got) }
                }
                tries.remove(at: i)
                failures += 1
            }
            if tries.isEmpty {
                guard failures < 4 else { throw lastError }
                launch(from: kept.from, prefix: kept.prefix)
                continue
            }
            if now.timeIntervalSince(began) > 60 { throw Failure.timedOut }
            // One try that doesn't answer, or stopped coming in: the same again, for what's missing.
            if tries.count == 1, sent < 5 {
                let t = tries[0]
                let state = t.transfer.state()
                let silent = state.answered == nil && now.timeIntervalSince(t.transfer.started) > 2
                let stuck = state.answered != nil && now.timeIntervalSince(state.last) > 3
                if silent || stuck {
                    let got = stuck && state.status == 206 ? state.count : 0
                    let from = t.from + got
                    PlaybackEvents.shared.note("pieces: \(what) \(silent ? "no answer for 2 s" : "stopped for 3 s"), sent again\(got > 0 ? " for the rest" : "")")
                    launch(from: from, prefix: got > 0 ? t.prefix + t.transfer.data().prefix(got) : t.prefix)
                }
            } else if tries.count >= 2 {
                // Both quiet for long: start over.
                let quiet = tries.allSatisfy { t in
                    let state = t.transfer.state()
                    return now.timeIntervalSince(state.answered == nil ? t.transfer.started : state.last) > 8
                }
                if quiet {
                    for t in tries {
                        t.transfer.cancel()
                        if t.transfer.state().status == 206 {
                            let got = t.transfer.data()
                            if !got.isEmpty, t.from + got.count > kept.from { kept = (t.from + got.count, t.prefix + got) }
                        }
                    }
                    tries.removeAll()
                    failures += 1
                    lastError = Failure.timedOut
                }
            }
        }
    }
}

/**
 * A URLSession whose transfers can be watched while they run: when the
 * answer came, when the last bytes did, how many.
 */
final class Lane: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    final class Transfer: @unchecked Sendable {
        struct State {
            var status: Int?
            var answered: Date?
            var last: Date
            var count: Int
            var finished: Bool
            var error: Error?
        }

        let started = Date()
        fileprivate let lock = NSLock()
        fileprivate var current: State
        fileprivate var body = Data()
        fileprivate var task: URLSessionDataTask?

        fileprivate init() {
            current = State(status: nil, answered: nil, last: Date(), count: 0, finished: false, error: nil)
        }

        func state() -> State { lock.withLock { current } }
        func data() -> Data { lock.withLock { body } }
        func cancel() { lock.withLock { task }?.cancel() }
    }

    private var session: URLSession!
    private let lock = NSLock()
    private var transfers: [Int: Transfer] = [:]

    override init() {
        super.init()
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 20
        config.httpMaximumConnectionsPerHost = 8
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        session = URLSession(configuration: config, delegate: self, delegateQueue: queue)
    }

    func start(_ request: URLRequest, expected: Int) -> Transfer {
        let transfer = Transfer()
        transfer.body.reserveCapacity(max(0, expected))
        let task = session.dataTask(with: request)
        transfer.task = task
        lock.withLock { transfers[task.taskIdentifier] = transfer }
        task.resume()
        return transfer
    }

    private func transfer(_ task: URLSessionTask) -> Transfer? {
        lock.withLock { transfers[task.taskIdentifier] }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        if let t = transfer(dataTask) {
            t.lock.withLock {
                t.current.status = (response as? HTTPURLResponse)?.statusCode ?? 0
                t.current.answered = Date()
                t.current.last = Date()
            }
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let t = transfer(dataTask) else { return }
        t.lock.withLock {
            t.body.append(data)
            t.current.count = t.body.count
            t.current.last = Date()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let t = lock.withLock { transfers.removeValue(forKey: task.taskIdentifier) }
        t?.lock.withLock {
            t?.current.finished = true
            t?.current.error = error
        }
    }
}

/**
 * How fast pieces came in lately: their bytes over the time anything was
 * coming in, so pieces fetched side by side count as the one connection
 * speed they share.
 */
public final class SpeedMeter: @unchecked Sendable {
    private struct Sample {
        let bytes: Int
        let from: Date
        let to: Date
    }

    private let lock = NSLock()
    private var samples: [Sample] = []

    func add(bytes: Int, from: Date, to: Date) {
        // Small pieces say more about the delay than the speed.
        guard bytes >= 100_000, to > from else { return }
        lock.withLock {
            samples.append(Sample(bytes: bytes, from: from, to: to))
            let cut = Date().addingTimeInterval(-120)
            samples.removeAll { $0.to < cut }
        }
    }

    /** Bits per second over the last [window] seconds; nil if too little came in. */
    public func bitsPerSecond(within window: TimeInterval = 30) -> Double? {
        let cut = Date().addingTimeInterval(-window)
        let recent = lock.withLock { samples.filter { $0.to > cut } }.sorted { $0.from < $1.from }
        let bytes = recent.reduce(0) { $0 + $1.bytes }
        guard bytes >= 400_000 else { return nil }
        var busy: TimeInterval = 0
        var span: (from: Date, to: Date)?
        for s in recent {
            if let open = span, s.from <= open.to {
                span = (open.from, max(open.to, s.to))
            } else {
                if let open = span { busy += open.to.timeIntervalSince(open.from) }
                span = (s.from, s.to)
            }
        }
        if let open = span { busy += open.to.timeIntervalSince(open.from) }
        guard busy > 0.05 else { return nil }
        return Double(bytes) * 8 / busy
    }

    /** When the last piece came in. */
    public var lastSample: Date? { lock.withLock { samples.last?.to } }
}
#endif
