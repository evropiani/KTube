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

    /**
     * One list, newest first, out of a channel's Videos page and its public
     * feed, Shorts left out. The page knows how long each video is but dates
     * it only roughly ("3 days ago"); the feed knows the minute, but not
     * always answers, and holds the 15 newest only, Shorts among them. Streams
     * are only in the feed.
     */
    public static func merge(page: [VideoItem], feed: [Entry], now: Date = Date()) -> [Entry] {
        let exact = Dictionary(feed.map { ($0.video.id, $0.published) }, uniquingKeysWith: { first, _ in first })
        var merged: [Entry] = []
        // From the oldest up, so a rough date never puts a video below the one
        // the page lists after it, and one without a date (a premiere) stays in place.
        var older: Date?
        for video in page.reversed() where !video.isShort {
            var date = exact[video.id]
            if date == nil {
                let guess = video.publishedText.flatMap { Format.parseAgo($0, now: now) }
                date = [guess, older?.addingTimeInterval(1)].compactMap { $0 }.max()
            }
            let published = date ?? .distantPast
            older = published
            merged.append(Entry(video: video, published: published))
        }
        let listed = Set(merged.map(\.video.id))
        merged += feed.filter { !$0.video.isShort && !listed.contains($0.video.id) }
        return merged.sorted { $0.published > $1.published }
    }

    private static func firstMatch(_ text: String, _ pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1, let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }

    static func unescape(_ s: String) -> String {
        var out = s
        // "&amp;" last: "&amp;lt;" stands for "&lt;", not for "<".
        for (k, v) in [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"), ("&amp;", "&")] {
            out = out.replacingOccurrences(of: k, with: v)
        }
        return out
    }
}

extension InnerTube {
    /**
     * A channel's newest videos with their dates, Shorts left out.
     *
     * The public feed is a small request, but YouTube's feed server answers
     * 404 for every channel now and then, for hours: the channel's Videos page
     * steps in for it then. With [detailed], both are asked at once, for the
     * videos' lengths and more of them; either is enough.
     */
    public func uploads(_ channel: ChannelItem, detailed: Bool) async throws -> [ChannelFeed.Entry] {
        guard detailed else {
            if let feed = try? await publicFeed(channel) { return ChannelFeed.merge(page: [], feed: feed) }
            return ChannelFeed.merge(page: try await videosPage(channel), feed: [])
        }
        async let answer = try? publicFeed(channel)
        do {
            let page = try await videosPage(channel)
            return ChannelFeed.merge(page: page, feed: await answer ?? [])
        } catch {
            guard let feed = await answer else { throw error }
            return ChannelFeed.merge(page: [], feed: feed)
        }
    }

    func publicFeed(_ channel: ChannelItem) async throws -> [ChannelFeed.Entry] {
        let xml = String(decoding: try await get(ChannelFeed.url(channelId: channel.id), timeout: 8), as: UTF8.self)
        guard xml.contains("<feed") else { throw InnerTubeError.empty }
        return ChannelFeed.parse(xml)
    }

    func videosPage(_ channel: ChannelItem) async throws -> [VideoItem] {
        let page = try await self.channel(channel.id)
        // A channel with only Shorts or streams has no Videos tab and opens on another one.
        guard page.tabs.contains(where: { $0.selected && $0.title == "Videos" }) else { return [] }
        return page.feed.videos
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
