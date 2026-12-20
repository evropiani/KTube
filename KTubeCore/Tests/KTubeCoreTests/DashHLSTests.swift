import XCTest
@testable import KTubeCore

final class DashHLSTests: XCTestCase {
    /** A sidx box (version 0) with the given pieces: (size in bytes, duration in timescale units). */
    static func sidx(timescale: UInt32, firstOffset: UInt32 = 0, refs: [(UInt32, UInt32)]) -> Data {
        var body: [UInt8] = []
        func u32(_ v: UInt32) { body += [UInt8(v >> 24), UInt8(v >> 16 & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)] }
        func u16(_ v: UInt16) { body += [UInt8(v >> 8), UInt8(v & 0xFF)] }
        u32(0) // version 0, flags
        u32(1) // reference_ID
        u32(timescale)
        u32(0) // earliest_presentation_time
        u32(firstOffset)
        u16(0) // reserved
        u16(UInt16(refs.count))
        for (size, duration) in refs {
            u32(size & 0x7FFF_FFFF)
            u32(duration)
            u32(0x9000_0000) // starts with SAP, type 1
        }
        let size = UInt32(8 + body.count)
        var box: [UInt8] = [UInt8(size >> 24), UInt8(size >> 16 & 0xFF), UInt8(size >> 8 & 0xFF), UInt8(size & 0xFF)]
        box += Array("sidx".utf8)
        return Data(box + body)
    }

    func testReadsTheIndex() throws {
        // The index sits at bytes 741…: pieces start right after it.
        let box = Self.sidx(timescale: 1000, refs: [(1000, 5005), (2000, 5005), (1500, 2500)])
        let start: Int64 = 741
        let segments = try XCTUnwrap(DashHLS.segments(index: box, start: start))
        XCTAssertEqual(segments.count, 3)
        let first = start + Int64(box.count)
        XCTAssertEqual(segments[0], DashHLS.Segment(offset: first, size: 1000, duration: 5.005))
        XCTAssertEqual(segments[1].offset, first + 1000)
        XCTAssertEqual(segments[2].offset, first + 3000)
        XCTAssertEqual(segments[2].duration, 2.5, accuracy: 0.0001)
        // A first_offset moves them all.
        let shifted = try XCTUnwrap(DashHLS.segments(index: Self.sidx(timescale: 90000, firstOffset: 16, refs: [(10, 450000)]), start: 0))
        XCTAssertEqual(shifted[0].offset, Int64(Self.sidx(timescale: 90000, refs: [(10, 450000)]).count) + 16)
        XCTAssertEqual(shifted[0].duration, 5, accuracy: 0.0001)
    }

    func testRejectsWhatIsntAnIndex() {
        XCTAssertNil(DashHLS.segments(index: Data("not an index at all, just text".utf8), start: 0))
        XCTAssertNil(DashHLS.segments(index: Data(), start: 0))
        // Cut short.
        XCTAssertNil(DashHLS.segments(index: Self.sidx(timescale: 1000, refs: [(1, 1), (2, 2)]).prefix(40), start: 0))
    }

