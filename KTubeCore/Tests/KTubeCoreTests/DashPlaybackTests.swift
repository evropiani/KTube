#if canImport(AVFoundation)
import AVFoundation
import XCTest
@testable import KTubeCore

/**
 * AVPlayer playing through FilesPlayback, from files shaped like YouTube's
 * (fragmented MP4 with an index), served with byte ranges on this machine.
 * CI makes them with ffmpeg: set KTUBE_DASH_DIR (where they are) and
 * KTUBE_DASH_BASE (the address serving that folder).
 */
final class DashPlaybackTests: XCTestCase {
    /** The header's and the index's byte ranges, from the file's top-level boxes. */
    static func ranges(_ data: Data) -> (ClosedRange<Int64>, ClosedRange<Int64>)? {
        let b = [UInt8](data.prefix(4 << 20))
        var at = 0
        var moovEnd: Int?
        while at + 8 <= b.count {
            let size = Int(b[at]) << 24 | Int(b[at + 1]) << 16 | Int(b[at + 2]) << 8 | Int(b[at + 3])
            let type = String(decoding: b[(at + 4)..<(at + 8)], as: UTF8.self)
            guard size >= 8 else { return nil }
            if type == "moov" { moovEnd = at + size }
            if type == "sidx", let moovEnd {
                return (0...Int64(moovEnd - 1), Int64(at)...Int64(at + size - 1))
            }
            if type == "moof" { return nil }
            at += size
        }
        return nil
    }

    func testPlaysAndJumpsToMinuteTen() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let base = env["KTUBE_DASH_BASE"], let dir = env["KTUBE_DASH_DIR"],
              FileManager.default.fileExists(atPath: URL(fileURLWithPath: dir).appendingPathComponent("v720.mp4").path) else {
            throw XCTSkip("no test files (KTUBE_DASH_DIR, KTUBE_DASH_BASE)")
        }
        func format(_ name: String, itag: Int, mime: String, codecs: String, w: Int?, h: Int?, bitrate: Int) throws -> StreamFormat {
            let data = try Data(contentsOf: URL(fileURLWithPath: dir).appendingPathComponent(name), options: .mappedIfSafe)
            let (initRange, indexRange) = try XCTUnwrap(Self.ranges(data), "no header + index at the start of \(name)")
            let index = data.subdata(in: Int(indexRange.lowerBound)..<Int(indexRange.upperBound + 1))
            let segments = try XCTUnwrap(DashHLS.segments(index: index, start: indexRange.lowerBound))
            let total = segments.reduce(0) { $0 + $1.duration }
            print("dash \(name): header \(initRange), index \(indexRange), \(segments.count) pieces, \(String(format: "%.1f", total)) s, last ends at \(segments.last.map { $0.offset + $0.size } ?? 0) of \(data.count)")
            // The pieces run to the end of the file, but for what may follow them (ffmpeg's mfra box).
            let end = segments.last.map { $0.offset + $0.size } ?? 0
            XCTAssertLessThanOrEqual(end, Int64(data.count))
            XCTAssertGreaterThan(end, Int64(data.count) - 65536, "the pieces should reach the end of the file")
            XCTAssertEqual(total, 700, accuracy: 1)
            return StreamFormat(itag: itag, url: URL(string: "\(base)/\(name)")!, mimeType: mime, codecs: codecs, bitrate: bitrate, width: w, height: h, fps: 30,
                                contentLength: Int64(data.count), initRange: initRange, indexRange: indexRange)
        }
        let formats = [
            try format("v360.mp4", itag: 134, mime: "video/mp4", codecs: "avc1.64001f", w: 640, h: 360, bitrate: 700_000),
            try format("v720.mp4", itag: 136, mime: "video/mp4", codecs: "avc1.64001f", w: 1280, h: 720, bitrate: 1_600_000),
            try format("a.mp4", itag: 140, mime: "audio/mp4", codecs: "mp4a.40.2", w: nil, h: nil, bitrate: 130_000),
        ]
        let info = StreamInfo(videoId: "test", duration: 700, formats: formats, client: .visionOS)
        let asset = try XCTUnwrap(FilesPlayback.shared.asset(for: info, maxShortSide: 720))
        let result = await Self.play(asset, seekTo: 600)
        print("dash result: first play \(result.first.map { "\($0) ms" } ?? "never"), after the jump \(result.afterSeek.map { "\($0) ms" } ?? "never"), size \(result.size), errors \(result.errors)")
        XCTAssertNotNil(result.first, "it never started")
        XCTAssertLessThan(result.first ?? .max, 8000)
        XCTAssertNotNil(result.afterSeek, "it never played after the jump")
        XCTAssertLessThan(result.afterSeek ?? .max, 8000)
        XCTAssertGreaterThan(result.position, 600)
    }

    struct Result {
        var first: Int?
        var afterSeek: Int?
        var position: Double = 0
        var size = ""
        var errors: [String] = []
    }

    @MainActor
    static func play(_ asset: AVURLAsset, seekTo: Double) async -> Result {
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 0
        item.startsOnFirstEligibleVariant = true
        // Something must draw the picture, or AVPlayer may not decode it.
        item.add(AVPlayerItemVideoOutput(pixelBufferAttributes: nil))
        let player = AVPlayer(playerItem: item)
        var result = Result()
        func ms(_ since: Date) -> Int { Int(Date().timeIntervalSince(since) * 1000) }
        let started = Date()
        player.playImmediately(atRate: 1)
        for _ in 0..<150 {
            try? await Task.sleep(nanoseconds: 100_000_000)
            if player.currentTime().seconds > 0.5, player.timeControlStatus == .playing { result.first = ms(started); break }
            if item.status == .failed { break }
        }
        if result.first != nil {
            let jump = Date()
            _ = await player.seek(to: CMTime(seconds: seekTo, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            for _ in 0..<150 {
                try? await Task.sleep(nanoseconds: 100_000_000)
                if player.currentTime().seconds > seekTo + 0.5, player.timeControlStatus == .playing { result.afterSeek = ms(jump); break }
                if item.status == .failed { break }
            }
        }
        result.position = player.currentTime().seconds
        result.size = "\(Int(item.presentationSize.width))x\(Int(item.presentationSize.height))"
        if let error = item.error { result.errors.append("\(error)") }
        for e in item.errorLog()?.events ?? [] {
            result.errors.append("\(e.errorDomain) \(e.errorStatusCode) \(e.errorComment ?? "") \(e.uri ?? "")")
        }
        player.pause()
        player.replaceCurrentItem(with: nil)
        return result
    }
}
#endif
