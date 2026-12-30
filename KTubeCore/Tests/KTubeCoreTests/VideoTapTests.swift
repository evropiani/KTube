import XCTest
@testable import KTubeCore

/** What a tap on a video does while one is open in the player. */
final class VideoTapTests: XCTestCase {
    private func tap(_ id: String, playlist: String? = nil, at start: Double? = nil, open: String?, in list: String? = nil, goesOn: Bool = true) -> VideoTap {
        VideoTap.on(id, playlist: playlist, at: start, open: open, openPlaylist: list, goesOn: goesOn)
    }

    func testAnotherVideoPlays() {
        XCTAssertEqual(tap("new", open: "old"), .play)
        XCTAssertEqual(tap("new", open: nil), .play)
    }

    func testTheVideoThatPlaysOpensThePlayer() {
        XCTAssertEqual(tap("same", open: "same"), .open)
    }

    func testAPlaylistItPlaysFromStays() {
        // Tapped on Home while it plays from a playlist, or tapped in that playlist.
        XCTAssertEqual(tap("same", open: "same", in: "list"), .open)
        XCTAssertEqual(tap("same", playlist: "list", open: "same", in: "list"), .open)
    }

    func testTappedInAPlaylistItGoesOnFromThatOne() {
        XCTAssertEqual(tap("same", playlist: "list", open: "same"), .openInPlaylist("list"))
        XCTAssertEqual(tap("same", playlist: "list", open: "same", in: "other"), .openInPlaylist("list"))
    }

    func testOneThatEndedOrFailedPlaysAgain() {
        XCTAssertEqual(tap("same", open: "same", goesOn: false), .play)
    }

    func testALinkToAMomentGoesThere() {
        XCTAssertEqual(tap("same", at: 90, open: "same"), .play)
    }
}
