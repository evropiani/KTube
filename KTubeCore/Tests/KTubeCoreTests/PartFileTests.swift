import Foundation
import XCTest
@testable import KTubeCore

final class PartFileTests: XCTestCase {
    private var folder: URL!

    override func setUp() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
    }

    private let bytes = Data((0..<100).map { UInt8($0) })

    private func write(_ range: ClosedRange<Int64>, cut: Int = 0) throws {
        try bytes[Int(range.lowerBound)...(Int(range.upperBound) - cut)].write(to: folder.appendingPathComponent(PartFile.pieceName(range)))
    }

    func testPiecesInAnyOrderBecomeTheFile() throws {
        let part = try PartFile(folder: folder, name: "video.mp4", total: 100)
        XCTAssertEqual(part.missing(size: 40), [0...39, 40...79, 80...99])
        XCTAssertEqual(part.missing(size: 40, limit: 1), [0...39])
        try part.append(bytes[0..<30], at: 0)
        // Not where the file ends: left out.
        try part.append(bytes[50..<60], at: 50)
        XCTAssertEqual(part.offset, 30)

        try write(60...79)
        try part.absorb()
        XCTAssertEqual(part.offset, 30)
        XCTAssertEqual(part.received, 50)
        XCTAssertEqual(part.missing(size: 20), [30...49, 50...59, 80...99])
        XCTAssertEqual(part.missing(size: 20, limit: 2), [30...49, 50...59])

        // A piece that didn't come whole doesn't count.
        try write(80...99, cut: 3)
        XCTAssertEqual(part.missing(size: 100), [30...59, 80...99])
        try write(80...99)
        // One that overlaps what is there already.
        try write(20...59)
        XCTAssertEqual(part.received, 100)
        try part.absorb()
        XCTAssertTrue(part.isComplete)
        XCTAssertEqual(try Data(contentsOf: part.file), bytes)
        XCTAssertEqual(part.missing(size: 10), [])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["video.mp4"])
    }

    func testGoesOnAfterARestart() throws {
        try PartFile(folder: folder, name: "a.m4a", total: 100).append(bytes[0..<64], at: 0)
        XCTAssertEqual(try PartFile(folder: folder, name: "a.m4a", total: 100).missing(size: 50), [64...99])
        // Another file's size: started again.
        XCTAssertEqual(try PartFile(folder: folder, name: "a.m4a", total: 50).missing(size: 50), [0...49])
    }

    func testPieceNames() {
        XCTAssertEqual(PartFile.range(ofPiece: "8-15.piece"), 8...15)
        XCTAssertNil(PartFile.range(ofPiece: "15-8.piece"))
        XCTAssertNil(PartFile.range(ofPiece: "-1-8.piece"))
        XCTAssertNil(PartFile.range(ofPiece: "video.mp4"))
    }
}
