import Foundation

/** Reading and writing YouTube links. */
public enum Links {
    public enum Target: Equatable, Sendable {
        case video(String, start: Int?, playlist: String?)
        case playlist(String)
        case channel(String)
        /** A handle or custom URL that needs resolving: pass it to `InnerTube.resolve`. */
        case unresolved(String)
        case search(String)
        case hashtag(String)
    }

    private static let idPattern = #"^[A-Za-z0-9_-]{11}$"#

    public static func isVideoId(_ s: String) -> Bool {
        s.range(of: idPattern, options: .regularExpression) != nil
    }

    /** What a pasted or shared link points at. */
    public static func parse(_ raw: String) -> Target? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if isVideoId(text) && text.contains(where: { $0.isNumber || $0 == "_" || $0 == "-" }) && !text.contains(" ") {
            return .video(text, start: nil, playlist: nil)
        }
        var urlString = text
        if !urlString.contains("://") { urlString = "https://" + urlString }
        guard let url = URL(string: urlString), let host = url.host?.lowercased() else { return nil }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func query(_ name: String) -> String? { items.first { $0.name == name }?.value }
        let start = query("t").flatMap(Format.parseTimestamp) ?? query("start").flatMap(Format.parseTimestamp)
        let path = url.path
        let parts = path.split(separator: "/").map(String.init)

        if host == "youtu.be" || host.hasSuffix(".youtu.be") {
            guard let id = parts.first, isVideoId(id) else { return nil }
            return .video(id, start: start, playlist: query("list"))
        }
        guard host.hasSuffix("youtube.com") || host.hasSuffix("youtube-nocookie.com") else { return nil }
        if let v = query("v"), isVideoId(v) {
            return .video(v, start: start, playlist: query("list"))
        }
        if let first = parts.first {
            switch first {
            case "shorts", "embed", "live", "v", "e":
                if parts.count > 1, isVideoId(parts[1]) { return .video(parts[1], start: start, playlist: nil) }
            case "playlist":
                if let list = query("list") { return .playlist(list) }
            case "channel":
                if parts.count > 1 { return .channel(parts[1]) }
            case "results":
                if let q = query("search_query") { return .search(q) }
            case "hashtag":
                if parts.count > 1 { return .hashtag(parts[1].removingPercentEncoding ?? parts[1]) }
            case "watch":
                break
            default:
                if first.hasPrefix("@") || first == "c" || first == "user" {
                    return .unresolved("https://www.youtube.com" + path)
                }
            }
        }
        if let list = query("list") { return .playlist(list) }
        return nil
    }

    /**
     * "ktube://watch?v=…" and "ktube://open?url=…" as the YouTube link they
     * stand for; any other link as it is. Any page can open one, so nothing
     * about it is taken for granted.
     */
    public static func youtube(fromAppLink link: String) -> String {
        guard link.lowercased().hasPrefix("ktube:") else { return link }
        if let inner = URLComponents(string: link)?.queryItems?.first(where: { $0.name == "url" })?.value { return inner }
        let rest = link.dropFirst("ktube:".count).drop { $0 == "/" }
        return "https://www.youtube.com/" + rest
    }

    /** A link to share: short, and without the tracking parameters (`si`, `pp`, `feature`). */
    public static func share(videoId: String, at seconds: Int? = nil) -> URL {
        var s = "https://youtu.be/\(videoId)"
        if let seconds, seconds > 0 { s += "?t=\(seconds)" }
        return URL(string: s)!
    }

    public static func share(playlistId: String) -> URL {
        URL(string: "https://www.youtube.com/playlist?list=\(playlistId)")!
    }

    public static func share(channelId: String) -> URL {
        URL(string: "https://www.youtube.com/channel/\(channelId)")!
    }

    /** Takes the tracking parameters out of any link. */
    public static func clean(_ url: URL) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        let tracking: Set<String> = ["si", "pp", "feature", "utm_source", "utm_medium", "utm_campaign", "utm_term", "utm_content", "fbclid", "gclid", "igshid", "ab_channel"]
        components.queryItems = components.queryItems?.filter { !tracking.contains($0.name) }
        if components.queryItems?.isEmpty == true { components.queryItems = nil }
        return components.url ?? url
    }
}
