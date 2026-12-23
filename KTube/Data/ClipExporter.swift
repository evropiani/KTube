import AVFoundation
import Foundation
import Observation

/**
 * Makes clips: a part of a video (up to three minutes) saved as an MP4 of
 * its own, in Downloads and, if you like, in Photos.
 *
 * A downloaded video is cut on the phone in a moment. Otherwise only the
 * part needed is read from YouTube's files and written out at the size
 * picked in Settings.
 */
@MainActor
@Observable
final class ClipExporter {
    static let maxLength: Double = 180
    static let minLength: Double = 1

    private(set) var working = false
    private(set) var progress: Double = 0
    private(set) var lastClip: DownloadRecord?

    private unowned let model: AppModel
    @ObservationIgnored private var task: Task<Void, Never>?

    init(model: AppModel) {
        self.model = model
    }

    func cancel() {
        task?.cancel()
        task = nil
        working = false
    }

    /** Cuts [range] (seconds) out of [video]; [done] gets the file when it's ready. */
    func export(_ video: VideoItem, range: ClosedRange<Double>, stream: StreamInfo?, done: @escaping (URL) -> Void) {
        guard !working else { return }
        working = true
        progress = 0
        lastClip = nil
        task = Task {
            defer { working = false }
            do {
                let url = try await make(video, range: range, stream: stream)
                try Task.checkCancellation()
                let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
                let record = DownloadRecord(
                    id: "\(video.id)-clip-\(Int(range.lowerBound))-\(Int(range.upperBound))-\(Int(Date().timeIntervalSince1970))",
                    video: video,
                    kind: .clip,
                    height: nil,
                    fileName: url.lastPathComponent,
                    bytes: bytes,
                    duration: range.upperBound - range.lowerBound,
                    createdAt: Date(),
                    clipStart: range.lowerBound
                )
                model.downloads.addClip(record)
                lastClip = record
                progress = 1
                if model.settings.settings.clipsToPhotos, await PhotoSaver.saveVideo(url) {
                    model.messages.success("Clip saved to Photos and Downloads")
                } else {
                    model.messages.success("Clip saved to Downloads")
                }
                done(url)
            } catch is CancellationError {
            } catch {
                if !Task.isCancelled { model.messages.error("The clip couldn't be made: \(error.localizedDescription)") }
            }
        }
    }

    private func make(_ video: VideoItem, range: ClosedRange<Double>, stream: StreamInfo?) async throws -> URL {
        let name = DownloadManager.safeName(video.title.isEmpty ? video.id : video.title)
        let output = DownloadManager.folder.appendingPathComponent("\(name) clip \(Format.clock(range.lowerBound).replacingOccurrences(of: ":", with: "."))–\(Format.clock(range.upperBound).replacingOccurrences(of: ":", with: ".")).mp4")
        try? FileManager.default.removeItem(at: output)
        let timeRange = CMTimeRange(
            start: CMTime(seconds: range.lowerBound, preferredTimescale: 600),
            end: CMTime(seconds: range.upperBound, preferredTimescale: 600)
        )

        // 1. From the downloaded file, when there is one.
        if let local = model.downloads.localVideo(video.id), local.kind == .video {
            try await MediaMerger.merge(video: model.downloads.fileURL(local), audio: nil, to: output, range: timeRange, reencode: true)
            return output
        }

        // 2. Straight from YouTube's files, reading only the part needed.
        let info: StreamInfo
        if let stream, stream.videoId == video.id, (stream.expiresAt ?? .distantFuture) > Date().addingTimeInterval(60) {
            info = stream
        } else {
            info = try await model.api.player(video.id)
        }
        let preferred = model.settings.settings.clipQuality.rawValue
        let pair = info.downloadPair(maxHeight: preferred > 0 ? preferred : 720)
        guard let videoFormat = pair.video else { throw DownloadError.noFormat }
        let options: [String: Any] = [AVURLAssetHTTPUserAgentKey: info.client.streamUserAgent]
        progress = 0.1
        do {
            try await MediaMerger.merge(
                video: videoFormat.url,
                audio: pair.audio?.url,
                to: output,
                range: timeRange,
                reencode: true,
                assetOptions: options,
                length: info.duration
            )
            return output
        } catch {
            try Task.checkCancellation()
            // 3. Failing that, fetch the files whole (if they're not too big) and cut them here.
            let total = videoFormat.estimatedSize(duration: info.duration) + (pair.audio?.estimatedSize(duration: info.duration) ?? 0)
            guard total < 600 * 1024 * 1024 else { throw error }
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: temp) }
            let videoFile = temp.appendingPathComponent("video.mp4")
            try await DownloadManager.fetch(videoFormat, to: videoFile, userAgent: info.client.userAgent) { [weak self] p in
                self?.progress = 0.1 + p * 0.6
            }
            var audioFile: URL?
            if let audio = pair.audio {
                let file = temp.appendingPathComponent("audio.m4a")
                try await DownloadManager.fetch(audio, to: file, userAgent: info.client.userAgent) { [weak self] p in
                    self?.progress = 0.7 + p * 0.2
                }
                audioFile = file
            }
            for file in [videoFile, audioFile].compactMap({ $0 }) { MP4Header.fix(fileAt: file) }
            try await MediaMerger.merge(video: videoFile, audio: audioFile, to: output, range: timeRange, reencode: true, length: info.duration)
            return output
        }
    }
}
