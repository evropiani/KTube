import AVFoundation
import Foundation
import Observation
import Photos
import UIKit

/** A finished download, kept in Documents/Downloads (visible in the Files app too). */
struct DownloadRecord: Codable, Hashable, Identifiable {
    enum Kind: String, Codable { case video, audio, clip }

    var id: String
    var video: VideoItem
    var kind: Kind
    var height: Int?
    var fileName: String
    var bytes: Int64
    var duration: Double
    var createdAt: Date
    /** For clips: where in the video it starts. */
    var clipStart: Double?

    var label: String {
        switch kind {
        case .video: return height.map { "\($0)p" } ?? "Video"
        case .audio: return "Audio"
        case .clip: return "Clip"
        }
    }
}

/** A download on its way. */
struct ActiveDownload: Identifiable, Hashable {
    enum State: Hashable { case queued, downloading, merging, failed(String) }

    var id: String
    var video: VideoItem
    var kind: DownloadRecord.Kind
    var height: Int?
    /** This start of it: the same video cancelled and downloaded again is another. */
    var run = UUID().uuidString
    var progress: Double = 0
    var state: State = .queued
    /** It stopped for want of a connection, and goes on by itself when there's one again. */
    var offline = false
}

enum DownloadError: LocalizedError {
    case noFormat, http(Int), merge(String)
    /** iOS put KTube to sleep in the middle of it. */
    case interrupted

    var errorDescription: String? {
        switch self {
        case .noFormat: return "There's no file of this video KTube can save."
        case .http(let code): return code == 403 ? InnerTubeError.withheld : "The download was refused (\(code))."
        case .interrupted: return "KTube was closed before it was done. Try again."
        case .merge(let why): return "The video and sound couldn't be put together: \(why)"
        }
    }
}

/**
 * Downloads videos (H.264 with AAC, merged into one MP4 on the phone) and
 * their sound alone (M4A). Files come in pieces of a few megabytes, which
 * YouTube serves at full speed (one long request gets slowed down).
 *
 * With KTube in front it fetches the pieces itself, one after the other. When
 * you leave the app, iOS takes over the ones still missing (BackgroundPieces)
 * and fetches them while KTube sleeps. What's there already stays on the phone
 * until the download is done or cancelled, so it goes on where it was after
 * coming back, a lost connection or a restart.
 */
@MainActor
@Observable
final class DownloadManager {
    private(set) var records: [DownloadRecord] = []
    private(set) var active: [ActiveDownload] = []

