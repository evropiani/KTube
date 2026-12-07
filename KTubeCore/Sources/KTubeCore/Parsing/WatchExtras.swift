import Foundation

/** What a video points to beyond itself: its end screen and its info cards. */
public struct WatchExtras: Sendable, Equatable {
    public var endscreen: [EndscreenElement]
    public var cards: [InfoCard]

    public init(endscreen: [EndscreenElement] = [], cards: [InfoCard] = []) {
        self.endscreen = endscreen
        self.cards = cards
    }
}

/** Where a link in an end screen or a card goes. */
public enum ExtraTarget: Sendable, Equatable {
    case video(String)
    case playlist(String, firstVideo: String?)
    case channel(String)
    case link(URL)
}

/** A tile of a video's end screen, placed over the last seconds of the picture. */
public struct EndscreenElement: Sendable, Equatable, Identifiable {
    public enum Style: String, Sendable { case video, playlist, channel, link, subscribe }

    public var id: String { "\(style.rawValue):\(left):\(top)" }
    public var style: Style
    public var title: String
    /** Views, video count, or the channel's line. */
    public var subtitle: String?
    public var image: URL?
    /** Where it sits, as fractions of the picture's width and height. */
    public var left: Double
    public var top: Double
    public var width: Double
    /** Width over height. */
    public var aspectRatio: Double
    public var start: Double
    public var end: Double
    public var target: ExtraTarget?

    public init(style: Style, title: String, subtitle: String? = nil, image: URL? = nil, left: Double, top: Double, width: Double, aspectRatio: Double, start: Double, end: Double, target: ExtraTarget?) {
        self.style = style
        self.title = title
        self.subtitle = subtitle
        self.image = image
        self.left = left
        self.top = top
        self.width = width
        self.aspectRatio = aspectRatio
        self.start = start
        self.end = end
        self.target = target
    }
}

/** An info card: a link the creator put at a point in the video. */
public struct InfoCard: Sendable, Equatable, Identifiable {
    public var id: String { "\(start):\(title)" }
    /** The line that shows over the video when the card comes up. */
    public var teaser: String
    public var title: String
    public var subtitle: String?
    public var image: URL?
    public var start: Double
    public var target: ExtraTarget

    public init(teaser: String, title: String, subtitle: String? = nil, image: URL? = nil, start: Double, target: ExtraTarget) {
        self.teaser = teaser
        self.title = title
        self.subtitle = subtitle
        self.image = image
        self.start = start
        self.target = target
    }
}

public enum WatchExtrasParser {
    public static func parse(_ json: JSON) -> WatchExtras {
        WatchExtras(endscreen: endscreen(json), cards: cards(json))
    }

    static func endscreen(_ json: JSON) -> [EndscreenElement] {
        json[path: "endscreen", "endscreenRenderer", "elements"].array.compactMap { raw in
            let e = raw["endscreenElementRenderer"]
            guard let styleName = e["style"].string?.lowercased() else { return nil }
            var style = EndscreenElement.Style(rawValue: styleName == "website" ? "link" : styleName) ?? .link
            let target = self.target(e["endpoint"])
            if style == .channel, e["isSubscribe"].bool == true { style = .subscribe }
            guard target != nil || style == .subscribe else { return nil }
            return EndscreenElement(
                style: style,
                title: e["title"].text ?? "",
                subtitle: e["metadata"].text,
                image: Thumbnails.best(e[path: "image", "thumbnails"]),
                left: e["left"].double ?? 0,
                top: e["top"].double ?? 0,
                width: e["width"].double ?? 0.3,
                aspectRatio: e["aspectRatio"].double ?? 16 / 9,
                start: Double(e["startMs"].string ?? "") .map { $0 / 1000 } ?? 0,
                end: Double(e["endMs"].string ?? "").map { $0 / 1000 } ?? .infinity,
                target: target
            )
        }
    }

