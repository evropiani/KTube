import Foundation

/**
 * The uploads of a channel from its public feed (youtube.com/feeds/videos.xml),
 * which needs no account and no cookies: how KTube keeps subscriptions on
 * the phone for people who don't sign in.
 */
public enum ChannelFeed {
    public static func url(channelId: String) -> URL {
        URL(string: "https://www.youtube.com/feeds/videos.xml?channel_id=\(channelId)")!
    }

    public struct Entry: Sendable, Hashable {
        public var video: VideoItem
        public var published: Date
    }

    public static func parse(_ xml: String) -> [Entry] {
        let channelName = firstMatch(xml, #"<author>\s*<name>([^<]*)</name>"#).map(unescape)
        var entries: [Entry] = []
        let parts = xml.components(separatedBy: "<entry>").dropFirst()
        let iso = ISO8601DateFormatter()
        for part in parts {
            guard let id = firstMatch(part, #"<yt:videoId>([^<]+)</yt:videoId>"#) else { continue }
            let title = firstMatch(part, #"<title>([^<]*)</title>"#).map(unescape) ?? ""
            let channelId = firstMatch(part, #"<yt:channelId>([^<]+)</yt:channelId>"#).map { $0.hasPrefix("UC") ? $0 : "UC" + $0 }
            let name = firstMatch(part, #"<name>([^<]*)</name>"#).map(unescape) ?? channelName
            let published = firstMatch(part, #"<published>([^<]+)</published>"#).flatMap { iso.date(from: $0) } ?? Date.distantPast
            let views = firstMatch(part, #"<media:statistics views="(\d+)""#).flatMap(Int64.init)
            let link = firstMatch(part, #"<link rel="alternate" href="([^"]+)""#) ?? ""
            let video = VideoItem(
                id: id,
                title: title,
                channelName: name,
                channelId: channelId,
                thumbnail: Thumbnails.video(id, quality: "hqdefault"),
                viewsText: views.map(Format.views),
                publishedText: Format.ago(published),
                isShort: link.contains("/shorts/")
            )
            entries.append(Entry(video: video, published: published))
        }
        return entries
    }

    private static func firstMatch(_ text: String, _ pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1, let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }

    static func unescape(_ s: String) -> String {
        var out = s
        for (k, v) in ["&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&apos;": "'"] {
            out = out.replacingOccurrences(of: k, with: v)
        }
        return out
    }
}

/**
 * A home feed made on the phone, for people who don't sign in: the videos
 * YouTube shows beside the ones you watched lately, mixed with new uploads
 * from the channels you follow. Nothing about you leaves the phone; YouTube
 * only sees requests for those videos' pages.
 */
public enum LocalRecommendations {
    /**
     * Interleaves [sources] (one list per watched video, most recent first)
     * so each recent video contributes, leaving out what was watched,
     * Shorts, and duplicates.
     */
    public static func mix(_ sources: [[VideoItem]], watched: Set<String>, limit: Int = 80) -> [VideoItem] {
        var result: [VideoItem] = []
        var seen = watched
        var index = 0
        var exhausted = false
        while result.count < limit && !exhausted {
            exhausted = true
            for list in sources where index < list.count {
                exhausted = false
                let video = list[index]
                guard !video.isShort, seen.insert(video.id).inserted else { continue }
                result.append(video)
                if result.count >= limit { break }
            }
            index += 1
        }
        return result
    }
}
