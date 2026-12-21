#if canImport(Network)
import XCTest
@testable import KTubeCore

final class LocalServerTests: XCTestCase {
    func testByteRanges() {
        XCTAssertTrue(LocalServer.range("bytes=0-9", count: 100)! == (0, 9))
        XCTAssertTrue(LocalServer.range("bytes=90-", count: 100)! == (90, 99))
        XCTAssertTrue(LocalServer.range("bytes=-10", count: 100)! == (90, 99))
        XCTAssertTrue(LocalServer.range("bytes=50-500", count: 100)! == (50, 99))
        XCTAssertNil(LocalServer.range("bytes=100-", count: 100))
        XCTAssertNil(LocalServer.range("bytes=9-3", count: 100))
        XCTAssertNil(LocalServer.range("items=0-9", count: 100))
    }

    func testRequestLine() throws {
        let head = Data("GET /abc/137/5.mp4?x=1 HTTP/1.1\r\nHost: 127.0.0.1\r\nRange: bytes=0-1\r\nConnection: keep-alive".utf8)
        let request = try XCTUnwrap(LocalServer.parse(head))
        XCTAssertEqual(request.method, "GET")
        XCTAssertEqual(request.path, "/abc/137/5.mp4")
        XCTAssertEqual(request.headers["range"], "bytes=0-1")
        XCTAssertEqual(request.headers["connection"], "keep-alive")
    }

    func testLocalMediaPlaylist() {
        let segments = [DashHLS.Segment(offset: 800, size: 1000, duration: 5.005), DashHLS.Segment(offset: 1800, size: 900, duration: 4.2)]
        let text = DashHLS.localMediaPlaylist(folder: "137", segments: segments)
        XCTAssertTrue(text.contains("#EXT-X-MAP:URI=\"137/init.mp4\"\n"))
        XCTAssertTrue(text.contains("#EXTINF:5.005,\n137/0.mp4\n#EXTINF:4.200,\n137/1.mp4\n#EXT-X-ENDLIST"))
        XCTAssertFalse(text.contains("BYTERANGE"))
        XCTAssertEqual(DashHLS.piece(at: 0, in: segments), 0)
        XCTAssertEqual(DashHLS.piece(at: 5.1, in: segments), 1)
        XCTAssertEqual(DashHLS.piece(at: 99, in: segments), 1)
    }
}
#endif
