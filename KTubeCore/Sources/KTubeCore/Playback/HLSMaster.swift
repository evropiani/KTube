import Foundation

/**
 * YouTube's HLS master playlists, and the one change KTube makes to them.
 *
 * YouTube lists its 240p version first, and AVPlayer starts with the first
 * version listed, then works its way up a step every few seconds. A Short is
 * over before it gets sharp. KTube moves the version it wants to start with
 * to the top; the others stay, in YouTube's order, for AVPlayer to step down
 * to when the network is slow.
 */
public enum HLSMaster {
    public struct Variant: Equatable, Sendable {
        /** The `#EXT-X-STREAM-INF:` line. */
        public let info: String
        public let uri: String
        public let bandwidth: Int
        public let width: Int
        public let height: Int
        public let codecs: String

        /** The quality as YouTube names it: the short side, so an upright 1080×1920 Short is 1080p. */
        public var shortSide: Int { min(width, height) }
        public var isH264: Bool { codecs.hasPrefix("avc1") }
    }

    public static func isMaster(_ text: String) -> Bool {
        text.contains("#EXT-X-STREAM-INF")
    }

    public static func variants(_ text: String) -> [Variant] {
        split(text).variants
    }

    /**
     * The playlist with the best H.264 version up to [maxShortSide] first
     * (nil: up to 1080p). H.264 because every iPhone decodes it in hardware.
     * With [dropAbove], versions sharper than that are left out altogether
     * (a quality setting), unless that would leave none.
     * Anything that isn't a master playlist comes back as it was.
     */
    public static func preferring(_ text: String, maxShortSide: Int?, dropAbove: Int? = nil) -> String {
        guard isMaster(text) else { return text }
        let parts = split(text)
        var variants = parts.variants
        if let dropAbove {
            let kept = variants.filter { $0.shortSide <= dropAbove }
            if !kept.isEmpty { variants = kept }
        }
        guard let first = pick(variants, maxShortSide: maxShortSide) else { return text }
        let ordered = [first] + variants.filter { $0 != first }
        var lines = parts.head
        for variant in ordered {
            lines.append(variant.info)
            lines.append(variant.uri)
        }
        lines += parts.tail
        return lines.joined(separator: "\n") + "\n"
    }

    /** The version to start with: the biggest H.264 one that fits, or the smallest if none does. */
    public static func pick(_ variants: [Variant], maxShortSide: Int?) -> Variant? {
        let limit = maxShortSide ?? 1080
        let h264 = variants.filter { $0.isH264 && $0.shortSide > 0 }
        let pool = h264.isEmpty ? variants : h264
        let fitting = pool.filter { $0.shortSide <= limit }
        if let best = fitting.max(by: { ($0.shortSide, $0.bandwidth) < ($1.shortSide, $1.bandwidth) }) { return best }
        return pool.min { ($0.shortSide, $0.bandwidth) < ($1.shortSide, $1.bandwidth) }
    }

    // ------------------------------------------------------------- parsing --

    private struct Parts {
        var head: [String] = []
        var variants: [Variant] = []
        var tail: [String] = []
    }

    /** The lines before the first version, the versions, and the lines after them. */
    private static func split(_ text: String) -> Parts {
        var parts = Parts()
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var index = 0
        while index < lines.count {
            let line = lines[index]
            if line.hasPrefix("#EXT-X-STREAM-INF:") {
                // The version's URI is the next line that isn't a tag or empty.
                var next = index + 1
                while next < lines.count, lines[next].isEmpty || lines[next].hasPrefix("#") { next += 1 }
                if next < lines.count {
                    parts.variants.append(variant(info: line, uri: lines[next]))
                    index = next + 1
                    continue
                }
            }
            if !line.isEmpty {
                if parts.variants.isEmpty { parts.head.append(line) } else { parts.tail.append(line) }
            }
            index += 1
        }
        return parts
    }

    private static func variant(info: String, uri: String) -> Variant {
        let attributes = String(info.dropFirst("#EXT-X-STREAM-INF:".count))
        let bandwidth = Int(value("BANDWIDTH", in: attributes) ?? "") ?? 0
        let resolution = (value("RESOLUTION", in: attributes) ?? "").split(separator: "x").compactMap { Int($0) }
        return Variant(
            info: info,
            uri: uri,
            bandwidth: bandwidth,
            width: resolution.count == 2 ? resolution[0] : 0,
            height: resolution.count == 2 ? resolution[1] : 0,
            codecs: value("CODECS", in: attributes) ?? ""
        )
    }

    /** An attribute's value from an attribute list (`NAME=value,NAME="quoted, value"`). */
    static func value(_ name: String, in attributes: String) -> String? {
        var rest = Substring(attributes)
        while !rest.isEmpty {
            guard let equals = rest.firstIndex(of: "=") else { return nil }
            let key = rest[rest.startIndex..<equals].trimmingCharacters(in: .whitespaces)
            rest = rest[rest.index(after: equals)...]
            let found: Substring
            if rest.first == "\"" {
                rest = rest.dropFirst()
                let close = rest.firstIndex(of: "\"") ?? rest.endIndex
                found = rest[rest.startIndex..<close]
                rest = close < rest.endIndex ? rest[rest.index(after: close)...] : ""
                if rest.first == "," { rest = rest.dropFirst() }
            } else {
                let comma = rest.firstIndex(of: ",") ?? rest.endIndex
                found = rest[rest.startIndex..<comma]
                rest = comma < rest.endIndex ? rest[rest.index(after: comma)...] : ""
            }
            if key == name { return String(found) }
        }
        return nil
    }
}
