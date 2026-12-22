import Foundation

/**
 * A file coming down in pieces, which picks up where it was when a download
 * is interrupted.
 *
 * In front, the pieces come one after the other and go straight to the end of
 * the file. While KTube is in the background iOS fetches several at once, in
 * any order: each is kept beside the file as "<first>-<last>.piece" until the
 * ones before it are there.
 */
public struct PartFile: Sendable {
    public let folder: URL
    public let file: URL
    /** The whole file's size. */
    public let total: Int64

    public init(folder: URL, name: String, total: Int64) throws {
        self.folder = folder
        self.total = total
        file = folder.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: file.path) {
            FileManager.default.createFile(atPath: file.path, contents: nil)
        }
        // Longer than it can be: something else's bytes.
        if offset > total {
            try FileManager.default.removeItem(at: file)
            FileManager.default.createFile(atPath: file.path, contents: nil)
        }
    }

    public static func size(_ url: URL) -> Int64 {
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0
    }

    /** How much of the file is there from its beginning, without gaps. */
    public var offset: Int64 { Self.size(file) }

    public var isComplete: Bool { offset == total }

    /** Everything that's there, the pieces after a gap too. */
    public var received: Int64 {
        let start = offset
        return min(total, start + pieces().reduce(0) { $0 + max(0, $1.range.upperBound - max(start, $1.range.lowerBound) + 1) })
    }

    public static func pieceName(_ range: ClosedRange<Int64>) -> String { "\(range.lowerBound)-\(range.upperBound).piece" }

    /** The bytes a piece's name stands for; nil when it isn't a piece's name. */
    public static func range(ofPiece name: String) -> ClosedRange<Int64>? {
        guard name.hasSuffix(".piece") else { return nil }
        let ends = name.dropLast(6).split(separator: "-", omittingEmptySubsequences: false).map { Int64($0) }
        guard ends.count == 2, let first = ends[0], let last = ends[1], first >= 0, last >= first else { return nil }
        return first...last
    }

    /** The whole pieces waiting beside the file, in order. */
    func pieces() -> [(range: ClosedRange<Int64>, url: URL)] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.compactMap { name -> (range: ClosedRange<Int64>, url: URL)? in
            guard let range = Self.range(ofPiece: name), range.upperBound < total else { return nil }
            let url = folder.appendingPathComponent(name)
            guard Self.size(url) == range.upperBound - range.lowerBound + 1 else { return nil }
            return (range, url)
        }
        .sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    /** Puts [data], which begins at [start], at the end of the file; it's left out if it doesn't fit there. */
    public func append(_ data: Data, at start: Int64) throws {
        guard start == offset else { return }
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: data)
    }

    /** Moves the pieces that now follow on from the file into it. */
    public func absorb() throws {
        for piece in pieces() {
            let end = offset
            if piece.range.lowerBound > end { return }
            if piece.range.upperBound >= end {
                let from = try FileHandle(forReadingFrom: piece.url)
                defer { try? from.close() }
                let to = try FileHandle(forWritingTo: file)
                defer { try? to.close() }
                try from.seek(toOffset: UInt64(end - piece.range.lowerBound))
                try to.seekToEnd()
                while let data = try from.read(upToCount: 1 << 20), !data.isEmpty {
                    try to.write(contentsOf: data)
                }
            }
            try? FileManager.default.removeItem(at: piece.url)
        }
    }

    /** What to fetch, at most [size] bytes each and [limit] of them: everything not there yet, in order. */
    public func missing(size: Int64, limit: Int = .max) -> [ClosedRange<Int64>] {
        var out: [ClosedRange<Int64>] = []
        var at = offset
        func fill(to end: Int64) {
            while at < end, out.count < limit {
                let last = min(end, at + size) - 1
                out.append(at...last)
                at = last + 1
            }
        }
        for piece in pieces() {
            fill(to: piece.range.lowerBound)
            guard out.count < limit else { return out }
            at = max(at, piece.range.upperBound + 1)
        }
        fill(to: total)
        return out
    }
}
