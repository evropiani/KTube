import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum InnerTubeError: Error, LocalizedError, Equatable {
    /** What's shown when YouTube refuses a video's streams. */
    public static let withheld = "YouTube wouldn't stream this video to KTube on this network. It does that to some networks: try again on Wi-Fi or mobile data, or in a little while."
    /** What's shown when YouTube asks whether the network is a bot. */
    public static let botCheck = "YouTube wants to make sure this network isn't a bot. Try again in a moment, or switch between Wi-Fi and mobile data."

    case http(Int)
    case unplayable(String)
    case notSignedIn
    case empty

    public var errorDescription: String? {
        switch self {
        case .http(let code): return code == 429 ? "YouTube is asking KTube to slow down. Try again in a minute." : "YouTube answered with an error (\(code))."
        case .unplayable(let reason): return reason
        case .notSignedIn: return "Sign in to YouTube in Settings to see this."
        case .empty: return "Nothing came back from YouTube."
        }
    }
}

/**
 * YouTube's own API (InnerTube), the one youtube.com and the apps use.
 * Everything KTube shows comes through here; nothing goes through a web view.
 */
public actor InnerTube {
    public private(set) var session: WebSession
    let urlSession: URLSession
    /** For a request sent again when the first hangs (see Hedged): connections of its own. */
    let spareSession: URLSession
    private var sessionObserver: (@Sendable (WebSession) -> Void)?
    private var bootstrapped = false
    /** Goes up with every new session, so an answer to the one before doesn't touch it. */
    private var generation = 0
    /** The visitor id playback uses: never the signed-in browser's, so watching isn't tied to it. */
    private var playbackVisitor: String?
    /** Restricted Mode: YouTube leaves out what may be mature, in every answer. */
    private var restrictedMode = false
    /** youtube.com's player version stamp, which its own player requests carry. */
    var signatureTimestamp: Int?
    /** The client whose streams YouTube last handed over, and when: its next answers needn't be checked. */
    private var trustedStreams: (client: String, at: Date)?

    public init(session: WebSession = WebSession(), urlSession: URLSession? = nil) {
        self.session = session
        func make() -> URLSession {
            let config = URLSessionConfiguration.ephemeral
            // Cookies are handled by hand: only the account's own are sent,
            // and none are kept from responses unless the account already had them.
            config.httpShouldSetCookies = false
            config.httpCookieAcceptPolicy = .never
            config.timeoutIntervalForRequest = 20
            config.requestCachePolicy = .reloadIgnoringLocalCacheData
            return URLSession(configuration: config)
        }
        self.urlSession = urlSession ?? make()
        self.spareSession = urlSession ?? make()
    }

    public func setRestrictedMode(_ on: Bool) {
        restrictedMode = on
    }

    /** Acts as another of the account's channels from now on (nil: its own). */
    public func switchAccount(pageId: String?) {
        session.chosenPageId = pageId ?? ""
        session.delegatedSessionId = pageId
        sessionObserver?(session)
    }

    public func observeSession(_ observer: @escaping @Sendable (WebSession) -> Void) {
        sessionObserver = observer
    }

    /** Newer cookies for the same account; everything else about the session stays. */
    public func updateCookies(_ cookies: [String: String]) {
        session.cookies = cookies
        sessionObserver?(session)
    }

    public func setSession(_ newSession: WebSession) {
        session = newSession
        generation += 1
        bootstrapped = false
        playbackVisitor = nil
        trustedStreams = nil
    }

    /**
     * A visitor id of its own for the players' requests. Signed out it's the
     * one the page gave; signed in, a fresh one that never saw the account's
     * cookies, like a private window, so the account and what's played stay apart.
     */
    private func anonymousVisitor() async -> String? {
        if !session.isSignedIn {
            await bootstrap()
            if let visitor = session.visitorData { return visitor }
        }
        if let playbackVisitor { return playbackVisitor }
        playbackVisitor = await fetchVisitorId(client: .ios)
        return playbackVisitor
    }

    /**
     * A new visitor id from InnerTube itself, asked without cookies. In the
     * EU youtube.com first shows Google's cookie consent page, which has no
     * visitor id in it, so the page alone isn't enough.
     */
    private func fetchVisitorId(client: ClientProfile) async -> String? {
        let context: [String: Any] = ["client": ["clientName": client.name, "clientVersion": client.version, "hl": session.hl, "gl": session.gl].merging(client.extra) { a, _ in a }]
        var request = URLRequest(url: URL(string: "https://\(client.host)/youtubei/v1/visitor_id?prettyPrint=false")!)
        request.httpMethod = "POST"
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["context": context])
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(client.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(String(client.id), forHTTPHeaderField: "X-YouTube-Client-Name")
        request.setValue(client.version, forHTTPHeaderField: "X-YouTube-Client-Version")
        if client.host == "www.youtube.com" { request.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin") }
        guard let (data, _) = try? await urlSession.data(for: request), let json = try? JSON(data: data) else { return nil }
        return json[path: "responseContext", "visitorData"].string
    }

    public func updateRegion(hl: String? = nil, gl: String? = nil) {
        if let hl { session.hl = hl }
        if let gl { session.gl = gl }
    }

    public var isSignedIn: Bool { session.isSignedIn }

    // ------------------------------------------------------------ session --

    /**
     * Opens youtube.com once, as Safari would, to learn the page's current
     * client version and a visitor id (and, signed in, the session ids), so
     * the requests that follow look exactly like the page's own.
     */
    public func bootstrap(force: Bool = false) async {
        guard force || !bootstrapped else { return }
        let mine = generation
        var request = URLRequest(url: URL(string: "https://www.youtube.com/?hl=\(session.hl)&gl=\(session.gl)")!)
        request.setValue(ClientProfile.safariUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        request.setValue("\(session.hl)-\(session.gl),\(session.hl);q=0.9", forHTTPHeaderField: "Accept-Language")
        if let cookie = session.cookieHeader { request.setValue(cookie, forHTTPHeaderField: "Cookie") }
        guard let (data, response) = try? await urlSession.data(for: request),
              let html = String(data: data, encoding: .utf8) else { return }
        guard mine == generation else {
            // Signed in or out meanwhile: this page was for the session before.
            await bootstrap()
            return
        }
        absorbCookies(response)
        let config = YtConfig(html: html)
        if let v = config.clientVersion { session.clientVersion = v }
        if let sts = config.signatureTimestamp { signatureTimestamp = sts }
        if let v = config.visitorData {
            session.visitorData = v
        } else if session.visitorData == nil {
            // Google's consent page instead of youtube.com (the EU, without cookies).
            let visitor = await fetchVisitorId(client: .web(version: session.clientVersion))
            guard mine == generation else {
                await bootstrap()
                return
            }
            session.visitorData = visitor
        }
        if session.isSignedIn {
            session.userSessionId = config.userSessionId ?? session.userSessionId
            if let chosen = session.chosenPageId {
                session.delegatedSessionId = chosen.isEmpty ? nil : chosen
            } else {
                session.delegatedSessionId = config.delegatedSessionId
            }
            if let i = config.sessionIndex { session.sessionIndex = i }
        }
        bootstrapped = true
        sessionObserver?(session)
    }

    // ------------------------------------------------------------ requests --

    private func context(for client: ClientProfile, visitor: String?, signedIn: Bool) -> [String: Any] {
        var c: [String: Any] = [
            "clientName": client.name,
            "clientVersion": client.version,
            "hl": session.hl,
            "gl": session.gl,
        ]
        for (k, v) in client.extra { c[k] = v }
        for (k, v) in client.intExtra { c[k] = v }
        if client.name == "WEB" {
            c["userAgent"] = client.userAgent + ",gzip(gfe)"
            c["originalUrl"] = "https://www.youtube.com/"
        }
        // Every client of YouTube's has a visitor id; a request without one looks like a bot.
        if let visitor { c["visitorData"] = visitor }
        var user: [String: Any] = ["lockedSafetyMode": restrictedMode]
        if client.name == "WEB", signedIn, let delegated = session.delegatedSessionId, session.isSignedIn {
            user["onBehalfOfUser"] = delegated
        }
        return [
            "client": c,
            "user": user,
            "request": ["useSsl": true, "internalExperimentFlags": [Any](), "consistencyTokenJars": [Any]()],
        ]
    }

    /** A POST to /youtubei/v1/[endpoint], as [client]; signed in only when asked and possible. */
    public func post(_ endpoint: String, _ body: [String: Any], client: ClientProfile? = nil, signedIn: Bool = true) async throws -> JSON {
        let client = client ?? .web(version: session.clientVersion)
        let isWeb = client.name == "WEB"
        let visitor: String?
        if isWeb {
            await bootstrap()
            visitor = session.visitorData
        } else {
            visitor = await anonymousVisitor()
        }
        let mine = generation
        var payload = body
        payload["context"] = context(for: client, visitor: visitor, signedIn: signedIn)
        var request = URLRequest(url: URL(string: "https://\(client.host)/youtubei/v1/\(endpoint)?prettyPrint=false")!)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(client.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(String(client.id), forHTTPHeaderField: "X-YouTube-Client-Name")
        request.setValue(client.version, forHTTPHeaderField: "X-YouTube-Client-Version")
        request.setValue("\(session.hl)-\(session.gl),\(session.hl);q=0.9", forHTTPHeaderField: "Accept-Language")
        if let visitor { request.setValue(visitor, forHTTPHeaderField: "X-Goog-Visitor-Id") }
        if !isWeb, client.host == "www.youtube.com" {
            request.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        }
        if isWeb {
            request.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
            request.setValue("https://www.youtube.com/", forHTTPHeaderField: "Referer")
            if signedIn, session.isSignedIn {
                if let cookie = session.cookieHeader { request.setValue(cookie, forHTTPHeaderField: "Cookie") }
                if let auth = session.authorization() { request.setValue(auth, forHTTPHeaderField: "Authorization") }
                request.setValue("https://www.youtube.com", forHTTPHeaderField: "X-Origin")
                request.setValue(session.sessionIndex, forHTTPHeaderField: "X-Goog-AuthUser")
                request.setValue("true", forHTTPHeaderField: "X-Youtube-Bootstrap-Logged-In")
                if let delegated = session.delegatedSessionId {
                    request.setValue(delegated, forHTTPHeaderField: "X-Goog-PageId")
                }
            }
        }
        let (data, response): (Data, URLResponse)
        if endpoint == "player" {
            // Asking which streams a video has sometimes hangs for about 8 s: asked
            // again over other connections after 2.5 s, whichever answers first.
            let answer = try await Hedged.data(for: request, first: urlSession, second: spareSession, after: 2.5)
            (data, response) = (answer.data, answer.response)
        } else {
            (data, response) = try await urlSession.data(for: request)
        }
        // An answer to a session signed out (or in) meanwhile has nothing to add to this one.
        if isWeb, signedIn, mine == generation { absorbCookies(response) }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw InnerTubeError.http(http.statusCode)
        }
        return try JSON(data: data)
    }

    private func absorbCookies(_ response: URLResponse) {
        guard session.isSignedIn, let http = response as? HTTPURLResponse else { return }
        var headers: [String] = []
        for (key, value) in http.allHeaderFields {
            guard let k = key as? String, k.lowercased() == "set-cookie", let v = value as? String else { continue }
            // Foundation joins repeated Set-Cookie headers with ", ": split them
            // again where a new name= begins.
            let split = v.replacingOccurrences(of: #", (?=[A-Za-z0-9_\-]+=)"#, with: "\n", options: .regularExpression)
            headers.append(split)
        }
        if session.absorb(setCookieHeaders: headers) { sessionObserver?(session) }
    }

    // ------------------------------------------------------------ player --

    /**
     * The streams of a video: HLS from the Vision Pro app's player, or from
     * YouTube's iPhone apps when it isn't given them, or files as a last resort.
     * When YouTube checks whether the network is a bot,
     * it's asked again a few times over about 20 seconds (with a fresh
     * visitor id each time) before giving up: in December's logs the
     * check passed within a minute.
     */
    public func player(_ videoId: String) async throws -> StreamInfo {
        var waits: [UInt64] = [2, 5, 10]
        while true {
            do {
                return try await playerOnce(videoId)
            } catch InnerTubeError.unplayable(InnerTubeError.botCheck) where !waits.isEmpty {
                let wait = waits.removeFirst()
                PlaybackEvents.shared.note("\(videoId): YouTube is checking whether this network is a bot; asking again in \(wait) s")
                try await Task.sleep(nanoseconds: wait * 1_000_000_000)
            }
        }
    }

    private func playerOnce(_ videoId: String) async throws -> StreamInfo {
        // The first client's answer says best why a video won't play; the fallbacks often only say "unavailable".
        var firstError: Error?
        var lastError: Error = InnerTubeError.empty
        // An answer with streams none of which plays here: the next client is asked,
        // and this is what's said if none does better.
        var unplayable: StreamInfo?
        for client in [ClientProfile.visionOS, .iosProducer, .ios, .androidVR] {
            do {
                var body: [String: Any] = [
                    "videoId": videoId,
                    "contentCheckOk": true,
                    "racyCheckOk": true,
                    "playbackContext": ["contentPlaybackContext": ["html5Preference": "HTML5_PREF_WANTS"]],
                ]
                let json = try await post("player", body, client: client, signedIn: false)
                let info = PlayerParser.parse(json, client: client)
                if info.isPlayable, info.hasStreams, !info.playableHere {
                    if unplayable == nil { unplayable = info }
                    PlaybackEvents.shared.note("\(videoId): YouTube answered as \(client.name) with nothing that plays here (\(info.formats.count) formats, no HLS); asking the next")
                    continue
                }
                if info.isPlayable, info.hasStreams {
                    if info.isLive { return info }
                    // YouTube may refuse the streams it just listed (403), to some
                    // networks and some clients: then the next client is asked.
                    // Once a client's streams came through, its next answers are
                    // trusted for a few minutes, which saves a round trip per video.
                    if let trusted = trustedStreams, trusted.client == client.name, Date().timeIntervalSince(trusted.at) < 300 {
                        return info
                    }
                    if await streamsAnswer(info) {
                        trustedStreams = (client.name, Date())
                        return info
                    }
                    if trustedStreams?.client == client.name { trustedStreams = nil }
                    lastError = InnerTubeError.unplayable(InnerTubeError.withheld)
                    if firstError == nil { firstError = lastError }
                    continue
                }
                lastError = InnerTubeError.unplayable(info.reason ?? "This video can't be played.")
                if firstError == nil { firstError = lastError }
                // Some answers are final whichever client asks.
                if info.status == "LOGIN_REQUIRED" && (info.reason ?? "").lowercased().contains("private") { break }
                if info.status == "ERROR" { break }
            } catch {
                lastError = error
            }
        }
        let error = firstError ?? lastError
        let botCheck = error.localizedDescription.lowercased().contains("not a bot")
        // Nothing playable anywhere, but no bot check either: that answer, so the player says why.
        if let unplayable, !botCheck { return unplayable }
        if botCheck {
            // A bot check is tied to the visitor id and the network: the next try gets a fresh id.
            // Signing in wouldn't help, since playback never uses the account, so don't suggest it.
            playbackVisitor = nil
            if !session.isSignedIn { bootstrapped = false }
            throw InnerTubeError.unplayable(InnerTubeError.botCheck)
        }
        throw error
    }

    /** The streams of a trusted client failed to play after all: check the next answers again. */
    public func distrustStreams() {
        trustedStreams = nil
    }

    /**
     * Whether YouTube hands over the first byte of a stream's files. It
     * answers 403 when it won't stream to this client on this network (it
     * wants a proof-of-origin token, or doesn't trust the network). HLS and
     * the files are refused together, so a file stands in for both. A network
     * error counts as yes: that's not a refusal.
     */
    private func streamsAnswer(_ info: StreamInfo) async -> Bool {
        let sample = info.formats.filter { $0.hasAudio && !$0.hasVideo }.min { $0.bitrate < $1.bitrate } ?? info.formats.first
        guard let sample else { return info.hlsURL != nil }
        var request = URLRequest(url: sample.url)
        request.setValue(info.client.streamUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        request.timeoutInterval = 10
        guard let (_, response) = try? await urlSession.data(for: request), let http = response as? HTTPURLResponse else { return true }
        return http.statusCode != 403
    }

    // ------------------------------------------------------------ watch --

    public func next(videoId: String, playlistId: String? = nil, index: Int? = nil) async throws -> VideoDetails {
        var body: [String: Any] = ["videoId": videoId, "racyCheckOk": true, "contentCheckOk": true]
        if let playlistId { body["playlistId"] = playlistId }
        if let index { body["playlistIndex"] = index }
        let json = try await post("next", body)
        return ScreenshotContent.filter(WatchParser.parse(json, videoId: videoId))
    }

    public func nextContinuation(_ token: String) async throws -> FeedPage {
        let json = try await post("next", ["continuation": token])
        return ScreenshotContent.filter(ItemExtractor.extract(json["onResponseReceivedEndpoints"]))
    }

    public func comments(_ token: String) async throws -> CommentsPage {
        let json = try await post("next", ["continuation": token])
        return CommentsParser.parse(json)
    }

    // ------------------------------------------------------------ browse --

    public func browse(_ browseId: String, params: String? = nil) async throws -> JSON {
        var body: [String: Any] = ["browseId": browseId]
        if let params { body["params"] = params }
        return try await post("browse", body)
    }

    public func browseContinuation(_ token: String) async throws -> FeedPage {
        let json = try await post("browse", ["continuation": token])
        return ScreenshotContent.filter(ItemExtractor.extract(json["onResponseReceivedActions"].exists ? json["onResponseReceivedActions"] : json))
    }

    /** The home feed: YouTube's recommendations when signed in. */
    public func home() async throws -> (page: FeedPage, chips: [(title: String, token: String?)]) {
        if let query = ScreenshotContent.homeQuery { return (try await search(query), []) }
        let json = try await browse("FEwhat_to_watch")
        return (ItemExtractor.extract(json["contents"]), ItemExtractor.chips(json))
    }

    public func subscriptionsFeed() async throws -> FeedPage {
        guard session.isSignedIn else { throw InnerTubeError.notSignedIn }
        return ItemExtractor.extract(try await browse("FEsubscriptions")["contents"])
    }

    /** The channels the account subscribes to. */
    public func subscribedChannels() async throws -> [ChannelItem] {
        guard session.isSignedIn else { throw InnerTubeError.notSignedIn }
        var page = ItemExtractor.extract(try await browse("FEchannels")["contents"])
        var channels = page.items.compactMap { item -> ChannelItem? in
            if case .channel(let c) = item { return c }
            return nil
        }
        var guardCount = 0
        while let token = page.continuation, guardCount < 20 {
            guardCount += 1
            page = try await browseContinuation(token)
            channels += page.items.compactMap { item -> ChannelItem? in
                if case .channel(let c) = item { return c }
                return nil
            }
        }
        return channels
    }

    public func history() async throws -> FeedPage {
        guard session.isSignedIn else { throw InnerTubeError.notSignedIn }
        return ItemExtractor.extract(try await browse("FEhistory")["contents"])
    }

    /** The account's playlists, saved ones included. */
    public func libraryPlaylists() async throws -> [PlaylistItem] {
        guard session.isSignedIn else { throw InnerTubeError.notSignedIn }
        let page = ItemExtractor.extract(try await browse("FEplaylist_aggregation")["contents"])
        return page.items.compactMap { item in
            if case .playlist(let p) = item { return p }
            return nil
        }
    }

    public func channel(_ id: String, params: String? = ChannelParser.videosParams) async throws -> ChannelPage {
        let json = try await browse(id, params: params)
        return ChannelParser.parse(json, id: id)
    }

    public func playlist(_ id: String) async throws -> PlaylistPage {
        let browseId = id.hasPrefix("VL") ? id : "VL" + id
        let json = try await browse(browseId)
        return PlaylistParser.parse(json, id: id.hasPrefix("VL") ? String(id.dropFirst(2)) : id)
    }

    // ------------------------------------------------------------ search --

    public func search(_ query: String, filter: SearchFilter = SearchFilter()) async throws -> FeedPage {
        var body: [String: Any] = ["query": query]
        if let params = filter.params { body["params"] = params }
        let json = try await post("search", body)
        return ScreenshotContent.filter(ItemExtractor.extract(json["contents"]))
    }

    public func searchContinuation(_ token: String) async throws -> FeedPage {
        let json = try await post("search", ["continuation": token])
        return ScreenshotContent.filter(ItemExtractor.extract(json["onResponseReceivedCommands"]))
    }

    /** What YouTube suggests as you type. */
    public func suggestions(_ query: String) async throws -> [String] {
        var components = URLComponents(string: "https://suggestqueries-clients6.youtube.com/complete/search")!
        components.queryItems = [
            URLQueryItem(name: "client", value: "youtube"),
            URLQueryItem(name: "ds", value: "yt"),
            URLQueryItem(name: "hl", value: session.hl),
            URLQueryItem(name: "gl", value: session.gl.lowercased()),
            URLQueryItem(name: "q", value: query),
        ]
        var request = URLRequest(url: components.url!)
        request.setValue(ClientProfile.safariUserAgent, forHTTPHeaderField: "User-Agent")
        let (data, _) = try await urlSession.data(for: request)
        return Suggestions.parse(String(decoding: data, as: UTF8.self))
    }

    /** Turns a youtube.com link (a handle, /c/, /user/, a video) into what it points at. */
    public func resolve(_ url: String) async throws -> ResolvedURL? {
        let json = try await post("navigation/resolve_url", ["url": url], signedIn: false)
        let endpoint = json["endpoint"]
        if let id = endpoint[path: "browseEndpoint", "browseId"].string {
            if id.hasPrefix("UC") { return .channel(id) }
            if id.hasPrefix("VL") { return .playlist(String(id.dropFirst(2))) }
        }
        if let id = endpoint[path: "watchEndpoint", "videoId"].string {
            return .video(id, start: endpoint[path: "watchEndpoint", "startTimeSeconds"].int)
        }
        return nil
    }

    // ------------------------------------------------------------ account --

    public func accountInfo() async throws -> AccountInfo? {
        guard session.isSignedIn else { return nil }
        let json = try await post("account/account_menu", [:])
        return AccountParser.parse(json)
    }

    public func like(_ videoId: String) async throws {
        _ = try await signedInPost("like/like", ["target": ["videoId": videoId]])
    }

    public func dislike(_ videoId: String) async throws {
        _ = try await signedInPost("like/dislike", ["target": ["videoId": videoId]])
    }

    public func removeLike(_ videoId: String) async throws {
        _ = try await signedInPost("like/removelike", ["target": ["videoId": videoId]])
    }

    public func subscribe(_ channelId: String) async throws {
        _ = try await signedInPost("subscription/subscribe", ["channelIds": [channelId], "params": "EgIIAhgA"])
    }

    public func unsubscribe(_ channelId: String) async throws {
        _ = try await signedInPost("subscription/unsubscribe", ["channelIds": [channelId], "params": "CgIIAhgA"])
    }

    public func addToWatchLater(_ videoId: String) async throws {
        _ = try await signedInPost("browse/edit_playlist", ["playlistId": "WL", "actions": [["addedVideoId": videoId, "action": "ACTION_ADD_VIDEO"]]])
    }

    public func removeFromWatchLater(_ videoId: String) async throws {
        _ = try await signedInPost("browse/edit_playlist", ["playlistId": "WL", "actions": [["removedVideoId": videoId, "action": "ACTION_REMOVE_VIDEO_BY_VIDEO_ID"]]])
    }

    func signedInPost(_ endpoint: String, _ body: [String: Any]) async throws -> JSON {
        guard session.isSignedIn else { throw InnerTubeError.notSignedIn }
        return try await post(endpoint, body)
    }

    // ------------------------------------------------------------ files --

    /** A plain GET (captions, RSS feeds), as Safari. */
    public func get(_ url: URL, timeout: TimeInterval = 20) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.setValue(ClientProfile.safariUserAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await urlSession.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw InnerTubeError.http(http.statusCode)
        }
        return data
    }
}

public enum ResolvedURL: Equatable, Sendable {
    case video(String, start: Int?)
    case channel(String)
    case playlist(String)
}

/** The bits of youtube.com's `ytcfg` KTube needs. */
public struct YtConfig {
    public var clientVersion: String?
    public var visitorData: String?
    public var userSessionId: String?
    public var delegatedSessionId: String?
    public var sessionIndex: String?
    public var loggedIn: Bool?
    /** The page's player version stamp ("STS"). */
    public var signatureTimestamp: Int?

    public init(html: String) {
        func value(_ key: String) -> String? {
            guard let range = html.range(of: "\"\(key)\":\"", options: .literal) else { return nil }
            let rest = html[range.upperBound...]
            guard let end = rest.firstIndex(of: "\"") else { return nil }
            let found = String(rest[..<end])
            return found.isEmpty ? nil : found
        }
        clientVersion = value("INNERTUBE_CLIENT_VERSION")
        if let range = html.range(of: #""STS":(\d+)"#, options: .regularExpression) {
            signatureTimestamp = Int(html[range].dropFirst(6))
        }
        // Kept as the page has it (percent-encoded), since that's how the page sends it.
        visitorData = value("VISITOR_DATA")
        sessionIndex = value("SESSION_INDEX")
        if html.contains("\"LOGGED_IN\":true") { loggedIn = true } else if html.contains("\"LOGGED_IN\":false") { loggedIn = false }
        delegatedSessionId = value("DELEGATED_SESSION_ID")
        userSessionId = value("USER_SESSION_ID")
        if let sync = value("DATASYNC_ID") {
            let parts = sync.components(separatedBy: "||")
            let channelSync = parts.first ?? ""
            let userSync = parts.count > 1 ? parts[1] : ""
            if userSessionId == nil { userSessionId = userSync.isEmpty ? (channelSync.isEmpty ? nil : channelSync) : userSync }
            if delegatedSessionId == nil, !userSync.isEmpty, !channelSync.isEmpty { delegatedSessionId = channelSync }
        }
    }
}

public enum Suggestions {
    /** Reads `window.google.ac.h(["q",[["one",0,[…]],["two",…]]…])`. */
    public static func parse(_ text: String) -> [String] {
        guard let start = text.firstIndex(of: "("), let end = text.lastIndex(of: ")"), start < end else {
            return parseJSON(text)
        }
        return parseJSON(String(text[text.index(after: start)..<end]))
    }

    private static func parseJSON(_ text: String) -> [String] {
        guard let json = try? JSON(data: Data(text.utf8)) else { return [] }
        return json[1].array.compactMap { entry in
            entry.string ?? entry[0].string
        }
    }
}
