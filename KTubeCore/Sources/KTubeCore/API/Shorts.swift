import Foundation

/** A stretch of the Shorts feed: the Shorts in order and where it goes on. */
public struct ShortsPage: Sendable {
    public var videos: [VideoItem]
    public var continuation: String?

    public init(videos: [VideoItem] = [], continuation: String? = nil) {
        self.videos = videos
        self.continuation = continuation
    }
}

extension InnerTube {
    /** youtube.com's own value for "the Shorts player" in reel requests. */
    static let reelParams = "CA8%3D"

    /**
     * The Shorts feed, as youtube.com/shorts starts it: from [seed] when one
     * was tapped, else from what YouTube picks (for the account, signed in).
     */
    public func shorts(seed: String? = nil) async throws -> ShortsPage {
        var body: [String: Any] = ["params": Self.reelParams, "disablePlayerResponse": true]
        if let seed {
            body["playerRequest"] = ["videoId": seed]
        } else {
            body["inputType"] = "REEL_WATCH_INPUT_TYPE_SEEDLESS"
        }
        let json = try await post("reel/reel_item_watch", body)
        var page = ShortsParser.first(json)
        if let seed, !page.videos.contains(where: { $0.id == seed }) {
            page.videos.insert(VideoItem(id: seed, title: "", thumbnail: ShortsParser.frame(seed), isShort: true), at: 0)
        }
        // The first answer has one Short; the sequence has the ones after it.
        if let token = page.continuation {
            let more = try await shortsContinuation(token)
            let seen = Set(page.videos.map(\.id))
            page.videos += more.videos.filter { !seen.contains($0.id) }
            page.continuation = more.continuation
        }
        return page
    }

    public func shortsContinuation(_ token: String) async throws -> ShortsPage {
        let json = try await post("reel/reel_watch_sequence", ["sequenceParams": token])
        return ShortsParser.sequence(json)
    }
}

public enum ShortsParser {
    /** The first frame of a Short, upright (9:16). */
    public static func frame(_ id: String) -> URL {
        URL(string: "https://i.ytimg.com/vi/\(id)/frame0.jpg")!
    }

    /** reel_item_watch: the Short it opened with and the token for the rest. */
    public static func first(_ json: JSON) -> ShortsPage {
        var videos: [VideoItem] = []
        let endpoint = json[path: "replacementEndpoint", "reelWatchEndpoint"]
        if let item = video(endpoint) { videos.append(item) }
        return ShortsPage(videos: videos, continuation: json["sequenceContinuation"].string)
    }

    /** reel_watch_sequence: the next Shorts and the token after them. */
    public static func sequence(_ json: JSON) -> ShortsPage {
        let videos = json["entries"].array.compactMap { video($0[path: "command", "reelWatchEndpoint"]) }
        let token = json[path: "continuationEndpoint", "continuationCommand", "token"].string
        return ShortsPage(videos: videos, continuation: token)
    }

    static func video(_ endpoint: JSON) -> VideoItem? {
        guard let id = endpoint["videoId"].string, !id.isEmpty else { return nil }
        let thumbnail = Thumbnails.best(endpoint[path: "thumbnail", "thumbnails"]) ?? frame(id)
        return VideoItem(id: id, title: "", thumbnail: thumbnail, isShort: true)
    }
}

// ---------------------------------------------------------------- a Short --

/**
 * What youtube.com's Shorts player knows about one Short beyond its video
 * and details: the sound it uses, and what its menu offers.
 */
public struct ReelInfo: Sendable, Equatable {
    /** "Original Sound", or the song. */
    public var soundTitle: String?
    public var soundThumbnail: URL?
    /** Opens the Shorts that use the same sound. */
    public var soundToken: String?
    /** The menu's "Not interested" (signed in). */
    public var notInterestedToken: String?
    /** The menu's "Don't recommend channel" (signed in). */
    public var dontRecommendToken: String?
    /** YouTube's report form for it. */
    public var reportParams: String?

    public init(soundTitle: String? = nil, soundThumbnail: URL? = nil, soundToken: String? = nil, notInterestedToken: String? = nil, dontRecommendToken: String? = nil, reportParams: String? = nil) {
        self.soundTitle = soundTitle
        self.soundThumbnail = soundThumbnail
        self.soundToken = soundToken
        self.notInterestedToken = notInterestedToken
        self.dontRecommendToken = dontRecommendToken
        self.reportParams = reportParams
    }
}