    func testMediaPlaylist() {
        let url = URL(string: "https://rr1.googlevideo.com/videoplayback?id=1&itag=137&range_ok=yes")!
        let text = DashHLS.mediaPlaylist(url: url, initRange: 0...740, segments: [
            DashHLS.Segment(offset: 2000, size: 100, duration: 5.005),
            DashHLS.Segment(offset: 2100, size: 200, duration: 4.2),
        ])
        let lines = text.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.first, "#EXTM3U")
        XCTAssertTrue(lines.contains("#EXT-X-TARGETDURATION:6"))
        XCTAssertTrue(lines.contains("#EXT-X-PLAYLIST-TYPE:VOD"))
        XCTAssertTrue(lines.contains("#EXT-X-MAP:URI=\"\(url.absoluteString)\",BYTERANGE=\"741@0\""))
        XCTAssertTrue(lines.contains("#EXT-X-BYTERANGE:100@2000"))
        XCTAssertTrue(lines.contains("#EXTINF:4.200,"))
        XCTAssertEqual(lines.filter { $0 == url.absoluteString }.count, 2)
        XCTAssertEqual(lines.last, "#EXT-X-ENDLIST")
    }

    func format(_ itag: Int, _ mime: String, _ codecs: String, w: Int? = nil, h: Int? = nil, fps: Int? = nil, bitrate: Int, ranges: Bool = true, track: String? = nil, isDefault: Bool = true) -> StreamFormat {
        StreamFormat(itag: itag, url: URL(string: "https://example.com/\(itag)")!, mimeType: mime, codecs: codecs, bitrate: bitrate, width: w, height: h, fps: fps,
                     initRange: ranges ? 0...700 : nil, indexRange: ranges ? 701...2000 : nil, audioTrackName: track, isDefaultAudioTrack: isDefault)
    }

    var youTubeLike: [StreamFormat] {
        [
            format(18, "video/mp4", "avc1.42001E, mp4a.40.2", w: 640, h: 360, fps: 30, bitrate: 500_000, ranges: false),
            format(137, "video/mp4", "avc1.640028", w: 1920, h: 1080, fps: 30, bitrate: 4_000_000),
            format(299, "video/mp4", "avc1.64002a", w: 1920, h: 1080, fps: 60, bitrate: 6_000_000),
            format(136, "video/mp4", "avc1.4d401f", w: 1280, h: 720, fps: 30, bitrate: 2_000_000),
            format(134, "video/mp4", "avc1.4d401e", w: 640, h: 360, fps: 30, bitrate: 600_000),
            format(248, "video/webm", "vp9", w: 1920, h: 1080, fps: 30, bitrate: 3_000_000),
            format(401, "video/mp4", "av01.0.12M.08", w: 3840, h: 2160, fps: 30, bitrate: 20_000_000),
            format(140, "audio/mp4", "mp4a.40.2", bitrate: 130_000),
            format(139, "audio/mp4", "mp4a.40.5", bitrate: 49_000),
            format(251, "audio/webm", "opus", bitrate: 140_000),
        ]
    }

    func testChoosesH264AndAAC() throws {
        let choice = try XCTUnwrap(DashHLS.choice(StreamInfo(videoId: "x", formats: youTubeLike)))
        // One per size, the 60 fps one at 1080p; no VP9, no AV1, no muxed file.
        XCTAssertEqual(choice.videos.map(\.itag), [134, 136, 299])
        XCTAssertEqual(choice.audio.itag, 140)
    }

    func testWhatCantPlayThisWay() {
        XCTAssertNil(DashHLS.choice(StreamInfo(videoId: "x", isLive: true, formats: youTubeLike)))
        // No index on the files.
        XCTAssertNil(DashHLS.choice(StreamInfo(videoId: "x", formats: youTubeLike.map { f in
            var g = f
            g.indexRange = nil
            return g
        })))
        // Dubbed: two languages.
        let dubbed = youTubeLike + [format(140, "audio/mp4", "mp4a.40.2", bitrate: 130_000, track: "Deutsch", isDefault: false)]
        var original = dubbed
        original[7].audioTrackName = "English original"
        XCTAssertNil(DashHLS.choice(StreamInfo(videoId: "x", formats: original)))
    }

    func testMasterPlaylist() throws {
        let choice = try XCTUnwrap(DashHLS.choice(StreamInfo(videoId: "x", formats: youTubeLike)))
        let master = DashHLS.masterPlaylist(choice, maxShortSide: 720) { "ktube-files://local/t/\($0.itag).m3u8" }
        let variants = HLSMaster.variants(master)
        // The size to start with first, then the rest.
        XCTAssertEqual(variants.map(\.uri), ["ktube-files://local/t/136.m3u8", "ktube-files://local/t/134.m3u8", "ktube-files://local/t/299.m3u8"])
        XCTAssertEqual(variants[0].codecs, "avc1.4d401f,mp4a.40.2")
        XCTAssertEqual(variants[0].bandwidth, 2_130_000)
        XCTAssertEqual(variants[2].height, 1080)
        XCTAssertTrue(master.contains("#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID=\"audio\",NAME=\"Default\",DEFAULT=YES,AUTOSELECT=YES,URI=\"ktube-files://local/t/140.m3u8\""))
        XCTAssertTrue(master.contains("FRAME-RATE=60"))
        // No limit: 1080p first; a cap leaves the sharper ones out.
        XCTAssertEqual(HLSMaster.variants(DashHLS.masterPlaylist(choice, maxShortSide: nil) { "\($0.itag)" }).first?.uri, "299")
        XCTAssertEqual(HLSMaster.variants(DashHLS.masterPlaylist(choice, maxShortSide: 720, dropAbove: 720) { "\($0.itag)" }).map(\.uri), ["136", "134"])
        // Smaller than anything: the smallest.
        XCTAssertEqual(HLSMaster.variants(DashHLS.masterPlaylist(choice, maxShortSide: 144) { "\($0.itag)" }).first?.uri, "134")
        // An upright Short: 1080×1920 counts as 1080p.
        let upright = DashHLS.Choice(videos: [format(1, "video/mp4", "avc1.640028", w: 720, h: 1280, bitrate: 1), format(2, "video/mp4", "avc1.640028", w: 1080, h: 1920, bitrate: 2)], audio: choice.audio)
        XCTAssertEqual(HLSMaster.variants(DashHLS.masterPlaylist(upright, maxShortSide: 1080) { "\($0.itag)" }).first?.uri, "2")
    }
}
