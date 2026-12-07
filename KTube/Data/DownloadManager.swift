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
    var progress: Double = 0
    var state: State = .queued
}

enum DownloadError: LocalizedError {
    case noFormat, http(Int), merge(String)

    var errorDescription: String? {
        switch self {
        case .noFormat: return "There's no file of this video KTube can save."
        case .http(let code): return code == 403 ? InnerTubeError.withheld : "The download was refused (\(code))."
        case .merge(let why): return "The video and sound couldn't be put together: \(why)"
        }
    }
}

/**
 * Downloads videos (H.264 with AAC, merged into one MP4 on the phone) and
 * their sound alone (M4A). Files come in pieces of a few megabytes, which
 * YouTube serves at full speed (one long request gets slowed down).
 */
@MainActor
@Observable
final class DownloadManager {
    private(set) var records: [DownloadRecord] = []
    private(set) var active: [ActiveDownload] = []

    private unowned let model: AppModel
    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]

    static let folder: URL = {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let url = docs.appendingPathComponent("Downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    private static let index = folder.appendingPathComponent(".index.json")

    init(model: AppModel) {
        self.model = model
        if let data = try? Data(contentsOf: Self.index), let saved = try? JSONDecoder().decode([DownloadRecord].self, from: data) {
            records = saved.filter { FileManager.default.fileExists(atPath: Self.folder.appendingPathComponent($0.fileName).path) }
        }
    }

    private func saveIndex() {
        guard let data = try? JSONEncoder().encode(records) else { return }
        try? data.write(to: Self.index, options: .atomic)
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
        active.append(ActiveDownload(id: id, video: video, kind: kind, height: height))
        model.messages.show("Downloading “\(video.title.isEmpty ? "video" : video.title)”")
        tasks[id] = Task { await run(id) }
    }

    func cancel(_ id: String) {
        tasks[id]?.cancel()
        tasks[id] = nil
        active.removeAll { $0.id == id }
    }

    func retry(_ id: String) {
        guard let index = active.firstIndex(where: { $0.id == id }) else { return }
        active[index].state = .queued
        active[index].progress = 0
        tasks[id] = Task { await run(id) }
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

    private func update(_ id: String, _ change: (inout ActiveDownload) -> Void) {
        guard let index = active.firstIndex(where: { $0.id == id }) else { return }
        change(&active[index])
    }

    private func run(_ id: String) async {
        guard let job = active.first(where: { $0.id == id }) else { return }
        let background = UIApplication.shared.beginBackgroundTask(withName: "download") {}
        defer { UIApplication.shared.endBackgroundTask(background) }
        update(id) { $0.state = .downloading }
        do {
            let stream = try await model.api.player(job.video.id)
            var video = job.video
            if video.title.isEmpty { video.title = stream.title }
            if video.channelName == nil { video.channelName = stream.author }
            if video.channelId == nil { video.channelId = stream.channelId }
            if video.durationSeconds == nil { video.durationSeconds = Int(stream.duration) }
            let base = Self.safeName(video.title.isEmpty ? video.id : video.title)
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: temp) }

            var output: URL
            var height: Int?
            switch job.kind {
            case .audio:
                guard let audio = stream.appleAudioFormats.first else { throw DownloadError.noFormat }
                let raw = temp.appendingPathComponent("audio.m4a")
                try await Self.fetch(audio, to: raw, userAgent: stream.client.userAgent) { [weak self] p in
                    self?.update(id) { $0.progress = p }
                }
                update(id) { $0.state = .merging }
                output = Self.folder.appendingPathComponent("\(base) [\(video.id)].m4a")
                try? FileManager.default.removeItem(at: output)
                try await MediaMerger.remux(audio: raw, to: output, fileType: .m4a)
            case .video, .clip:
                let preferred = job.height ?? model.settings.settings.downloadQuality.rawValue
                let pair = stream.downloadPair(maxHeight: preferred > 0 ? preferred : 1080)
                guard let videoFormat = pair.video else { throw DownloadError.noFormat }
                height = videoFormat.height
                let videoFile = temp.appendingPathComponent("video.mp4")
                let audioFile = temp.appendingPathComponent("audio.m4a")
                let total = Double(videoFormat.estimatedSize(duration: stream.duration) + (pair.audio?.estimatedSize(duration: stream.duration) ?? 0))
                let videoShare = total > 0 ? Double(videoFormat.estimatedSize(duration: stream.duration)) / total : 0.9
                try await Self.fetch(videoFormat, to: videoFile, userAgent: stream.client.userAgent) { [weak self] p in
                    self?.update(id) { $0.progress = p * videoShare }
                }
                if let audio = pair.audio {
                    try await Self.fetch(audio, to: audioFile, userAgent: stream.client.userAgent) { [weak self] p in
                        self?.update(id) { $0.progress = videoShare + p * (1 - videoShare) }
                    }
                }
                update(id) { $0.state = .merging }
                output = Self.folder.appendingPathComponent("\(base) [\(video.id)] \(height ?? 0)p.mp4")
                try? FileManager.default.removeItem(at: output)
                try await MediaMerger.merge(video: videoFile, audio: pair.audio == nil ? nil : audioFile, to: output)
            }
            try Task.checkCancellation()
            let bytes = (try? FileManager.default.attributesOfItem(atPath: output.path)[.size] as? Int64) ?? 0
            let record = DownloadRecord(id: id, video: video, kind: job.kind, height: height, fileName: output.lastPathComponent, bytes: bytes, duration: stream.duration, createdAt: Date())
            records.removeAll { $0.id == id }
            records.insert(record, at: 0)
            saveIndex()
            active.removeAll { $0.id == id }
            tasks[id] = nil
            model.messages.success("Downloaded “\(video.title)”")
            if model.settings.settings.downloadsToPhotos, job.kind == .video {
                await PhotoSaver.saveVideo(output)
            }
        } catch is CancellationError {
            active.removeAll { $0.id == id }
        } catch {
            if Task.isCancelled { return }
            update(id) { $0.state = .failed(error.localizedDescription) }
            model.messages.error("Download failed: \(error.localizedDescription)")
        }
    }

    nonisolated static func safeName(_ s: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\?%*|\"<>:")
        let cleaned = s.components(separatedBy: bad).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return String(cleaned.prefix(80))
    }

    // ------------------------------------------------------------- fetch --

    /** Downloads [format] in 4 MB pieces, reporting progress (0…1). */
    nonisolated static func fetch(_ format: StreamFormat, to file: URL, userAgent: String, progress: @escaping @MainActor (Double) -> Void) async throws {
        FileManager.default.createFile(atPath: file.path, contents: nil)
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        let chunk: Int64 = 4 * 1024 * 1024
        var start: Int64 = 0
        var total = format.contentLength
        let session = URLSession.shared
        while total == nil || start < total! {
            try Task.checkCancellation()
            let end = total.map { min($0 - 1, start + chunk - 1) } ?? (start + chunk - 1)
            var request = URLRequest(url: format.url)
            request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            request.setValue("bytes=\(start)-\(end)", forHTTPHeaderField: "Range")
            request.timeoutInterval = 30
            var attempt = 0
            var data = Data()
            var response: URLResponse?
            while true {
                do {
                    (data, response) = try await session.data(for: request)
                    break
                } catch {
                    attempt += 1
                    if attempt >= 4 || Task.isCancelled { throw error }
                    try await Task.sleep(nanoseconds: UInt64(attempt) * 800_000_000)
                }
            }
            guard let http = response as? HTTPURLResponse else { throw DownloadError.http(0) }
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
    static func merge(video: URL, audio: URL?, to output: URL, range: CMTimeRange? = nil, reencode: Bool = false, assetOptions: [String: Any]? = nil) async throws {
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

    static func export(_ asset: AVAsset, to output: URL, fileType: AVFileType, preset: String) async throws {
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
            throw DownloadError.merge("this phone can't write that file")
        }
        session.shouldOptimizeForNetworkUse = true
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
