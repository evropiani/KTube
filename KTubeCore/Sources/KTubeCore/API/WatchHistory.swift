import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/**
 * What youtube.com's player calls to put a video in the account's watch
 * history: the playback ping when a video starts, and the watch-time ping
 * that says how far it got. Both addresses come in the signed-in player
 * answer; a client playback nonce (cpn) ties the two together.
 */
public struct WatchHistoryReport: Sendable, Equatable {
    public let videoId: String
    let playbackURL: URL
    let watchtimeURL: URL?
    let cpn: String

    static let cpnAlphabet = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")

    /** The pings in a player answer, with a new nonce; nil when the answer has none (signed out, unplayable). */
    public static func from(_ json: JSON, videoId: String, cpn: String? = nil) -> WatchHistoryReport? {
        let tracking = json["playbackTracking"]
        guard let playback = tracking[path: "videostatsPlaybackUrl", "baseUrl"].string.flatMap({ URL(string: $0) }) else { return nil }
        let watchtime = tracking[path: "videostatsWatchtimeUrl", "baseUrl"].string.flatMap({ URL(string: $0) })
        let nonce = cpn ?? String((0..<16).map { _ in cpnAlphabet[Int.random(in: 0..<64)] })
        return WatchHistoryReport(videoId: videoId, playbackURL: playback, watchtimeURL: watchtime, cpn: nonce)
    }

    /** The playback ping, as the watch page sends it when the video starts. */
    public func playbackPing(position: Double) -> URL {
        Self.url(playbackURL, [
            "ver": "2",
            "cpn": cpn,
            "cmt": Self.seconds(position),
            "el": "detailpage",
        ])
    }

    /** The watch-time ping: watched from the start up to [position]. */
    public func watchtimePing(position: Double) -> URL? {
        guard let watchtimeURL else { return nil }
        let at = Self.seconds(position)
        return Self.url(watchtimeURL, [
            "ver": "2",
            "cpn": cpn,
            "cmt": at,
            "el": "detailpage",
            "st": "0",
            "et": at,
        ])
    }

    private static func seconds(_ value: Double) -> String {
        String(format: "%.3f", max(0, value))
    }

    /** [base] with [values] set, replacing what it had under those names. */
    private static func url(_ base: URL, _ values: [String: String]) -> URL {
        guard var parts = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return base }
        var items = (parts.queryItems ?? []).filter { values[$0.name] == nil }
        for key in values.keys.sorted() { items.append(URLQueryItem(name: key, value: values[key])) }
        parts.queryItems = items
        return parts.url ?? base
    }
}

extension InnerTube {
    /**
     * Puts [videoId] in the signed-in account's watch history, as youtube.com
     * does when a video starts: its own player answer for the account, then
     * the playback ping with the account's cookies. Only these two requests
     * carry the account; the streams that play are still fetched without it.
     */
    public func startWatchHistory(videoId: String, position: Double = 0) async throws -> WatchHistoryReport {
        guard session.isSignedIn else { throw InnerTubeError.notSignedIn }
        await bootstrap()
        var context: [String: Any] = ["html5Preference": "HTML5_PREF_WANTS"]
        if let sts = signatureTimestamp { context["signatureTimestamp"] = sts }
        let json = try await post("player", [
            "videoId": videoId,
            "contentCheckOk": true,
            "racyCheckOk": true,
            "playbackContext": ["contentPlaybackContext": context],
        ])
        guard let report = WatchHistoryReport.from(json, videoId: videoId) else { throw InnerTubeError.empty }
        try await ping(report.playbackPing(position: position), videoId: videoId)
        return report
    }

    /** Tells the account's history how far the video got (its red bar in YouTube). */
    public func reportWatchTime(_ report: WatchHistoryReport, position: Double) async throws {
        guard session.isSignedIn, let url = report.watchtimePing(position: position) else { return }
        try await ping(url, videoId: report.videoId)
    }

    /** A stats ping from the watch page in Safari, with the account's cookies. */
    private func ping(_ url: URL, videoId: String) async throws {
        var request = URLRequest(url: url)
        request.setValue(ClientProfile.safariUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("https://www.youtube.com/watch?v=\(videoId)", forHTTPHeaderField: "Referer")
        request.setValue("\(session.hl)-\(session.gl),\(session.hl);q=0.9", forHTTPHeaderField: "Accept-Language")
        if let cookie = session.cookieHeader { request.setValue(cookie, forHTTPHeaderField: "Cookie") }
        let (_, response) = try await urlSession.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw InnerTubeError.http(http.statusCode)
        }
    }
}
