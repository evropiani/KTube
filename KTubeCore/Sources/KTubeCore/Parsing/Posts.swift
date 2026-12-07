import Foundation

/** A post on a channel's Posts tab: text, pictures, a poll or a video. */
public struct ChannelPost: Identifiable, Sendable, Equatable {
    public var id: String
    public var author: String
    public var authorAvatar: URL?
    public var text: String
    public var published: String?
    public var likes: String?
    public var images: [URL]
    public var video: VideoItem?
    public var pollChoices: [String]
    public var pollVotes: String?

    public init(id: String, author: String, authorAvatar: URL? = nil, text: String, published: String? = nil, likes: String? = nil, images: [URL] = [], video: VideoItem? = nil, pollChoices: [String] = [], pollVotes: String? = nil) {
        self.id = id
        self.author = author
        self.authorAvatar = authorAvatar
        self.text = text
        self.published = published
        self.likes = likes
        self.images = images
        self.video = video
        self.pollChoices = pollChoices
        self.pollVotes = pollVotes
    }
}

public struct PostsPage: Sendable {
    public var posts: [ChannelPost]
    public var continuation: String?
}

extension InnerTube {
    /** A channel's Posts tab. */
    public func channelPosts(_ channelId: String) async throws -> PostsPage {
        let json = try await post("browse", ["browseId": channelId, "params": PostsParser.tabParams])
        return PostsParser.parse(json)
    }

    public func postsContinuation(_ token: String) async throws -> PostsPage {
        let json = try await post("browse", ["continuation": token])
        return PostsParser.parse(json)
    }
}

public enum PostsParser {
    /** The Posts tab of a channel. */
    public static let tabParams = "EgVwb3N0c_IGBAoCSgA="

    public static func parse(_ json: JSON) -> PostsPage {
        let posts = json.findAll("backstagePostRenderer").compactMap(post)
        // The token of the list's own continuation, not one inside a post.
        let token = json.findAll("continuationItemRenderer").compactMap { ItemExtractor.continuationToken($0) }.last
        return PostsPage(posts: posts, continuation: token)
    }

    static func post(_ p: JSON) -> ChannelPost? {
        guard let id = p["postId"].string else { return nil }
        let attachment = p["backstageAttachment"]
        var images: [URL] = []
        if let image = Thumbnails.best(attachment[path: "backstageImageRenderer", "image", "thumbnails"]) { images.append(image) }
        for entry in attachment[path: "postMultiImageRenderer", "images"].array {
            if let image = Thumbnails.best(entry[path: "backstageImageRenderer", "image", "thumbnails"]) { images.append(image) }
        }
        let video = attachment["videoRenderer"].exists ? ItemExtractor.classicVideo(attachment["videoRenderer"]) : nil
        let poll = attachment["pollRenderer"]
        return ChannelPost(
            id: id,
            author: p["authorText"].text ?? "",
            authorAvatar: Thumbnails.best(p[path: "authorThumbnail", "thumbnails"]),
            text: p["contentText"].text ?? "",
            published: p["publishedTimeText"].text,
            likes: p["voteCount"].text,
            images: images,
            video: video,
            pollChoices: poll["choices"].array.compactMap { $0["text"].text },
            pollVotes: poll["totalVotes"].text
        )
    }
}

// --------------------------------------------------------------- hashtags --

/** A hashtag's page: its name, how much uses it, and its videos. */
public struct HashtagPage: Sendable {
    public var title: String?
    public var subtitle: String?
    public var feed: FeedPage
}

extension InnerTube {
    /** youtube.com/hashtag/[tag] (without the #). */
    public func hashtag(_ tag: String) async throws -> HashtagPage {
        let json = try await post("browse", ["browseId": "FEhashtag", "params": HashtagParser.params(tag)])
        return HashtagParser.parse(json)
    }
}

public enum HashtagParser {
    /** { 93: { 1: tag, 3: 1 } } */
    public static func params(_ tag: String) -> String {
        let clean = tag.hasPrefix("#") ? String(tag.dropFirst()) : tag
        var inner = Proto()
        inner.bytes(1, Array(clean.utf8))
        inner.varint(3, 1)
        var message = Proto()
        message.bytes(93, inner.bytes)
        return Data(message.bytes).base64EncodedString()
    }

    public static func parse(_ json: JSON) -> HashtagPage {
        let header = json[path: "header", "pageHeaderRenderer"]
        let model = header[path: "content", "pageHeaderViewModel"]
        let rows = model.find("contentMetadataViewModel")["metadataRows"].array.flatMap { $0["metadataParts"].array }
        let subtitle = rows.compactMap { $0[path: "text", "content"].string }.joined(separator: " · ")
        return HashtagPage(
            title: model[path: "title", "dynamicTextViewModel", "text", "content"].string ?? header["pageTitle"].string,
            subtitle: subtitle.isEmpty ? nil : subtitle,
            feed: ItemExtractor.extract(json["contents"])
        )
    }
}
