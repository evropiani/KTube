import Foundation

/**
 * YouTube's HLS master playlists, and the changes KTube makes to them.
 *
 * YouTube lists its 240p version first, and AVPlayer starts with the first
 * version listed, then works its way up a step every few seconds. A Short is
 * over before it gets sharp. KTube moves the version it wants to start with
 * to the top; the others stay, in YouTube's order, for AVPlayer to step down
 * to when the network is slow.
 *
 * Dubbed videos list every language with none of them the default, so
 * AVPlayer picks the one matching the phone's language: a German iPhone
 * hears the German dub. KTube makes the language asked for the default
 * (the original, unless set otherwise) and keeps the others from being
 * picked on their own; they can still be chosen in the player.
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

    /** An audio language of a dubbed video, from its `#EXT-X-MEDIA:TYPE=AUDIO` line. */
    public struct AudioTrack: Equatable, Sendable {
        public let name: String
        public let language: String?
        /** original, dubbed, dubbed-auto (YouTube's own AI dub) or descriptive. */
        public let kind: String?
        public var isOriginal: Bool { kind == "original" }
    }

    /** Which audio a dubbed video starts with. */
    public enum AudioPreference: Equatable, Sendable {
        case original
        /** A language (en, de, pt-BR…): its dub, or the original if that's the language. */
        case language(String)
    }

    public static func audioTracks(_ text: String) -> [AudioTrack] {
        var seen = Set<String>()
        return text.split(separator: "\n").compactMap { line -> AudioTrack? in
            guard line.hasPrefix("#EXT-X-MEDIA:"), line.contains("TYPE=AUDIO") else { return nil }
            let track = audioTrack(String(line))
            return seen.insert(track.name).inserted ? track : nil
        }
    }

    static func audioTrack(_ line: String) -> AudioTrack {
        let attributes = String(line.dropFirst("#EXT-X-MEDIA:".count))
        let name = value("NAME", in: attributes) ?? ""
        var kind = value("YT-EXT-XTAGS", in: attributes).flatMap(xtag("acont"))
        if kind == nil {
            // Older playlists only say it in the name: "Deutsch - dubbed".
            for k in ["dubbed-auto", "original", "descriptive", "dubbed"] where name.lowercased().hasSuffix(k) { kind = k; break }
        }
        return AudioTrack(name: name, language: value("LANGUAGE", in: attributes), kind: kind)
    }

    /** A field of YouTube's YT-EXT-XTAGS: a small base64 protobuf of key/value pairs. */
    static func xtag(_ key: String) -> (String) -> String? {
        { encoded in
            var b64 = encoded.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            while b64.count % 4 != 0 { b64 += "=" }
            guard let data = Data(base64Encoded: b64) else { return nil }
            let bytes = [UInt8](data)
            // Pairs are field 1 { 1: key, 2: value }: find the key, take the string after it.
            let keyBytes = Array(key.utf8)
            var i = 0
            while i + keyBytes.count + 2 < bytes.count {
                if bytes[i] == UInt8(keyBytes.count), Array(bytes[(i + 1)..<(i + 1 + keyBytes.count)]) == keyBytes {
                    let tag = i + 1 + keyBytes.count
                    guard bytes[tag] == 0x12 else { return nil }
                    let length = Int(bytes[tag + 1])
                    let start = tag + 2
                    guard start + length <= bytes.count else { return nil }
                    return String(decoding: bytes[start..<(start + length)], as: UTF8.self)
                }
                i += 1
            }
            return nil
        }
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
    public static func preferring(_ text: String, maxShortSide: Int?, dropAbove: Int? = nil, audio: AudioPreference = .original) -> String {
        guard isMaster(text) else { return text }
        var parts = split(text)
        parts.head = settingAudio(parts.head, audio)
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

    /**
     * The audio lines with the language asked for as the default and the
     * others not picked on their own (`AUTOSELECT=NO`). Videos with one
     * language are left as they are.
     */
    static func settingAudio(_ lines: [String], _ preference: AudioPreference) -> [String] {
        let audio = lines.enumerated().filter { $0.element.hasPrefix("#EXT-X-MEDIA:") && $0.element.contains("TYPE=AUDIO") }
        let tracks = audio.map { audioTrack($0.element) }
        guard Set(tracks.map(\.name)).count > 1 else { return lines }
        func matches(_ track: AudioTrack) -> Bool {
            switch preference {
            case .original:
                return track.isOriginal
            case .language(let code):
                let want = code.lowercased().split(separator: "-").first.map(String.init) ?? code.lowercased()
                let have = (track.language ?? "").lowercased().split(separator: "-").first.map(String.init) ?? ""
                return have == want && track.kind != "descriptive"
            }
        }
        var chosen = Set(tracks.filter(matches).map(\.name))
        // The language isn't there: the original. No original marked: as YouTube sent it.
        if chosen.isEmpty { chosen = Set(tracks.filter(\.isOriginal).map(\.name)) }
        guard !chosen.isEmpty else { return lines }
        // Of a language with an original and a dub, the original.
        if chosen.count > 1, let original = tracks.first(where: { chosen.contains($0.name) && $0.isOriginal }) { chosen = [original.name] }
        if chosen.count > 1, let first = tracks.first(where: { chosen.contains($0.name) }) { chosen = [first.name] }
        var out = lines
        for (index, line) in audio {
            let on = chosen.contains(audioTrack(line).name)
            out[index] = replacing(replacing(line, "DEFAULT", on ? "YES" : "NO"), "AUTOSELECT", on ? "YES" : "NO")
        }
        return out
    }

    /** The line with attribute [name] set to [value] (added if it isn't there). */
    static func replacing(_ line: String, _ name: String, _ value: String) -> String {
        let pattern = "(?<=[:,])\(name)=[^,]*"
        if let range = line.range(of: pattern, options: .regularExpression) {
            return line.replacingCharacters(in: range, with: "\(name)=\(value)")
        }
        return line + ",\(name)=\(value)"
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
