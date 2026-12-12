import Foundation

/** A video as it appears in a list: a feed, search results, related videos, a playlist. */
public struct VideoItem: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var channelName: String?
    public var channelId: String?
    public var channelAvatar: URL?
    public var thumbnail: URL?
    /** "12:34", as YouTube writes it; nil for live streams and when unknown. */
    public var durationText: String?
    public var durationSeconds: Int?
    /** "1.2M views" or "1,234 watching". */
    public var viewsText: String?
    /** "3 days ago", "Streamed 2 weeks ago", "Premieres 12/24/26". */
    public var publishedText: String?
    public var isLive: Bool
    public var isUpcoming: Bool
    public var isShort: Bool
    /** How much of it this account has watched (0…1), when YouTube says so. */
    public var watchedFraction: Double?
    /** The playlist it was listed in, so playback can continue through it. */
    public var playlistId: String?
    /** The menu's "Not interested" and "Don't recommend channel" (signed-in feeds). */
    public var notInterestedToken: String? = nil
    public var dontRecommendToken: String? = nil

    public init(
        id: String,
        title: String,
        channelName: String? = nil,
        channelId: String? = nil,
        channelAvatar: URL? = nil,
        thumbnail: URL? = nil,
        durationText: String? = nil,
        durationSeconds: Int? = nil,
        viewsText: String? = nil,
        publishedText: String? = nil,
        isLive: Bool = false,
        isUpcoming: Bool = false,
        isShort: Bool = false,
        watchedFraction: Double? = nil,
        playlistId: String? = nil
    ) {
        self.id = id
        self.title = title
        self.channelName = channelName
        self.channelId = channelId
        self.channelAvatar = channelAvatar
        self.thumbnail = thumbnail
        self.durationText = durationText
        self.durationSeconds = durationSeconds ?? durationText.flatMap(Format.parseDuration)
        self.viewsText = viewsText
        self.publishedText = publishedText
        self.isLive = isLive
        self.isUpcoming = isUpcoming
        self.isShort = isShort
        self.watchedFraction = watchedFraction
        self.playlistId = playlistId
    }

    /** The thumbnail to show: YouTube's own, or the standard one every video has. */
    public var thumbnailURL: URL {
        thumbnail ?? Thumbnails.video(id)
    }

    /** "Channel · 1.2M views · 3 days ago", leaving out what's unknown. */
    public var subtitle: String {
        [channelName, viewsText, publishedText].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

public struct ChannelItem: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var avatar: URL?
    /** "@handle", when known. */
    public var handle: String?
    public var subscribersText: String?
    public var videoCountText: String?

    public init(id: String, title: String, avatar: URL? = nil, handle: String? = nil, subscribersText: String? = nil, videoCountText: String? = nil) {
        self.id = id
        self.title = title
        self.avatar = avatar
        self.handle = handle
        self.subscribersText = subscribersText
        self.videoCountText = videoCountText
    }
}

public struct PlaylistItem: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var thumbnail: URL?
    public var channelName: String?
    public var channelId: String?
    /** "23 videos". */
    public var videoCountText: String?
    /** The video it starts with, for mixes (which can't be browsed, only played). */
    public var firstVideoId: String?

    public init(id: String, title: String, thumbnail: URL? = nil, channelName: String? = nil, channelId: String? = nil, videoCountText: String? = nil, firstVideoId: String? = nil) {
        self.id = id
        self.title = title
        self.thumbnail = thumbnail
        self.channelName = channelName
        self.channelId = channelId
        self.videoCountText = videoCountText
        self.firstVideoId = firstVideoId
    }

    /** A Mix ("RD…") is made up on the fly for a video and has no page of its own. */
    public var isMix: Bool { id.hasPrefix("RD") }
}

/** One entry in a list of results. */
public enum FeedItem: Codable, Hashable, Identifiable, Sendable {
    case video(VideoItem)
    case short(VideoItem)
    case channel(ChannelItem)
    case playlist(PlaylistItem)

    public var id: String {
        switch self {
        case .video(let v): return "v:" + v.id
        case .short(let v): return "s:" + v.id
        case .channel(let c): return "c:" + c.id
        case .playlist(let p): return "p:" + p.id
        }
    }

    public var video: VideoItem? {
        switch self {
        case .video(let v), .short(let v): return v
        default: return nil
        }
    }
}

