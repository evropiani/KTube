import XCTest
@testable import KTubeCore

final class HLSMasterTests: XCTestCase {
    /** The shape of the master playlist YouTube gives for an upright Short. */
    let short = """
    #EXTM3U
    #EXT-X-INDEPENDENT-SEGMENTS
    #EXT-X-MEDIA:URI="https://example.com/audio/233",TYPE=AUDIO,GROUP-ID="233",NAME="Default",DEFAULT=YES,AUTOSELECT=YES
    #EXT-X-MEDIA:URI="https://example.com/audio/234",TYPE=AUDIO,GROUP-ID="234",NAME="Default",DEFAULT=YES,AUTOSELECT=YES
    #EXT-X-STREAM-INF:BANDWIDTH=245000,CODECS="avc1.4D400D,mp4a.40.5",RESOLUTION=240x320,FRAME-RATE=30,AUDIO="233"
    https://example.com/v/240a
    #EXT-X-STREAM-INF:BANDWIDTH=330000,CODECS="avc1.4D400D,mp4a.40.2",RESOLUTION=240x320,FRAME-RATE=30,AUDIO="234"
    https://example.com/v/240b
    #EXT-X-STREAM-INF:BANDWIDTH=635000,CODECS="avc1.4D401E,mp4a.40.2",RESOLUTION=360x480,FRAME-RATE=30,AUDIO="234"
    https://example.com/v/360
    #EXT-X-STREAM-INF:BANDWIDTH=2875000,CODECS="avc1.4D401F,mp4a.40.2",RESOLUTION=720x960,FRAME-RATE=30,AUDIO="234"
    https://example.com/v/720
    #EXT-X-STREAM-INF:BANDWIDTH=4718000,CODECS="avc1.640028,mp4a.40.2",RESOLUTION=1080x1440,FRAME-RATE=30,AUDIO="234"
    https://example.com/v/1080
    #EXT-X-STREAM-INF:BANDWIDTH=10777000,CODECS="vp09.00.50.08,mp4a.40.2",RESOLUTION=1440x1920,FRAME-RATE=30,AUDIO="234"
    https://example.com/v/1440vp9
    """

    func testParsesVersions() {
        let variants = HLSMaster.variants(short)
        XCTAssertEqual(variants.count, 6)
        XCTAssertEqual(variants[0].shortSide, 240)
        XCTAssertEqual(variants[4].height, 1440)
        XCTAssertEqual(variants[4].codecs, "avc1.640028,mp4a.40.2")
        XCTAssertFalse(variants[5].isH264)
    }

    func testStartsWithTheVersionAsked() {
        let out = HLSMaster.preferring(short, maxShortSide: 1080)
        let variants = HLSMaster.variants(out)
        XCTAssertEqual(variants.first?.uri, "https://example.com/v/1080")
        // Nothing is lost, the rest keeps YouTube's order.
        XCTAssertEqual(variants.count, 6)
        XCTAssertEqual(variants.dropFirst().map(\.uri), ["https://example.com/v/240a", "https://example.com/v/240b", "https://example.com/v/360", "https://example.com/v/720", "https://example.com/v/1440vp9"])
        // The audio groups and header stay ahead of the versions.
        XCTAssertTrue(out.hasPrefix("#EXTM3U\n#EXT-X-INDEPENDENT-SEGMENTS\n#EXT-X-MEDIA:"))
        XCTAssertEqual(HLSMaster.variants(HLSMaster.preferring(short, maxShortSide: 720)).first?.uri, "https://example.com/v/720")
        // Between steps: the biggest that fits.
        XCTAssertEqual(HLSMaster.variants(HLSMaster.preferring(short, maxShortSide: 480)).first?.uri, "https://example.com/v/360")
        // Smaller than anything: the smallest.
        XCTAssertEqual(HLSMaster.variants(HLSMaster.preferring(short, maxShortSide: 144)).first?.uri, "https://example.com/v/240a")
        // No limit means 1080p, and never VP9 to start with.
        XCTAssertEqual(HLSMaster.variants(HLSMaster.preferring(short, maxShortSide: nil)).first?.uri, "https://example.com/v/1080")
        XCTAssertEqual(HLSMaster.variants(HLSMaster.preferring(short, maxShortSide: 2160)).first?.uri, "https://example.com/v/1080")
    }

