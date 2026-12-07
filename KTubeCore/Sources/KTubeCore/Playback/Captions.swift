import Foundation

public struct CaptionCue: Hashable, Sendable {
    public var start: Double
    public var end: Double
    public var text: String

    public init(start: Double, end: Double, text: String) {
        self.start = start
        self.end = end
        self.text = text
    }
}

/** WebVTT, as YouTube serves captions with `fmt=vtt`. */
public enum WebVTT {
    public static func parse(_ text: String) -> [CaptionCue] {
        var cues: [CaptionCue] = []
        let blocks = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n\n")
        for block in blocks {
            let lines = block.components(separatedBy: "\n").filter { !$0.isEmpty }
            guard let timingIndex = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let timing = lines[timingIndex].components(separatedBy: "-->")
            guard timing.count == 2,
                  let start = time(timing[0]),
                  let end = time(timing[1].trimmingCharacters(in: .whitespaces).components(separatedBy: " ").first ?? "") else { continue }
            let body = lines[(timingIndex + 1)...].joined(separator: "\n")
            let clean = stripTags(body).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { continue }
            cues.append(CaptionCue(start: start, end: end, text: clean))
        }
        return dedupeRolling(cues)
    }

    /** "00:01:02.500" or "01:02.500" → seconds. */
    static func time(_ raw: String) -> Double? {
        let s = raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        let parts = s.split(separator: ":")
        guard (2...3).contains(parts.count) else { return nil }
        var total = 0.0
        for part in parts {
            guard let v = Double(part) else { return nil }
            total = total * 60 + v
        }
        return total
    }

    static func stripTags(_ s: String) -> String {
        var out = s.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        let entities = ["&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&nbsp;": " "]
        for (k, v) in entities { out = out.replacingOccurrences(of: k, with: v) }
        return out
    }

    /**
     * Automatic captions roll: each cue repeats the line before it with the
     * new words under it. Keep only the new line so they read like normal
     * captions.
     */
    static func dedupeRolling(_ cues: [CaptionCue]) -> [CaptionCue] {
        var result: [CaptionCue] = []
        for cue in cues {
            // The tiny 10ms cues that only hold the finished line are dropped.
            if cue.end - cue.start < 0.05 { continue }
            var text = cue.text
            if let previous = result.last {
                let lines = text.components(separatedBy: "\n")
                if lines.count > 1, lines.first == previous.text.components(separatedBy: "\n").last {
                    text = lines.dropFirst().joined(separator: "\n")
                }
            }
            result.append(CaptionCue(start: cue.start, end: cue.end, text: text))
        }
        return result
    }

    /** The cue showing at [time], by binary search. */
    public static func cue(in cues: [CaptionCue], at time: Double) -> CaptionCue? {
        var low = 0, high = cues.count - 1
        while low <= high {
            let mid = (low + high) / 2
            if cues[mid].end <= time { low = mid + 1 }
            else if cues[mid].start > time { high = mid - 1 }
            else { return cues[mid] }
        }
        return nil
    }
}
