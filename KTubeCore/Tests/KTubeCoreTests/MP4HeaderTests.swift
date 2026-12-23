import Foundation
import XCTest
@testable import KTubeCore

final class MP4HeaderTests: XCTestCase {
    private func be(_ v: UInt32) -> [UInt8] { withUnsafeBytes(of: v.bigEndian, Array.init) }

    private func bytes(_ parts: [[UInt8]]) -> [UInt8] { parts.flatMap { $0 } }

    private func box(_ type: String, _ parts: [UInt8]...) -> [UInt8] {
        let body: [UInt8] = parts.flatMap { $0 }
        return bytes([be(UInt32(body.count + 8)), Array(type.utf8), body])
    }

    private func zeros(_ count: Int) -> [UInt8] { [UInt8](repeating: 0, count: count) }

    /** The start of a file shaped like YouTube's. */
    private func file(length: UInt32, fragmented: Bool = true, samples: UInt32 = 0) -> [UInt8] {
        let mdhd = box("mdhd", be(0), be(0), be(0), be(44100), be(length), [0x55, 0xC4, 0, 0])
        let entries: [UInt8] = samples > 0 ? bytes([be(1), be(samples), be(1024)]) : be(0)
        let stts = box("stts", be(0), entries)
        let stsz = box("stsz", be(0), be(0), be(samples), zeros(Int(samples) * 4))
        let minf = box("minf", box("smhd", be(0), be(0)), box("stbl", stts, stsz))
        let trak = box("trak", box("tkhd", zeros(84)), box("mdia", mdhd, minf))
        let mvex: [UInt8] = fragmented ? box("mvex", box("trex", zeros(24))) : []
        let moov = box("moov", box("mvhd", zeros(100)), mvex, trak)
        return bytes([box("ftyp", Array("dashiso6mp41".utf8)), moov, box("sidx", zeros(24)), box("moof", be(0))])
    }

    private func mdhdLength(_ bytes: [UInt8]) -> UInt32 {
        let at = Data(bytes).range(of: Data("mdhd".utf8))!.lowerBound + 4 + 16
        return bytes[at..<(at + 4)].reduce(0) { $0 << 8 | UInt32($1) }
    }

    func testZeroesTheLengthOfAFragmentedHeaderWithoutSamples() throws {
        let bytes = file(length: 263 * 44100)
        let fixes = MP4Header.fixes(Data(bytes))
        XCTAssertEqual(fixes.count, 1)
        XCTAssertEqual(fixes.first?.bytes, [0, 0, 0, 0])
        XCTAssertEqual(mdhdLength(bytes), 263 * 44100)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(bytes).write(to: url)
        MP4Header.fix(fileAt: url)
        let mended = [UInt8](try Data(contentsOf: url))
        XCTAssertEqual(mdhdLength(mended), 0)
        XCTAssertEqual(mended.count, bytes.count)
    }

    func testLeavesOtherFilesAlone() {
        XCTAssertEqual(MP4Header.fixes(Data(file(length: 0))), [])
        XCTAssertEqual(MP4Header.fixes(Data(file(length: 263 * 44100, fragmented: false))), [])
        XCTAssertEqual(MP4Header.fixes(Data(file(length: 263 * 44100, samples: 3))), [])
        // The header cut off: nothing is guessed.
        XCTAssertEqual(MP4Header.fixes(Data(file(length: 263 * 44100).prefix(200))), [])
        XCTAssertEqual(MP4Header.fixes(Data(bytes([Array("ID3".utf8), [UInt8](repeating: 7, count: 64)]))), [])
    }

    func testALengthCountedTwiceIsTakenAsOnce() {
        XCTAssertEqual(MP4Header.length(reported: 426.2, known: 213), 213.1, accuracy: 0.001)
        XCTAssertEqual(MP4Header.length(reported: 213.1, known: 213), 213.1)
        XCTAssertEqual(MP4Header.length(reported: 400, known: 213), 213)
        XCTAssertEqual(MP4Header.length(reported: 400, known: 0), 400)
    }
}
