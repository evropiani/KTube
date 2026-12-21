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

    func format(_ itag: Int, _ mime: String, _ codecs: String, w: Int? = nil, h: Int? = nil, fps: Int? = nil, bitrate: Int, average: Int? = nil, ranges: Bool = true, track: String? = nil, isDefault: Bool = true, language: String? = nil) -> StreamFormat {
        StreamFormat(itag: itag, url: URL(string: "https://example.com/\(itag)\(language.map { "?lang=\($0)" } ?? "")")!, mimeType: mime, codecs: codecs, bitrate: bitrate, width: w, height: h, fps: fps,
                     initRange: ranges ? 0...700 : nil, indexRange: ranges ? 701...2000 : nil, audioTrackName: track, isDefaultAudioTrack: isDefault, averageBitrate: average, audioLanguage: language)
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
        XCTAssertEqual(DashHLS.whyNot(StreamInfo(videoId: "x", isLive: true, formats: youTubeLike)), "live")
        XCTAssertEqual(DashHLS.whyNot(StreamInfo(videoId: "x", formats: youTubeLike.filter { !$0.hasVideo })), "no H.264 video with an index")
        XCTAssertEqual(DashHLS.whyNot(StreamInfo(videoId: "x", formats: youTubeLike.filter { $0.hasVideo })), "no AAC audio with an index")
        XCTAssertNil(DashHLS.whyNot(StreamInfo(videoId: "x", formats: youTubeLike)))
    }

    /** A dubbed video as YouTube sends it: every language's AAC file is itag 140; none marked the default. */
    var dubbed: [StreamFormat] {
        youTubeLike.filter { $0.hasVideo } + [
            format(140, "audio/mp4", "mp4a.40.2", bitrate: 130_000, track: "German (Germany) dubbed-auto", isDefault: false, language: "de-DE"),
            format(140, "audio/mp4", "mp4a.40.2", bitrate: 130_000, track: "English (United States) original", isDefault: false, language: "en-US"),
            format(139, "audio/mp4", "mp4a.40.5", bitrate: 49_000, track: "English (United States) original", isDefault: false, language: "en-US"),
            format(140, "audio/mp4", "mp4a.40.2", bitrate: 130_000, track: "Spanish (Spain) dubbed-auto", isDefault: false, language: "es-ES"),
        ]
    }

    func testDubbedPlaysFromTheFiles() throws {
        let choice = try XCTUnwrap(DashHLS.choice(StreamInfo(videoId: "x", formats: dubbed)))
        // The original first, the best of each language, then the dubs as YouTube lists them.
        XCTAssertEqual(choice.audios.map(\.audioLanguage), ["en-US", "de-DE", "es-ES"])
        XCTAssertEqual(choice.audio.audioLanguage, "en-US")
        XCTAssertEqual(choice.audio.itag, 140)
        // Each language's playlist has a name of its own.
        XCTAssertEqual(choice.audios.map { DashHLS.key($0, in: choice) }, ["140", "140-1", "140-2"])
        XCTAssertEqual(DashHLS.key(choice.videos[0], in: choice), "134")

        let uri: (StreamFormat) -> String = { "ktube-files://local/t/\(DashHLS.key($0, in: choice)).m3u8" }
        let master = DashHLS.masterPlaylist(choice, maxShortSide: 720, uri: uri)
        let audio = master.split(separator: "\n").filter { $0.hasPrefix("#EXT-X-MEDIA:") }
        XCTAssertEqual(audio.count, 3)
        XCTAssertEqual(String(audio[0]), "#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID=\"audio\",NAME=\"English (United States) original\",LANGUAGE=\"en-US\",DEFAULT=YES,AUTOSELECT=YES,URI=\"ktube-files://local/t/140.m3u8\"")
        XCTAssertTrue(audio[1].contains("NAME=\"German (Germany) dubbed-auto\",LANGUAGE=\"de-DE\",DEFAULT=NO,AUTOSELECT=NO,URI=\"ktube-files://local/t/140-1.m3u8\""))
        // The language asked for in Settings starts instead; one that isn't there, the original.
        let german = DashHLS.masterPlaylist(choice, maxShortSide: 720, audio: .language("de"), uri: uri)
        XCTAssertTrue(german.contains("NAME=\"German (Germany) dubbed-auto\",LANGUAGE=\"de-DE\",DEFAULT=YES,AUTOSELECT=YES"))
        XCTAssertTrue(german.contains("NAME=\"English (United States) original\",LANGUAGE=\"en-US\",DEFAULT=NO"))
        XCTAssertEqual(DashHLS.startAudio(choice, preference: .language("fr")), choice.audio)
        XCTAssertEqual(DashHLS.startAudio(choice, preference: .language("en")), choice.audio)
        // One language: as before.
        let plain = try XCTUnwrap(DashHLS.choice(StreamInfo(videoId: "x", formats: youTubeLike)))
        XCTAssertEqual(plain.audios.count, 1)
        XCTAssertEqual(DashHLS.key(plain.audio, in: plain), "140")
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
        // Picked by hand: that size only, so the player can't change it.
        XCTAssertEqual(HLSMaster.variants(DashHLS.masterPlaylist(choice, maxShortSide: 720, single: true) { "\($0.itag)" }).map(\.uri), ["136"])
        XCTAssertEqual(HLSMaster.variants(DashHLS.masterPlaylist(choice, maxShortSide: 2160, single: true) { "\($0.itag)" }).map(\.uri), ["299"])
    }

    /** YouTube-like sizes with what they need on average, well under their peak. */
    var withAverages: [StreamFormat] {
        [
            format(134, "video/mp4", "avc1.4d401e", w: 640, h: 360, fps: 30, bitrate: 600_000, average: 350_000),
            format(135, "video/mp4", "avc1.4d401e", w: 854, h: 480, fps: 30, bitrate: 1_100_000, average: 650_000),
            format(136, "video/mp4", "avc1.4d401f", w: 1280, h: 720, fps: 30, bitrate: 2_000_000, average: 1_200_000),
            format(137, "video/mp4", "avc1.640028", w: 1920, h: 1080, fps: 30, bitrate: 4_000_000, average: 2_300_000),
            format(140, "audio/mp4", "mp4a.40.2", bitrate: 130_000, average: 128_000),
        ]
    }

    func testAverageBandwidth() throws {
        let choice = try XCTUnwrap(DashHLS.choice(StreamInfo(videoId: "x", formats: withAverages)))
        let master = DashHLS.masterPlaylist(choice, maxShortSide: 1080) { "\($0.itag)" }
        // The peak stays BANDWIDTH; the average comes beside it.
        XCTAssertTrue(master.contains("BANDWIDTH=4130000,AVERAGE-BANDWIDTH=2428000,"))
        XCTAssertEqual(HLSMaster.variants(master).first?.bandwidth, 4_130_000)
        // Without YouTube's average: the file's size over its length, else the peak.
        var sized = withAverages[3]
        sized.averageBitrate = nil
        sized.contentLength = 25_000_000
        sized.durationMs = 100_000
        XCTAssertEqual(sized.averageNeed, 2_000_000)
        sized.contentLength = nil
        XCTAssertEqual(sized.averageNeed, 4_000_000)
        // Never above the peak in the playlist.
        var odd = withAverages
        odd[3].averageBitrate = 9_000_000
        let oddChoice = try XCTUnwrap(DashHLS.choice(StreamInfo(videoId: "x", formats: odd)))
        XCTAssertEqual(DashHLS.sizes(oddChoice).last?.average, DashHLS.sizes(oddChoice).last?.peak)
    }

    func testStartSize() throws {
        let choice = try XCTUnwrap(DashHLS.choice(StreamInfo(videoId: "x", formats: withAverages)))
        let sizes = DashHLS.sizes(choice)
        XCTAssertEqual(sizes.map(\.side), [360, 480, 720, 1080])
        XCTAssertEqual(sizes[3].average, 2_428_000)
        // Nothing measured yet: 720p.
        XCTAssertEqual(DashHLS.startSide(sizes, bitsPerSecond: nil, limit: 1080), 720)
        XCTAssertEqual(DashHLS.startSide(sizes, bitsPerSecond: nil, limit: 480), 480)
        // Fast: 1080p; the limit still counts.
        XCTAssertEqual(DashHLS.startSide(sizes, bitsPerSecond: 30_000_000, limit: 1080), 1080)
        XCTAssertEqual(DashHLS.startSide(sizes, bitsPerSecond: 30_000_000, limit: 720), 720)
        // 1080p needs 2.4 Mbit/s on average: 3 Mbit/s isn't room enough, 720p it is.
        XCTAssertEqual(DashHLS.startSide(sizes, bitsPerSecond: 3_000_000, limit: 1080), 720)
        XCTAssertEqual(DashHLS.startSide(sizes, bitsPerSecond: 3_700_000, limit: 1080), 1080)
        // Slower than anything: the smallest.
        XCTAssertEqual(DashHLS.startSide(sizes, bitsPerSecond: 100_000, limit: 1080), 360)
        // Stepping up asks for more room than starting.
        XCTAssertTrue(DashHLS.carries(3_700_000, sizes[3]))
        XCTAssertFalse(DashHLS.carriesEasily(3_700_000, sizes[3]))
        XCTAssertTrue(DashHLS.carriesEasily(4_400_000, sizes[3]))
        // The sizes a capped playlist offers.
        XCTAssertEqual(DashHLS.sizes(choice, dropAbove: 720).map(\.side), [360, 480, 720])
    }

    func testFloor() throws {
        var formats = withAverages
        formats.insert(format(160, "video/mp4", "avc1.4d400c", w: 256, h: 144, fps: 30, bitrate: 110_000, average: 80_000), at: 0)
        formats.insert(format(133, "video/mp4", "avc1.4d4015", w: 426, h: 240, fps: 30, bitrate: 250_000, average: 160_000), at: 1)
        let choice = try XCTUnwrap(DashHLS.choice(StreamInfo(videoId: "x", formats: formats)))
        let sizes = DashHLS.sizes(choice)
        XCTAssertEqual(sizes.map(\.side), [144, 240, 360, 480, 720, 1080])
        // Starting sharp: nothing under 360p.
        XCTAssertEqual(DashHLS.floorSide(sizes, start: 1080), 360)
        XCTAssertEqual(DashHLS.floorSide(sizes, start: 720), 360)
        // Starting small: two sizes below the start stay.
        XCTAssertEqual(DashHLS.floorSide(sizes, start: 480), 240)
        XCTAssertNil(DashHLS.floorSide(sizes, start: 360))
        XCTAssertNil(DashHLS.floorSide(sizes, start: 144))
        let master = DashHLS.masterPlaylist(choice, maxShortSide: 1080, dropBelow: 360) { "\($0.itag)" }
        XCTAssertEqual(HLSMaster.variants(master).map(\.uri), ["137", "134", "135", "136"])
        XCTAssertEqual(DashHLS.sizes(choice, dropBelow: 360).map(\.side), [360, 480, 720, 1080])
        // Above everything: the sizes stay.
        XCTAssertEqual(DashHLS.sizes(choice, dropBelow: 4000).count, 6)
    }
}
