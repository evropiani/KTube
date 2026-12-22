import Foundation

public enum Format {
    /** More than any video lasts; longer numbers (in a made-up link, say) aren't times. */
    private static let longest = 100_000_000

    /** "1:02:03" → 3723, "4:04" → 244; nil for anything else. */
    public static func parseDuration(_ text: String) -> Int? {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: ":")
        guard (1...3).contains(parts.count) else { return nil }
        var total = 0
        for part in parts {
            guard let n = Int(part), n >= 0, n <= longest else { return nil }
            total = total * 60 + n
        }
        return total
    }

    /** 3723 → "1:02:03", 244 → "4:04". */
    public static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0, seconds < 1e15 else { return "0:00" }
        let total = Int(seconds.rounded(.down))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%d:%02d", m, s)
    }

    /** 1_234_567 → "1.2M", 12_345 → "12K", 999 → "999". */
    public static func compact(_ n: Int64) -> String {
        let value = Double(n)
        func trim(_ x: Double) -> String {
            let s = x >= 100 ? String(format: "%.0f", x) : String(format: "%.1f", x)
            return s.hasSuffix(".0") ? String(s.dropLast(2)) : s
        }
        switch abs(value) {
        case 1_000_000_000...: return trim(value / 1_000_000_000) + "B"
        case 1_000_000...: return trim(value / 1_000_000) + "M"
        case 1_000...: return trim(value / 1_000) + "K"
        default: return String(n)
        }
    }

    /** "1.2M views", from a raw count. */
    public static func views(_ n: Int64) -> String {
        n == 1 ? "1 view" : "\(compact(n)) views"
    }

    /** "3 days ago" for a date, the way YouTube writes it. */
    public static func ago(_ date: Date, now: Date = Date()) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        let units: [(Double, String)] = [
            (365 * 86400, "year"), (30 * 86400, "month"), (7 * 86400, "week"),
            (86400, "day"), (3600, "hour"), (60, "minute"),
        ]
        for (size, name) in units where seconds >= size {
            let n = Int(seconds / size)
            return "\(n) \(name)\(n == 1 ? "" : "s") ago"
        }
        return "just now"
    }

    /**
     * About when "3 days ago", "Streamed 2 weeks ago" or "5h ago" was: the
     * middle of what it can mean (three to four days). nil for anything else.
     */
    public static func parseAgo(_ text: String, now: Date = Date()) -> Date? {
        let lower = text.lowercased()
        guard let range = lower.range(of: #"\d+\s*[a-z]+\s+ago"#, options: .regularExpression) else { return nil }
        let phrase = lower[range]
        guard let n = Double(phrase.prefix { $0.isNumber }) else { return nil }
        let unit = phrase.drop { $0.isNumber || $0.isWhitespace }
        let size: Double
        if unit.hasPrefix("mo") {
            size = 30 * 86400
        } else {
            switch unit.first {
            case "s": size = 1
            case "m": size = 60
            case "h": size = 3600
            case "d": size = 86400
            case "w": size = 7 * 86400
            case "y": size = 365 * 86400
            default: return nil
            }
        }
        return now.addingTimeInterval(-(n + 0.5) * size)
    }

    /** Bytes as "12.3 MB". */
    public static func bytes(_ n: Int64) -> String {
        let value = Double(n)
        switch value {
        case 1_000_000_000...: return String(format: "%.2f GB", value / 1_000_000_000)
        case 1_000_000...: return String(format: "%.1f MB", value / 1_000_000)
        case 1_000...: return String(format: "%.0f KB", value / 1_000)
        default: return "\(n) B"
        }
    }

    /**
     * A rough count from YouTube's text ("1.2M views", "12K", "1,234 views",
     * "No views"), for sorting; nil when there's no number.
     */
    public static func parseCount(_ text: String) -> Int64? {
        let lower = text.lowercased()
        if lower.hasPrefix("no ") { return 0 }
        guard let range = lower.range(of: #"[\d][\d,\.]*\s*[kmb]?"#, options: .regularExpression) else { return nil }
        var token = String(lower[range]).replacingOccurrences(of: " ", with: "")
        var multiplier: Double = 1
        if let last = token.last, "kmb".contains(last) {
            multiplier = last == "k" ? 1_000 : (last == "m" ? 1_000_000 : 1_000_000_000)
            token.removeLast()
        }
        if multiplier == 1 { token = token.replacingOccurrences(of: ",", with: "") }
        guard let value = Double(token.replacingOccurrences(of: ",", with: ".")) else { return nil }
        let count = value * multiplier
        return count < 9e18 ? Int64(count) : nil
    }

    /**
     * Seconds from a timestamp in text: "1:23", "01:02:03", "t=83", "83s",
     * "1h2m3s".
     */
    public static func parseTimestamp(_ text: String) -> Int? {
        if let d = parseDuration(text) { return d }
        let lower = text.lowercased()
        if let n = Int(lower.trimmingCharacters(in: CharacterSet(charactersIn: "s"))) { return (0...longest).contains(n) ? n : nil }
        var total = 0
        var number = ""
        var matched = false
        for ch in lower {
            if ch.isNumber {
                number.append(ch)
            } else if let n = Int(number), n <= longest {
                switch ch {
                case "h": total += n * 3600
                case "m": total += n * 60
                case "s": total += n
                default: return nil
                }
                number = ""
                matched = true
            } else {
                return nil
            }
        }
        if !number.isEmpty { return nil }
        return matched ? total : nil
    }
}