    private unowned let model: AppModel
    /** The work on each start of a download, by its run. */
    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]
    /** The files each running download is made of, for handing them to iOS. */
    @ObservationIgnored private var plans: [String: [Source]] = [:]
    /** The piece being fetched right now, by run. */
    @ObservationIgnored private var fetching: [String: Task<Data, Error>] = [:]
    /** The downloads iOS is fetching for: how many pieces are still to come, and from which leaving. */
    @ObservationIgnored private var away: [String: (left: Int, leave: String)] = [:]
    /** The last time KTube was left, so pieces asked for before can be told apart. */
    @ObservationIgnored private var leave = ""
    @ObservationIgnored private var awake: UIBackgroundTaskIdentifier = .invalid
    private let pieces = BackgroundPieces()

    /** One of a download's files: where it comes from and what's there of it. */
    private struct Source {
        let url: URL
        let userAgent: String
        let part: PartFile
    }

    static let folder: URL = {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let url = docs.appendingPathComponent("Downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    private static let index = folder.appendingPathComponent(".index.json")

    /** Where unfinished downloads are kept: a folder for each, and the list of them. */
    nonisolated static let unfinished: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        var url = base.appendingPathComponent("Unfinished", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        return url
    }()

    private static let list = unfinished.appendingPathComponent("list.json")

    /** An unfinished download as it's written down. */
    private struct Saved: Codable {
        var id: String
        var video: VideoItem
        var kind: DownloadRecord.Kind
        var height: Int?
        var run: String
        var failed: String?
        var offline: Bool
    }

    init(model: AppModel) {
        self.model = model
        if let data = try? Data(contentsOf: Self.index), let saved = try? JSONDecoder().decode([DownloadRecord].self, from: data) {
            records = saved.filter { FileManager.default.fileExists(atPath: Self.folder.appendingPathComponent($0.fileName).path) }
        }
        restore()
        pieces.done = { [weak self] run, leave in self?.pieceDone(run, leave: leave) }
        pieces.start()
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.handOver() }
        }
        center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.takeBack() }
        }
        if !UserDefaults.standard.bool(forKey: Self.lengthsMended) { Task { await mendLengths() } }
    }

    private func saveIndex() {
        guard let data = try? JSONEncoder().encode(records) else { return }
        try? data.write(to: Self.index, options: .atomic)
    }

    private static let lengthsMended = "downloads.lengthsMended"

    /**
     * Before 1.9.1, downloads came out twice as long as they are, with
     * nothing in the second half (see MP4Header). Those are cut to their
     * length once, without being downloaded again.
     */
    func mendLengths() async {
        var allDone = true
        for record in records where record.kind != .clip && record.duration > 0 {
            let file = fileURL(record)
            guard let reported = try? await AVURLAsset(url: file).load(.duration).seconds else { continue }
            let length = MP4Header.length(reported: reported, known: record.duration)
            guard length < reported else { continue }
            let mended = Self.unfinished.appendingPathComponent("mended-\(UUID().uuidString)").appendingPathExtension(file.pathExtension)
            do {
                let asset = AVURLAsset(url: file)
                try await MediaMerger.export(asset, to: mended, fileType: record.kind == .audio ? .m4a : .mp4, preset: AVAssetExportPresetPassthrough, seconds: length)
                // Not while it plays, nor once it's deleted.
                guard model.player.video?.id != record.video.id, let index = records.firstIndex(of: record) else {
                    throw CancellationError()
                }
                _ = try FileManager.default.replaceItemAt(file, withItemAt: mended)
                records[index].bytes = PartFile.size(file)
                saveIndex()
            } catch {
                try? FileManager.default.removeItem(at: mended)
                allDone = false
            }
        }
        if allDone { UserDefaults.standard.set(true, forKey: Self.lengthsMended) }
    }

    // --------------------------------------------------------- unfinished --

    private func saveList() {
        let saved = active.map { job -> Saved in
            var failed: String?
            if case .failed(let why) = job.state { failed = why }
            return Saved(id: job.id, video: job.video, kind: job.kind, height: job.height, run: job.run, failed: failed, offline: job.offline)
        }
        guard let data = try? JSONEncoder().encode(saved) else { return }
        try? data.write(to: Self.list, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /** What was still coming when KTube was last open goes on from where it was. */
    private func restore() {
        if let data = try? Data(contentsOf: Self.list), let saved = try? JSONDecoder().decode([Saved].self, from: data) {
            active = saved.map {
                ActiveDownload(id: $0.id, video: $0.video, kind: $0.kind, height: $0.height, run: $0.run, state: $0.failed.map { .failed($0) } ?? .queued, offline: $0.offline)
            }
        }
        // What belongs to none of them is left over: from KTube being closed at the wrong moment, or an older version.
        let runs = Set(active.map(\.run))
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: Self.unfinished.path)) ?? [] where name != "list.json" && !runs.contains(name) {
            try? fm.removeItem(at: Self.unfinished.appendingPathComponent(name))
        }
        for name in (try? fm.contentsOfDirectory(atPath: fm.temporaryDirectory.path)) ?? [] where UUID(uuidString: name) != nil {
            try? fm.removeItem(at: fm.temporaryDirectory.appendingPathComponent(name))
        }
        for job in active where job.state == .queued || job.offline { start(job.run) }
    }

    func fileURL(_ record: DownloadRecord) -> URL {
        Self.folder.appendingPathComponent(record.fileName)
    }

    /** The downloaded video file for [videoId], for watching offline. */
    func localVideo(_ videoId: String) -> DownloadRecord? {
        records.filter { $0.video.id == videoId && $0.kind == .video }.max { ($0.height ?? 0) < ($1.height ?? 0) }
            ?? records.first { $0.video.id == videoId && $0.kind == .audio }
    }

    func isDownloaded(_ videoId: String) -> Bool {
        records.contains { $0.video.id == videoId && $0.kind != .clip }
    }

    func activeDownload(_ videoId: String) -> ActiveDownload? {
        active.first { $0.video.id == videoId && $0.kind != .clip }
    }

    var totalBytes: Int64 { records.reduce(0) { $0 + $1.bytes } }

    // -------------------------------------------------------------- start --

    func download(_ video: VideoItem, kind: DownloadRecord.Kind, height: Int?) {
        let id = "\(video.id)-\(kind.rawValue)-\(height ?? 0)"
        guard !active.contains(where: { $0.id == id }) else { return }
        let job = ActiveDownload(id: id, video: video, kind: kind, height: height)
        active.append(job)
        saveList()
        model.messages.show("Downloading “\(video.title.isEmpty ? "video" : video.title)”")
        start(job.run)
    }

    func cancel(_ id: String) {
        for job in active where job.id == id { drop(job.run) }
    }

    /** Stops everything still coming. */
    func cancelAll() {
        for job in active { drop(job.run) }
    }

    func retry(_ id: String) {
        guard let job = active.first(where: { $0.id == id }) else { return }
        start(job.run)
    }

    /** Try again what stopped for want of a connection. */
    func goOn() {
        for job in active where job.offline && tasks[job.run] == nil { start(job.run) }
    }

    private func start(_ run: String) {
        guard tasks[run] == nil else { return }
        update(run) {
            $0.state = .queued
            $0.offline = false
        }
        tasks[run] = Task {
            await work(run)
            tasks[run] = nil
            plans[run] = nil
            letSleep()
        }
        keepAwake()
    }

    /** Ends a download and forgets what's there of it. */
    private func drop(_ run: String) {
        tasks[run]?.cancel()
        active.removeAll { $0.run == run }
        away[run] = nil
        pieces.cancel(run: run)
        try? FileManager.default.removeItem(at: Self.unfinished.appendingPathComponent(run))
        saveList()
    }

    func addClip(_ record: DownloadRecord) {
        records.insert(record, at: 0)
        saveIndex()
    }

    var clips: [DownloadRecord] { records.filter { $0.kind == .clip } }
    var saved: [DownloadRecord] { records.filter { $0.kind != .clip } }

    func delete(_ record: DownloadRecord) {
        try? FileManager.default.removeItem(at: fileURL(record))
        records.removeAll { $0.id == record.id }
        saveIndex()
    }

    func deleteAll() {
        for record in records { try? FileManager.default.removeItem(at: fileURL(record)) }
        records = []
        saveIndex()
    }

    private func update(_ run: String, _ change: (inout ActiveDownload) -> Void) {
        guard let index = active.firstIndex(where: { $0.run == run }) else { return }
        change(&active[index])
    }

    // --------------------------------------------------------------- work --

    private func work(_ run: String) async {
        var tries = 0
        while true {
            do {
                try await make(run)
                return
            } catch {
                // Cancelled: it's gone from the list already.
                guard !Task.isCancelled, active.contains(where: { $0.run == run }) else { return }
                tries += 1
                switch error {
                case DownloadError.http(let code) where (code == 403 || code == 410) && tries < 3:
                    // The links have run out meanwhile: again with new ones, from where it was.
                    continue
                case DownloadError.interrupted where tries < 4:
                    while UIApplication.shared.applicationState == .background, !Task.isCancelled { try? await Task.sleep(nanoseconds: 500_000_000) }
                    continue
                default:
                    failed(run, error)
                    return
                }
            }
        }
    }

    private func failed(_ run: String, _ error: Error) {
        let offline = Self.isOffline(error)
        let why = offline ? "No connection. It goes on by itself." : error.localizedDescription
        update(run) {
            $0.state = .failed(why)
            $0.offline = offline
        }
        saveList()
        guard offline else {
            model.messages.error("Download failed: \(why)")
            return
        }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 30_000_000_000)
            self?.goOn()
        }
    }

    private static func isOffline(_ error: Error) -> Bool {
        guard let error = error as? URLError else { return false }
        return [.notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .dataNotAllowed, .internationalRoamingOff].contains(error.code)
    }

    /** Fetches a download's files, whatever is there already left out, and puts them together. */
    private func make(_ run: String) async throws {
        guard let job = active.first(where: { $0.run == run }) else { return }
        update(run) { $0.state = .downloading }
        let stream = try await model.api.player(job.video.id)
        try Task.checkCancellation()
        var video = job.video
        if video.title.isEmpty { video.title = stream.title }
        if video.channelName == nil { video.channelName = stream.author }
        if video.channelId == nil { video.channelId = stream.channelId }
        if video.durationSeconds == nil { video.durationSeconds = Int(stream.duration) }
        let base = Self.safeName(video.title.isEmpty ? video.id : video.title)
        let folder = Self.unfinished.appendingPathComponent(run, isDirectory: true)
        let fm = FileManager.default

        var formats: [(format: StreamFormat, name: String)] = []
        var height: Int?
        if job.kind == .audio {
            guard let audio = stream.appleAudioFormats.first else { throw DownloadError.noFormat }
            formats = [(audio, "audio.m4a")]
        } else {
            let preferred = job.height ?? model.settings.settings.downloadQuality.rawValue
            let pair = stream.downloadPair(maxHeight: preferred > 0 ? preferred : 1080)
            guard let picture = pair.video else { throw DownloadError.noFormat }
            height = picture.height
            formats = [(picture, "video.mp4")]
            if let audio = pair.audio { formats.append((audio, "audio.m4a")) }
        }

        // Each file in a folder named after its format and size: another one YouTube offers now is another file.
        var files: [URL] = []
        var sources: [Source] = []
        var folders: Set<String> = []
        for (format, name) in formats {
            guard let size = format.contentLength, size > 0 else {
                // No size to go by: fetched whole, before the others.
                let place = folder.appendingPathComponent("\(format.itag)", isDirectory: true)
                folders.insert("\(format.itag)")
                try fm.createDirectory(at: place, withIntermediateDirectories: true)
                let file = place.appendingPathComponent(name)
                try await Self.fetch(format, to: file, userAgent: stream.client.userAgent) { [weak self] p in
                    self?.update(run) { $0.progress = p }
                }
                files.append(file)
                continue
            }
            let place = "\(format.itag)-\(size)"
            folders.insert(place)
            let part = try PartFile(folder: folder.appendingPathComponent(place, isDirectory: true), name: name, total: size)
            files.append(part.file)
            sources.append(Source(url: format.url, userAgent: stream.client.userAgent, part: part))
        }
        for name in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] where !folders.contains(name) {
            try? fm.removeItem(at: folder.appendingPathComponent(name))
        }
        plans[run] = sources
        // Left before it got this far.
        if UIApplication.shared.applicationState != .active { handOver(run) }
        for source in sources { try await complete(source, run) }
        plans[run] = nil
        try Task.checkCancellation()

        update(run) { $0.state = .merging }
        // Else they'd come out twice as long as they are.
        for file in files { MP4Header.fix(fileAt: file) }
        let output = Self.folder.appendingPathComponent(job.kind == .audio ? "\(base) [\(video.id)].m4a" : "\(base) [\(video.id)] \(height ?? 0)p.mp4")
        try? fm.removeItem(at: output)
        let before = leave
        do {
            if job.kind == .audio {
                try await MediaMerger.remux(audio: files[0], to: output, fileType: .m4a)
            } else {
                try await MediaMerger.merge(video: files[0], audio: files.count > 1 ? files[1] : nil, to: output, length: stream.duration)
            }
        } catch {
            try? fm.removeItem(at: output)
            // iOS stops this when KTube is put to sleep.
            if leave != before || UIApplication.shared.applicationState == .background { throw DownloadError.interrupted }
            // Files that can't be put together won't the next time either: trying again fetches them anew.
            try? fm.removeItem(at: folder)
            throw error
        }
        guard !Task.isCancelled, active.contains(where: { $0.run == run }) else {
            try? fm.removeItem(at: output)
            throw CancellationError()
        }
        let record = DownloadRecord(id: job.id, video: video, kind: job.kind, height: height, fileName: output.lastPathComponent, bytes: PartFile.size(output), duration: stream.duration, createdAt: Date())
        records.removeAll { $0.id == job.id }
        records.insert(record, at: 0)
        saveIndex()
        active.removeAll { $0.run == run }
        saveList()
        try? fm.removeItem(at: folder)
        model.messages.success("Downloaded “\(video.title)”")
        if model.settings.settings.downloadsToPhotos, job.kind == .video {
            await PhotoSaver.saveVideo(output)
        }
    }

    /** Fetches what's missing of [source], a piece at a time, or waits while iOS does. */
    private func complete(_ source: Source, _ run: String) async throws {
        while true {
            while away[run] != nil { try await Task.sleep(nanoseconds: 300_000_000) }
            try Task.checkCancellation()
            try await Self.absorb(source.part)
            showProgress(run)
            guard let range = source.part.missing(size: Self.chunk, limit: 1).first else { return }
            let fetch = Task { try await Self.piece(range, of: source.url, userAgent: source.userAgent) }
            fetching[run] = fetch
            do {
                let data = try await withTaskCancellationHandler { try await fetch.value } onCancel: { fetch.cancel() }
                fetching[run] = nil
                try await Self.append(data, at: range.lowerBound, to: source.part)
            } catch {
                fetching[run] = nil
                // Called off in the middle, because iOS got it.
                if fetch.isCancelled, !Task.isCancelled { continue }
                throw error
            }
        }
    }

    private func showProgress(_ run: String) {
        guard let parts = plans[run]?.map(\.part) else { return }
        let total = parts.reduce(0) { $0 + $1.total }
        guard total > 0 else { return }
        let there = parts.reduce(0) { $0 + $1.received }
        update(run) { $0.progress = min(1, Double(there) / Double(total)) }
    }

    nonisolated private static func absorb(_ part: PartFile) async throws { try part.absorb() }
    nonisolated private static func append(_ data: Data, at start: Int64, to part: PartFile) async throws { try part.append(data, at: start) }

    // ----------------------------------------------------- in the background --

    /**
     * KTube is being left: iOS gets the pieces still missing. It has to be asked
     * now, while KTube is still in front; asked for later they'd wait for Wi-Fi
     * and a charger.
     */
    private func handOver() {
        leave = UUID().uuidString
        for run in Array(plans.keys) {
            // Pieces of the time before were called off when KTube came back.
            away[run] = nil
            handOver(run)
        }
    }

    private func handOver(_ run: String) {
        guard away[run] == nil, let sources = plans[run] else { return }
        var wanted: [BackgroundPieces.Piece] = []
        for source in sources {
            for range in source.part.missing(size: Self.chunk * 2, limit: 150 - wanted.count) {
                wanted.append(.init(range: range, url: source.url, userAgent: source.userAgent, folder: source.part.folder.lastPathComponent))
            }
        }
        guard !wanted.isEmpty else { return }
        away[run] = (wanted.count, leave)
        pieces.fetch(wanted, run: run, leave: leave)
        fetching[run]?.cancel()
    }

    /** One of iOS's pieces came, or didn't. With the last of them the download goes on here. */
    private func pieceDone(_ run: String, leave: String) {
        guard let there = away[run], there.leave == leave else { return }
        away[run] = there.left > 1 ? (there.left - 1, leave) : nil
        showProgress(run)
    }

    /** Back in KTube: it goes on with what iOS hasn't fetched. */
    private func takeBack() {
        let before = leave
        Task {
            await pieces.cancelAll()
            // Not when it was left again in the meantime.
            if leave == before { away.removeAll() }
        }
        if !tasks.isEmpty { keepAwake() }
        goOn()
    }

    /** iOS woke KTube because its pieces are there: [completion] tells it when KTube is done with them. */
    func woken(_ completion: @escaping () -> Void) {
        if !tasks.isEmpty { keepAwake() }
        Task {
            for _ in 0..<50 {
                try? await Task.sleep(nanoseconds: 500_000_000)
                if tasks.isEmpty { break }
            }
            // Still something missing: iOS gets that too.
            if UIApplication.shared.applicationState == .background {
                for run in Array(plans.keys) { handOver(run) }
            }
            completion()
        }
    }

    /** Asks iOS for the half minute it gives an app to finish something after it's left. */
    private func keepAwake() {
        guard awake == .invalid else { return }
        awake = UIApplication.shared.beginBackgroundTask(withName: "download") { [weak self] in
            // The time is up. Not saying so would have iOS close KTube.
            MainActor.assumeIsolated { self?.endAwake() }
        }
    }

    private func letSleep() {
        if tasks.isEmpty { endAwake() }
    }

    private func endAwake() {
        guard awake != .invalid else { return }
        UIApplication.shared.endBackgroundTask(awake)
        awake = .invalid
    }

    nonisolated static func safeName(_ s: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\?%*|\"<>:").union(.controlCharacters)
        let cleaned = s.components(separatedBy: bad).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return String(cleaned.prefix(80))
    }

    // ------------------------------------------------------------- fetch --

    nonisolated static let chunk: Int64 = 4 * 1024 * 1024

    /** One piece of a file, whole; tried a few times. */
    nonisolated private static func piece(_ range: ClosedRange<Int64>, of url: URL, userAgent: String) async throws -> Data {
        let (data, http) = try await get(range, of: url, userAgent: userAgent)
        guard http.statusCode == 206 || http.statusCode == 200 else { throw DownloadError.http(http.statusCode) }
        let size = Int(range.upperBound - range.lowerBound + 1)
        // All of the file in place of the piece: the piece is in there.
        if http.statusCode == 200, data.count > size, Int64(data.count) > range.upperBound {
            return Data(data[data.startIndex + Int(range.lowerBound)...data.startIndex + Int(range.upperBound)])
        }
        guard data.count == size else { throw URLError(.networkConnectionLost) }
        return data
    }

    nonisolated private static func get(_ range: ClosedRange<Int64>, of url: URL, userAgent: String) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("bytes=\(range.lowerBound)-\(range.upperBound)", forHTTPHeaderField: "Range")
        request.timeoutInterval = 30
        var attempt = 0
        while true {
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse else { throw DownloadError.http(0) }
                return (data, http)
            } catch {
                attempt += 1
                if attempt >= 4 || Task.isCancelled { throw error }
                try await Task.sleep(nanoseconds: UInt64(attempt) * 800_000_000)
            }
        }
    }

    /** Downloads [format] in 4 MB pieces, reporting progress (0…1). */
    nonisolated static func fetch(_ format: StreamFormat, to file: URL, userAgent: String, progress: @escaping @MainActor (Double) -> Void) async throws {
        FileManager.default.createFile(atPath: file.path, contents: nil)
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        var start: Int64 = 0
        var total = format.contentLength
        while total == nil || start < total! {
            try Task.checkCancellation()
            let end = total.map { min($0 - 1, start + chunk - 1) } ?? (start + chunk - 1)
            let (data, http) = try await get(start...end, of: format.url, userAgent: userAgent)
            if http.statusCode == 416 { break }
            guard http.statusCode == 206 || http.statusCode == 200 else { throw DownloadError.http(http.statusCode) }
            if total == nil, let range = http.value(forHTTPHeaderField: "Content-Range"), let slash = range.lastIndex(of: "/") {
                total = Int64(range[range.index(after: slash)...])
            }
            try handle.write(contentsOf: data)
            start += Int64(data.count)
            if data.isEmpty || http.statusCode == 200 { break }
            if let total, total > 0 {
                let fraction = Double(start) / Double(total)
                await progress(min(1, fraction))
            }
        }
        await progress(1)
    }
}

