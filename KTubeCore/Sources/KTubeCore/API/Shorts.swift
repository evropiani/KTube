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