    func testDropsSharperVersions() {
        let variants = HLSMaster.variants(HLSMaster.preferring(short, maxShortSide: 720, dropAbove: 720))
        XCTAssertEqual(variants.map(\.uri), ["https://example.com/v/720", "https://example.com/v/240a", "https://example.com/v/240b", "https://example.com/v/360"])
        // A limit below everything keeps everything rather than nothing.
        XCTAssertEqual(HLSMaster.variants(HLSMaster.preferring(short, maxShortSide: 100, dropAbove: 100)).count, 6)
    }

    /** A dubbed video: every language listed, none the default. */
    let dubbed = """
    #EXTM3U
    #EXT-X-MEDIA:URI="https://example.com/a/de",TYPE=AUDIO,GROUP-ID="234",LANGUAGE="de",NAME="Deutsch - dubbed",YT-EXT-XTAGS="Cg8KBWFjb250EgZkdWJiZWQKCgoEbGFuZxICZGU",YT-EXT-AUDIO-CONTENT-ID="de.3",DEFAULT=NO,AUTOSELECT=YES
    #EXT-X-MEDIA:URI="https://example.com/a/en",TYPE=AUDIO,GROUP-ID="234",LANGUAGE="en-US",NAME="American English - original",YT-EXT-XTAGS="ChEKBWFjb250EghvcmlnaW5hbAoNCgRsYW5nEgVlbi1VUw",YT-EXT-AUDIO-CONTENT-ID="en-US.4",DEFAULT=NO,AUTOSELECT=YES
    #EXT-X-MEDIA:URI="https://example.com/a/es",TYPE=AUDIO,GROUP-ID="234",LANGUAGE="es",NAME="Español - dubbed",DEFAULT=NO,AUTOSELECT=YES
    #EXT-X-STREAM-INF:BANDWIDTH=2875000,CODECS="avc1.4D401F,mp4a.40.2",RESOLUTION=1280x720,AUDIO="234"
    https://example.com/v/720
    """

    func testAudioTracks() {
        let tracks = HLSMaster.audioTracks(dubbed)
        XCTAssertEqual(tracks.map(\.kind), ["dubbed", "original", "dubbed"])
        XCTAssertEqual(tracks[1].language, "en-US")
        XCTAssertTrue(tracks[1].isOriginal)
    }

    func testOriginalAudioIsTheDefault() {
        let out = HLSMaster.preferring(dubbed, maxShortSide: 720)
        let lines = out.split(separator: "\n").filter { $0.contains("TYPE=AUDIO") }
        XCTAssertTrue(lines[1].contains("DEFAULT=YES") && lines[1].contains("AUTOSELECT=YES"))
        XCTAssertTrue(lines[0].contains("DEFAULT=NO") && lines[0].contains("AUTOSELECT=NO"))
        XCTAssertTrue(lines[2].contains("DEFAULT=NO") && lines[2].contains("AUTOSELECT=NO"))
        // A language asked for: its dub.
        let spanish = HLSMaster.preferring(dubbed, maxShortSide: 720, audio: .language("es-419")).split(separator: "\n").filter { $0.contains("TYPE=AUDIO") }
        XCTAssertTrue(spanish[2].contains("DEFAULT=YES"))
        XCTAssertTrue(spanish[1].contains("DEFAULT=NO"))
        // A language that isn't there: the original.
        let japanese = HLSMaster.preferring(dubbed, maxShortSide: 720, audio: .language("ja")).split(separator: "\n").filter { $0.contains("TYPE=AUDIO") }
        XCTAssertTrue(japanese[1].contains("DEFAULT=YES"))
        // One language only: untouched.
        XCTAssertTrue(HLSMaster.preferring(short, maxShortSide: 720).contains(#"NAME="Default",DEFAULT=YES,AUTOSELECT=YES"#))
    }

    func testLeavesOtherPlaylistsAlone() {
        let media = "#EXTM3U\n#EXT-X-TARGETDURATION:7\n#EXTINF:5.0,\nhttps://example.com/seg/1\n"
        XCTAssertEqual(HLSMaster.preferring(media, maxShortSide: 1080), media)
    }

    func testQuotedAttributes() {
        XCTAssertEqual(HLSMaster.value("CODECS", in: #"BANDWIDTH=1,CODECS="avc1.4D401F,mp4a.40.2",RESOLUTION=1280x720"#), "avc1.4D401F,mp4a.40.2")
        XCTAssertEqual(HLSMaster.value("RESOLUTION", in: #"BANDWIDTH=1,CODECS="avc1,mp4a",RESOLUTION=1280x720"#), "1280x720")
        XCTAssertNil(HLSMaster.value("AUDIO", in: "BANDWIDTH=1"))
    }
}
