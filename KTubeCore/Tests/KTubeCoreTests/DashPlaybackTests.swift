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

    /** The test files as YouTube would list them, or nil when CI didn't make them. */
    static func filesForTests() throws -> (formats: [StreamFormat], dir: String, base: String)? {
        let env = ProcessInfo.processInfo.environment
        guard let base = env["KTUBE_DASH_BASE"], let dir = env["KTUBE_DASH_DIR"],
              FileManager.default.fileExists(atPath: URL(fileURLWithPath: dir).appendingPathComponent("v720.mp4").path) else {
            return nil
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
        return (formats, dir, base)
    }

    static func noFiles() -> XCTSkip { XCTSkip("no test files (KTUBE_DASH_DIR, KTUBE_DASH_BASE)") }

    /** Waits until KTube's loader listens on the phone (here: this machine). */
    static func loaderReady() async throws {
        FilesPlayback.shared.startServer()
        for _ in 0..<50 where !FilesPlayback.shared.serverReady {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertTrue(FilesPlayback.shared.serverReady, "the loader's server never listened")
    }

    /** Straight from the files, as when the loader isn't running. */
    func testPlaysAndJumpsToMinuteTen() async throws {
        guard let files = try Self.filesForTests() else { throw Self.noFiles() }
        let info = StreamInfo(videoId: "test", duration: 700, formats: files.formats, client: .visionOS)
        let asset = try XCTUnwrap(FilesPlayback.shared.asset(for: info, maxShortSide: 720, direct: true))
        XCTAssertEqual(asset.url.scheme, FilesPlayback.scheme)
        let result = await Self.play(asset, seekTo: 600)
        print("dash result: first play \(result.first.map { "\($0) ms" } ?? "never"), after the jump \(result.afterSeek.map { "\($0) ms" } ?? "never"), size \(result.size), errors \(result.errors)")
        XCTAssertNotNil(result.first, "it never started")
        XCTAssertLessThan(result.first ?? .max, 8000)
        XCTAssertNotNil(result.afterSeek, "it never played after the jump")
        XCTAssertLessThan(result.afterSeek ?? .max, 8000)
        XCTAssertGreaterThan(result.position, 600)
    }

    /** Through KTube's loader and its server on 127.0.0.1. */
    func testPlaysThroughTheLoaderAndJumps() async throws {
        guard let files = try Self.filesForTests() else { throw Self.noFiles() }
        try await Self.loaderReady()
        let info = StreamInfo(videoId: "test", duration: 700, formats: files.formats, client: .visionOS)
        let asset = try XCTUnwrap(FilesPlayback.shared.asset(for: info, maxShortSide: 720))
        XCTAssertTrue(FilesPlayback.isLocal(asset.url), "not through the loader: \(asset.url)")
        let result = await Self.play(asset, seekTo: 600)
        print("dash loader result: first play \(result.first.map { "\($0) ms" } ?? "never"), after the jump \(result.afterSeek.map { "\($0) ms" } ?? "never"), size \(result.size), speed \(FilesPlayback.shared.loaderSpeed.map { "\(Int($0 / 1000)) kbit/s" } ?? "-"), errors \(result.errors)")
        XCTAssertNotNil(result.first, "it never started")
        XCTAssertLessThan(result.first ?? .max, 8000)
        XCTAssertNotNil(result.afterSeek, "it never played after the jump")
        XCTAssertLessThan(result.afterSeek ?? .max, 8000)
        XCTAssertGreaterThan(result.position, 600)
    }

    /** The loader's server hands out the playlists, the header and the pieces byte for byte. */
    func testLoaderServesTheFilesPieces() async throws {
        guard let files = try Self.filesForTests() else { throw Self.noFiles() }
        try await Self.loaderReady()
        let info = StreamInfo(videoId: "test", duration: 700, formats: files.formats, client: .visionOS)
        let asset = try XCTUnwrap(FilesPlayback.shared.asset(for: info, maxShortSide: 720))
        let base = asset.url.deletingLastPathComponent()
        func get(_ path: String, range: String? = nil) async throws -> (Data, Int) {
            var request = URLRequest(url: base.appendingPathComponent(path))
            if let range { request.setValue(range, forHTTPHeaderField: "Range") }
            let (data, response) = try await URLSession.shared.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        }
        let (master, masterStatus) = try await get("master.m3u8")
        XCTAssertEqual(masterStatus, 200)
        XCTAssertTrue(String(decoding: master, as: UTF8.self).contains("136.m3u8"))
        let (playlist, _) = try await get("136.m3u8")
        let text = String(decoding: playlist, as: UTF8.self)
        XCTAssertTrue(text.contains("#EXT-X-MAP:URI=\"136/init.mp4\""), text.prefix(400).description)
        XCTAssertTrue(text.contains("\n136/5.mp4\n"))

        let file = try Data(contentsOf: URL(fileURLWithPath: files.dir).appendingPathComponent("v720.mp4"), options: .mappedIfSafe)
        let format = files.formats[1]
        let initRange = try XCTUnwrap(format.initRange)
        let (header, _) = try await get("136/init.mp4")
        XCTAssertEqual(header, file.subdata(in: Int(initRange.lowerBound)..<Int(initRange.upperBound + 1)))
        let indexRange = try XCTUnwrap(format.indexRange)
        let segments = try XCTUnwrap(DashHLS.segments(index: file.subdata(in: Int(indexRange.lowerBound)..<Int(indexRange.upperBound + 1)), start: indexRange.lowerBound))
        let s = segments[5]
        let expected = file.subdata(in: Int(s.offset)..<Int(s.offset + s.size))
        let (piece, pieceStatus) = try await get("136/5.mp4")
        XCTAssertEqual(pieceStatus, 200)
        XCTAssertEqual(piece, expected)
        let (part, partStatus) = try await get("136/5.mp4", range: "bytes=10-19")
        XCTAssertEqual(partStatus, 206)
        XCTAssertEqual(part, expected.subdata(in: 10..<20))
        let (_, missing) = try await get("136/99999.mp4")
        XCTAssertEqual(missing, 404)
    }

    /**
     * A piece whose first request doesn't answer, or stops halfway, still
     * comes in a few seconds: the loader sends it again (the test server
     * holds the first request for each range 12 s).
     */
    func testLoaderSendsSlowPiecesAgain() async throws {
        guard let files = try Self.filesForTests() else { throw Self.noFiles() }
        let file = try Data(contentsOf: URL(fileURLWithPath: files.dir).appendingPathComponent("v720.mp4"), options: .mappedIfSafe)
        let format = files.formats[1]
        let initRange = try XCTUnwrap(format.initRange)
        let indexRange = try XCTUnwrap(format.indexRange)
        let segments = try XCTUnwrap(DashHLS.segments(index: file.subdata(in: Int(indexRange.lowerBound)..<Int(indexRange.upperBound + 1)), start: indexRange.lowerBound))
        let loader = PieceLoader()
        for (trick, n) in [("hang", 7), ("stall", 8)] {
            let source = PieceLoader.Source(url: URL(string: "\(files.base)/\(trick)/v720.mp4")!, agent: "KTube test", initRange: initRange, segments: segments, name: trick)
            let began = Date()
            let data = try await loader.piece(n, of: source, token: "slow-\(trick)", key: "136", ahead: 0)
            let seconds = Date().timeIntervalSince(began)
            print("dash loader \(trick): piece \(n) (\(data.count) bytes) in \(String(format: "%.1f", seconds)) s")
            let s = segments[n]
            XCTAssertEqual(data, file.subdata(in: Int(s.offset)..<Int(s.offset + s.size)), trick)
            XCTAssertLessThan(seconds, 8, "\(trick): the piece waited for the slow request")
        }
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