/** A page of results and the token for the next page. */
public struct FeedPage: Sendable {
    public var items: [FeedItem]
    public var continuation: String?
    /** Section titles found with the items (a channel's shelves, search refinements). */
    public var title: String?

    public init(items: [FeedItem] = [], continuation: String? = nil, title: String? = nil) {
        self.items = items
        self.continuation = continuation
        self.title = title
    }

    public var videos: [VideoItem] { items.compactMap(\.video) }
}

/** A chapter of a video, from its description's timestamps. */
public struct Chapter: Codable, Hashable, Sendable {
    public var title: String
    public var start: Double
    public var thumbnail: URL?

    public init(title: String, start: Double, thumbnail: URL? = nil) {
        self.title = title
        self.start = start
        self.thumbnail = thumbnail
    }
}

public enum LikeStatus: String, Codable, Sendable {
    case like = "LIKE"
    case dislike = "DISLIKE"
    case indifferent = "INDIFFERENT"
}

/** Everything about a video below the player: from the watch page. */
public struct VideoDetails: Sendable {
    public var id: String
    public var title: String
    /** "1,844,444,663 views". */
    public var viewsText: String?
    /** "1.8B views". */
    public var shortViewsText: String?
    /** "Oct 24, 2009". */
    public var dateText: String?
    /** "17 years ago". */
    public var relativeDateText: String?
    public var description: String
    public var channel: ChannelItem?
    /** "18M". */
    public var likesText: String?
    public var likeStatus: LikeStatus?
    public var isSubscribed: Bool?
    public var related: [FeedItem]
    public var relatedContinuation: String?
    public var commentsToken: String?
    public var commentsCountText: String?
    public var chapters: [Chapter]
    /** When opened in a playlist: its title and videos, with the current one marked. */
    public var playlist: PlaylistQueue?
    /** "Most replayed": how often each stretch of the video is watched again. */
    public var heatmap: [HeatPoint] = []
    /** For live streams: the token of the live chat (or its replay). */
    public var liveChatToken: String?
    public var liveChatIsReplay = false
    /** For a live stream without a chat: YouTube's word on it ("Chat is disabled for this live stream."). */
    public var liveChatNotice: String?

    public init(id: String, title: String, viewsText: String? = nil, shortViewsText: String? = nil, dateText: String? = nil, relativeDateText: String? = nil, description: String = "", channel: ChannelItem? = nil, likesText: String? = nil, likeStatus: LikeStatus? = nil, isSubscribed: Bool? = nil, related: [FeedItem] = [], relatedContinuation: String? = nil, commentsToken: String? = nil, commentsCountText: String? = nil, chapters: [Chapter] = [], playlist: PlaylistQueue? = nil) {
        self.id = id
        self.title = title
        self.viewsText = viewsText
        self.shortViewsText = shortViewsText
        self.dateText = dateText
        self.relativeDateText = relativeDateText
        self.description = description
        self.channel = channel
        self.likesText = likesText
        self.likeStatus = likeStatus
        self.isSubscribed = isSubscribed
        self.related = related
        self.relatedContinuation = relatedContinuation
        self.commentsToken = commentsToken
        self.commentsCountText = commentsCountText
        self.chapters = chapters
        self.playlist = playlist
    }
}

public struct PlaylistQueue: Sendable, Hashable {
    public var id: String
    public var title: String
    public var channelName: String?
    public var videos: [VideoItem]
    public var currentIndex: Int?

    public init(id: String, title: String, channelName: String? = nil, videos: [VideoItem], currentIndex: Int? = nil) {
        self.id = id
        self.title = title
        self.channelName = channelName
        self.videos = videos
        self.currentIndex = currentIndex
    }
}

public struct Comment: Identifiable, Hashable, Sendable {
    public var id: String
    public var author: String
    public var authorAvatar: URL?
    public var authorChannelId: String?
    public var text: String
    public var publishedText: String?
    public var likesText: String?
    public var replyCount: Int
    public var repliesToken: String?
    public var isPinned: Bool
    public var isHearted: Bool
    public var isCreator: Bool
    /** The account has liked it (signed in). */
    public var isLiked = false
    /** The count once the account's own like is in. */
    public var likesTextLiked: String?
    /** YouTube's own commands for liking and un-liking it (signed in). */
    public var likeAction: String?
    public var unlikeAction: String?
    /** YouTube's params for replying to it (signed in). */
    public var replyParams: String?