/** The Shorts that use one sound. */
public struct SoundPage: Sendable {
    public var title: String?
    /** Who it's by, and how many Shorts use it. */
    public var subtitle: String?
    public var thumbnail: URL?
    public var videos: [VideoItem]
    public var continuation: String?

    public init(title: String? = nil, subtitle: String? = nil, thumbnail: URL? = nil, videos: [VideoItem] = [], continuation: String? = nil) {
        self.title = title
        self.subtitle = subtitle
        self.thumbnail = thumbnail
        self.videos = videos
        self.continuation = continuation
    }
}

extension InnerTube {
    /** The sound and the menu of one Short, as youtube.com's Shorts player gets them. */
    public func reelItem(_ videoId: String) async throws -> ReelInfo {
        let json = try await post("reel/reel_item_watch", [
            "playerRequest": ["videoId": videoId],
            "params": Self.reelParams,
            "disablePlayerResponse": true,
        ])
        return ReelParser.info(json)
    }

    /** The Shorts that use a sound: the first page from a ReelInfo's token, then its continuations. */
    public func soundShorts(_ token: String) async throws -> SoundPage {
        let json = try await post("browse", ["continuation": token])
        return ReelParser.sound(json)
    }
}

public enum ReelParser {
    public static func info(_ json: JSON) -> ReelInfo {
        var info = ReelInfo()
        let overlay = json[path: "overlay", "reelPlayerOverlayRenderer"]
        let pivot = overlay.find("pivotButtonViewModel")
        if pivot.exists {
            info.soundTitle = pivot[path: "soundAttributionTitle", "content"].string
            info.soundThumbnail = Thumbnails.best(pivot[path: "thumbnail", "sources"])
        }
        for panel in json["engagementPanels"].array {
            let section = panel["engagementPanelSectionListRenderer"]
            guard section["targetId"].string == "engagement-panel-shorts-audio-pivot" else { continue }
            info.soundToken = section["content"].find("continuationCommand")["token"].string
        }
        for item in overlay[path: "menu", "menuRenderer", "items"].array {
            let model = item["listItemViewModel"]
            let service = item["menuServiceItemRenderer"]
            let title = (model[path: "title", "content"].string ?? service["text"].text ?? "").lowercased()
            let command = model.exists ? model[path: "rendererContext", "commandContext", "onTap"] : service["serviceEndpoint"]
            if let token = command.find("feedbackEndpoint")["feedbackToken"].string {
                if title.contains("channel") {
                    info.dontRecommendToken = token
                } else {
                    info.notInterestedToken = token
                }
            }
            let panel = command.find("showEngagementPanelEndpoint")
            if panel[path: "identifier", "tag"].string == "PAabuse_report" {
                info.reportParams = panel[path: "globalConfiguration", "params"].string?.removingPercentEncoding
            }
        }
        return info
    }

    public static func sound(_ json: JSON) -> SoundPage {
        var page = SoundPage()
        let header = json[path: "header", "pageHeaderRenderer", "content", "pageHeaderViewModel"]
        page.title = header[path: "title", "dynamicTextViewModel", "text", "content"].string
            ?? json[path: "header", "pageHeaderRenderer", "pageTitle"].string
        page.thumbnail = Thumbnails.best(header.find("contentPreviewImageViewModel")[path: "image", "sources"])
        let parts = header.find("contentMetadataViewModel")["metadataRows"].array.flatMap { $0["metadataParts"].array }
        let texts = parts.compactMap { $0[path: "text", "content"].string ?? $0.find("avatarStackViewModel")[path: "text", "content"].string }
        if !texts.isEmpty { page.subtitle = texts.joined(separator: " · ") }
        let feed = ItemExtractor.extract(json["onResponseReceivedActions"])
        page.videos = feed.items.compactMap { item in
            switch item {
            case .short(var video), .video(var video):
                video.isShort = true
                return video
            default:
                return nil
            }
        }
        page.continuation = feed.continuation
        return page
    }
}