/** Puts a video file and an audio file into one MP4, and trims clips, on the phone. */
enum MediaMerger {
    /** [length] is how long the video is, as YouTube says, in case AVFoundation counts it twice (see MP4Header). */
    static func merge(video: URL, audio: URL?, to output: URL, range: CMTimeRange? = nil, reencode: Bool = false, assetOptions: [String: Any]? = nil, length: Double = 0) async throws {
        let composition = AVMutableComposition()
        let videoAsset = AVURLAsset(url: video, options: assetOptions)
        let videoTracks = try await videoAsset.loadTracks(withMediaType: .video)
        guard let sourceVideo = videoTracks.first else { throw DownloadError.merge("no picture") }
        let videoDuration = try await videoAsset.load(.duration)
        var full = CMTimeRange(start: .zero, duration: videoDuration)
        var audioAsset: AVURLAsset?
        var sourceAudio: AVAssetTrack?
        if let audio {
            let asset = AVURLAsset(url: audio, options: assetOptions)
            audioAsset = asset
            sourceAudio = try await asset.loadTracks(withMediaType: .audio).first
            let audioDuration = try await asset.load(.duration)
            full = CMTimeRange(start: .zero, duration: CMTimeMinimum(videoDuration, audioDuration))
        } else {
            sourceAudio = try await videoAsset.loadTracks(withMediaType: .audio).first
        }
        let real = MP4Header.length(reported: full.duration.seconds, known: length)
        if real < full.duration.seconds { full.duration = CMTime(seconds: real, preferredTimescale: 90_000) }
        let span = range.map { $0.intersection(full) } ?? full
        guard let videoTrack = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw DownloadError.merge("no track")
        }
        try videoTrack.insertTimeRange(span, of: sourceVideo, at: .zero)
        videoTrack.preferredTransform = try await sourceVideo.load(.preferredTransform)
        if let sourceAudio, let audioTrack = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            try audioTrack.insertTimeRange(span, of: sourceAudio, at: .zero)
        }
        _ = audioAsset
        try await export(composition, to: output, fileType: .mp4, preset: reencode ? AVAssetExportPresetHighestQuality : AVAssetExportPresetPassthrough)
    }

    static func remux(audio: URL, to output: URL, fileType: AVFileType) async throws {
        let asset = AVURLAsset(url: audio)
        do {
            try await export(asset, to: output, fileType: fileType, preset: AVAssetExportPresetPassthrough)
        } catch {
            // Already a fine file: keep it as it is.
            try FileManager.default.copyItem(at: audio, to: output)
        }
    }

    static func export(_ asset: AVAsset, to output: URL, fileType: AVFileType, preset: String, seconds: Double? = nil) async throws {
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
            throw DownloadError.merge("this phone can't write that file")
        }
        session.shouldOptimizeForNetworkUse = true
        if let seconds { session.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: seconds, preferredTimescale: 90_000)) }
        if #available(iOS 18.0, *) {
            try await session.export(to: output, as: fileType)
        } else {
            session.outputURL = output
            session.outputFileType = fileType
            await session.export()
            if session.status != .completed {
                throw DownloadError.merge(session.error?.localizedDescription ?? "unknown")
            }
        }
    }
}

/** Saving to the photo library, asking only for permission to add. */
enum PhotoSaver {
    @discardableResult
    static func saveVideo(_ url: URL) async -> Bool {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            await MainActor.run { AppModel.shared.messages.error("KTube isn't allowed to add to Photos. You can allow it in the Settings app.") }
            return false
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.creationRequestForAssetFromVideo(atFileURL: url)
            }
            return true
        } catch {
            await MainActor.run { AppModel.shared.messages.error("Couldn't save to Photos: \(error.localizedDescription)") }
            return false
        }
    }
}