    public init(id: String, author: String, authorAvatar: URL? = nil, authorChannelId: String? = nil, text: String, publishedText: String? = nil, likesText: String? = nil, replyCount: Int = 0, repliesToken: String? = nil, isPinned: Bool = false, isHearted: Bool = false, isCreator: Bool = false) {
        self.id = id
        self.author = author
        self.authorAvatar = authorAvatar
        self.authorChannelId = authorChannelId
        self.text = text
        self.publishedText = publishedText
        self.likesText = likesText
        self.replyCount = replyCount
        self.repliesToken = repliesToken
        self.isPinned = isPinned
        self.isHearted = isHearted
        self.isCreator = isCreator
    }
}

public struct CommentsPage: Sendable {
    public var comments: [Comment]
    public var continuation: String?
    /** "1,234 Comments", on the first page. */
    public var countText: String?
    /** Tokens to re-sort the first page: Top and Newest. */
    public var sortTokens: [(title: String, token: String)]
    /** YouTube's params for a new comment (signed in). */
    public var createParams: String?

    public init(comments: [Comment] = [], continuation: String? = nil, countText: String? = nil, sortTokens: [(title: String, token: String)] = []) {
        self.comments = comments
        self.continuation = continuation
        self.countText = countText
        self.sortTokens = sortTokens
    }
}

/** A tab of a channel's page. */
public struct ChannelTab: Hashable, Sendable, Identifiable {
    public var title: String
    public var browseId: String
    public var params: String?
    public var selected: Bool

    public var id: String { title }

    public init(title: String, browseId: String, params: String?, selected: Bool) {
        self.title = title
        self.browseId = browseId
        self.params = params
        self.selected = selected
    }
}

public struct ChannelPage: Sendable {
    public var channel: ChannelItem
    public var banner: URL?
    public var description: String?
    public var tabs: [ChannelTab]
    public var feed: FeedPage

    public init(channel: ChannelItem, banner: URL? = nil, description: String? = nil, tabs: [ChannelTab] = [], feed: FeedPage = FeedPage()) {
        self.channel = channel
        self.banner = banner
        self.description = description
        self.tabs = tabs
        self.feed = feed
    }
}

public struct PlaylistPage: Sendable {
    public var playlist: PlaylistItem
    public var description: String?
    public var feed: FeedPage

    public init(playlist: PlaylistItem, description: String? = nil, feed: FeedPage = FeedPage()) {
        self.playlist = playlist
        self.description = description
        self.feed = feed
    }
}

/** The signed-in account, from its menu. */
public struct AccountInfo: Codable, Hashable, Sendable {
    public var name: String
    public var handle: String?
    public var avatar: URL?
    public var channelId: String?

    public init(name: String, handle: String? = nil, avatar: URL? = nil, channelId: String? = nil) {
        self.name = name
        self.handle = handle
        self.avatar = avatar
        self.channelId = channelId
    }
}

public enum Thumbnails {
    /** The 16:9 thumbnail every video has (letterboxed 4:3 at 480×360; crop to fill). */
    public static func video(_ id: String, quality: String = "hqdefault") -> URL {
        URL(string: "https://i.ytimg.com/vi/\(id)/\(quality).jpg")!
    }

    /** The largest of a list of `{url, width, height}`, with protocol-relative URLs fixed. */
    public static func best(_ list: JSON, maxWidth: Int = .max) -> URL? {
        let sources = list.array.compactMap { entry -> (String, Int)? in
            guard let url = entry["url"].string else { return nil }
            return (url, entry["width"].int ?? 0)
        }
        guard !sources.isEmpty else { return nil }
        let fitting = sources.filter { $0.1 <= maxWidth }
        let pick = (fitting.isEmpty ? sources : fitting).max { $0.1 < $1.1 }!
        return fixURL(pick.0)
    }

    public static func fixURL(_ raw: String) -> URL? {
        var s = raw
        if s.hasPrefix("//") { s = "https:" + s }
        return URL(string: s)
    }

    /**
     * An avatar URL at [size] pixels: YouTube's avatar URLs end in "=s88-c-k…",
     * and the number can be changed for a sharper picture.
     */
    public static func avatar(_ url: URL?, size: Int = 176) -> URL? {
        guard let url else { return nil }
        let s = url.absoluteString
        guard let range = s.range(of: #"=s\d+"#, options: .regularExpression) else { return url }
        return URL(string: s.replacingCharacters(in: range, with: "=s\(size)"))
    }
}