    static func cards(_ json: JSON) -> [InfoCard] {
        json[path: "cards", "cardCollectionRenderer", "cards"].array.compactMap { raw in
            let card = raw["cardRenderer"]
            let content = card["content"]
            let teaser = card.find("simpleCardTeaserRenderer")["message"].text ?? ""
            let start = Double(card[path: "cueRanges", 0, "startCardActiveMs"].string ?? "").map { $0 / 1000 } ?? 0
            if case let video = content["videoInfoCardContentRenderer"], video.exists,
               let target = target(video["action"]) {
                return InfoCard(teaser: teaser, title: video["videoTitle"].text ?? "", subtitle: video["channelName"].text ?? video["viewCountText"].text,
                                image: Thumbnails.best(video[path: "videoThumbnail", "thumbnails"]), start: start, target: target)
            }
            if case let playlist = content["playlistInfoCardContentRenderer"], playlist.exists,
               let target = target(playlist["action"]) {
                return InfoCard(teaser: teaser, title: playlist["playlistTitle"].text ?? "", subtitle: playlist["videoCountText"].text,
                                image: Thumbnails.best(playlist[path: "playlistThumbnail", "thumbnails"]), start: start, target: target)
            }
            if case let channel = content["collaboratorInfoCardContentRenderer"], channel.exists,
               let target = target(channel["endpoint"]) {
                return InfoCard(teaser: teaser, title: channel["channelName"].text ?? "", subtitle: channel["subscriberCountText"].text,
                                image: Thumbnails.best(channel[path: "channelAvatar", "thumbnails"]), start: start, target: target)
            }
            if case let link = content["simpleCardContentRenderer"], link.exists,
               let target = target(link["command"].exists ? link["command"] : link["callToActionButton"]) {
                return InfoCard(teaser: teaser, title: link["title"].text ?? "", subtitle: link["displayDomain"].text,
                                image: Thumbnails.best(link[path: "image", "thumbnails"]), start: start, target: target)
            }
            return nil
        }
    }

    /** Where a navigation endpoint goes. */
    static func target(_ endpoint: JSON) -> ExtraTarget? {
        let watch = endpoint.find("watchEndpoint")
        if watch.exists {
            if let playlist = watch["playlistId"].string { return .playlist(playlist, firstVideo: watch["videoId"].string) }
            if let video = watch["videoId"].string { return .video(video) }
        }
        if let browse = endpoint.find("browseEndpoint")["browseId"].string {
            if browse.hasPrefix("VL") { return .playlist(String(browse.dropFirst(2)), firstVideo: nil) }
            return .channel(browse)
        }
        if let raw = endpoint.find("urlEndpoint")["url"].string, let url = URL(string: raw) {
            // YouTube wraps outside links in its redirect page; take them out of it.
            if url.host?.contains("youtube.com") == true, url.path == "/redirect",
               let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "q" })?.value,
               let real = URL(string: q) {
                return .link(real)
            }
            return .link(url)
        }
        return nil
    }
}

/** A stretch of "most replayed": how much of the audience watched it again (0…1). */
public struct HeatPoint: Sendable, Equatable {
    public var start: Double
    public var duration: Double
    public var intensity: Double

    public init(start: Double, duration: Double, intensity: Double) {
        self.start = start
        self.duration = duration
        self.intensity = intensity
    }
}

public enum HeatmapParser {
    /** The "most replayed" markers of a `next` answer. */
    public static func parse(_ json: JSON) -> [HeatPoint] {
        for mutation in json[path: "frameworkUpdates", "entityBatchUpdate", "mutations"].array {
            let list = mutation[path: "payload", "macroMarkersListEntity", "markersList"]
            guard list["markerType"].string == "MARKER_TYPE_HEATMAP" else { continue }
            return list["markers"].array.compactMap { marker in
                guard let start = Double(marker["startMillis"].string ?? ""),
                      let duration = Double(marker["durationMillis"].string ?? "") else { return nil }
                return HeatPoint(start: start / 1000, duration: duration / 1000, intensity: marker["intensityScoreNormalized"].double ?? 0)
            }
        }
        return []
    }
}

extension InnerTube {
    /**
     * A video's end screen and info cards, from youtube.com's own player
     * answer. Asked without the account's cookies, like the streams.
     */
    public func watchExtras(_ videoId: String) async throws -> WatchExtras {
        await bootstrap()
        var context: [String: Any] = ["html5Preference": "HTML5_PREF_WANTS"]
        if let sts = signatureTimestamp { context["signatureTimestamp"] = sts }
        let json = try await post("player", [
            "videoId": videoId,
            "contentCheckOk": true,
            "racyCheckOk": true,
            "playbackContext": ["contentPlaybackContext": context],
        ], signedIn: false)
        return WatchExtrasParser.parse(json)
    }
}
