import Foundation

/**
 * Who KTube says it is when it talks to YouTube.
 *
 * Browsing (feeds, search, channels, comments, the account) speaks as
 * youtube.com in Safari: the same client, version and user agent as the
 * web page, with the same cookies the sign-in page set. To Google that's one
 * more Safari tab. Playback speaks as YouTube's app on Apple Vision Pro (with
 * YouTube's iPhone apps as fallbacks), which is given HLS streams AVPlayer
 * plays natively, without ever sending the account's cookies, so nothing
 * that's watched is tied to the account.
 */
public struct ClientProfile: Sendable, Hashable {
    public var name: String
    public var version: String
    /** The number in X-YouTube-Client-Name. */
    public var id: Int
    public var userAgent: String
    public var host: String
    /** Extra fields for `context.client` (device, OS). */
    public var extra: [String: String]
    public var intExtra: [String: Int]

    public init(name: String, version: String, id: Int, userAgent: String, host: String = "www.youtube.com", extra: [String: String] = [:], intExtra: [String: Int] = [:]) {
        self.name = name
        self.version = version
        self.id = id
        self.userAgent = userAgent
        self.host = host
        self.extra = extra
        self.intExtra = intExtra
    }

    /** Safari on a Mac, the browser iPads also claim to be. */
    public static let safariUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.1 Safari/605.1.15"

    /** youtube.com, as the page itself calls it. The version is refreshed from the page at start. */
    public static func web(version: String = "2.20261203.03.00") -> ClientProfile {
        ClientProfile(
            name: "WEB",
            version: version,
            id: 1,
            userAgent: safariUserAgent,
            extra: ["platform": "DESKTOP", "browserName": "Safari", "browserVersion": "26.1", "osName": "Macintosh", "osVersion": "10_15_7", "clientFormFactor": "UNKNOWN_FORM_FACTOR"]
        )
    }

    /**
     * YouTube on Apple Vision Pro, the first choice for playback: it is given
     * HLS (H.264 up to 1080p, VP9 up to 4K) and plain file links, and unlike
     * YouTube's other apps it isn't asked for a proof-of-origin token.
     * "Made for kids" videos aren't given to it.
     */
    public static let visionOS = ClientProfile(
        name: "VISIONOS",
        version: "1.02",
        id: 101,
        userAgent: visionUserAgent,
        extra: ["deviceMake": "Apple", "deviceModel": "RealityDevice17,1", "osName": "visionOS", "osVersion": "26.5.23O471", "userAgent": visionUserAgent]
    )
    static let visionUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"

    /** YouTube's app for creators on iPhone: H.264 and AAC only, and it plays what the Vision Pro app isn't given. */
    public static let iosProducer = ClientProfile(
        name: "IOS_PRODUCER",
        version: "0.147.945",
        id: 92,
        userAgent: "com.google.ios.youtubeproducer/0.147.945 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)",
        extra: ["deviceMake": "Apple", "deviceModel": "iPhone16,2", "osName": "iPhone", "osVersion": "18.3.2.22D82", "userAgent": "com.google.ios.youtubeproducer/0.147.945 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)"]
    )

    /** YouTube's iPhone app: HLS for live streams and some videos. */
    public static let ios = ClientProfile(
        name: "IOS",
        version: "20.10.4",
        id: 5,
        userAgent: "com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)",
        host: "youtubei.googleapis.com",
        extra: ["deviceMake": "Apple", "deviceModel": "iPhone16,2", "osName": "iPhone", "osVersion": "18.3.2.22D82"]
    )

    /** YouTube on a VR headset: direct file links without signatures, the last fallback. */
    public static let androidVR = ClientProfile(
        name: "ANDROID_VR",
        version: "1.62.27",
        id: 28,
        userAgent: "com.google.android.apps.youtube.vr.oculus/1.62.27 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip",
        host: "youtubei.googleapis.com",
        extra: ["deviceMake": "Oculus", "deviceModel": "Quest 3", "osName": "Android", "osVersion": "12L"],
        intExtra: ["androidSdkVersion": 32]
    )

    /** The user agent AVPlayer should send when fetching streams this client was given. */
    public var streamUserAgent: String { userAgent }
}

/**
 * The parts of a youtube.com session: the version of the page, the visitor
 * id it was given, and when signed in, the cookies and session ids its
 * requests carry.
 */
public struct WebSession: Codable, Sendable, Equatable {
    public var clientVersion: String
    public var visitorData: String?
    public var hl: String
    public var gl: String
    /** Cookies for .youtube.com, by name. Empty when signed out. */
    public var cookies: [String: String]
    /** The signed-in user's session id, which youtube.com mixes into its signature. */
    public var userSessionId: String?
    /** The secondary channel (brand account) in use, if any. */
    public var delegatedSessionId: String?
    /** The channel picked in KTube: a brand account's page id, "" for the account's own; nil: as youtube.com has it. */
    public var chosenPageId: String?
    public var sessionIndex: String

    public init(clientVersion: String = ClientProfile.web().version, visitorData: String? = nil, hl: String = "en", gl: String = "US", cookies: [String: String] = [:], userSessionId: String? = nil, delegatedSessionId: String? = nil, sessionIndex: String = "0") {
        self.clientVersion = clientVersion
        self.visitorData = visitorData
        self.hl = hl
        self.gl = gl
        self.cookies = cookies
        self.userSessionId = userSessionId
        self.delegatedSessionId = delegatedSessionId
        self.sessionIndex = sessionIndex
    }

    public var isSignedIn: Bool {
        cookies["SAPISID"] != nil || cookies["__Secure-3PAPISID"] != nil
    }

    /** Whether both are one sign-in, whatever else about them changed since. */
    public func sameAccount(as other: WebSession) -> Bool {
        isSignedIn && cookies["SAPISID"] == other.cookies["SAPISID"] && cookies["__Secure-3PAPISID"] == other.cookies["__Secure-3PAPISID"]
    }

    public var cookieHeader: String? {
        guard !cookies.isEmpty else { return nil }
        return cookies.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")
    }

    /**
     * The Authorization header youtube.com sends when signed in: a SHA-1 of
     * the time, the SAPISID cookie and the origin, once for each of the
     * three SAPISID cookies it has.
     */
    public func authorization(origin: String = "https://www.youtube.com", now: Date = Date()) -> String? {
        let timestamp = String(Int(now.timeIntervalSince1970))
        let schemes: [(String, String?)] = [
            ("SAPISIDHASH", cookies["SAPISID"] ?? cookies["__Secure-3PAPISID"]),
            ("SAPISID1PHASH", cookies["__Secure-1PAPISID"]),
            ("SAPISID3PHASH", cookies["__Secure-3PAPISID"]),
        ]
        let parts = schemes.compactMap { scheme, sid -> String? in
            guard let sid else { return nil }
            var input: [String] = []
            if let userSessionId { input.append(userSessionId) }
            input.append(contentsOf: [timestamp, sid, origin])
            var hash = "\(timestamp)_\(Hashing.sha1Hex(input.joined(separator: " ")))"
            if userSessionId != nil { hash += "_u" }
            return "\(scheme) \(hash)"
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /** Whether a `Set-Cookie` header takes its cookie away: a Max-Age of nothing, or a date gone by. */
    static func isExpired(_ header: String, now: Date = Date()) -> Bool {
        var expires: String?
        for part in header.split(separator: ";").dropFirst() {
            let pair = part.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard pair.count == 2 else { continue }
            switch pair[0].lowercased() {
            case "max-age": if let seconds = Double(pair[1]) { return seconds <= 0 }
            case "expires": expires = pair[1]
            default: break
            }
        }
        guard let expires else { return false }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        // "Thu, 01 Jan 1970 00:00:00 GMT", or with dashes as it was once written.
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        guard let date = formatter.date(from: expires.replacingOccurrences(of: "-", with: " ")) else { return false }
        return date <= now
    }

    /** Takes the cookies a response set (`Set-Cookie`), so the session stays fresh. */
    public mutating func absorb(setCookieHeaders headers: [String]) -> Bool {
        var changed = false
        for header in headers {
            // Several cookies can share one header, split by ", " before a name=.
            for raw in header.components(separatedBy: CharacterSet(charactersIn: "\n")) {
                guard let first = raw.split(separator: ";").first else { continue }
                let pair = first.split(separator: "=", maxSplits: 1).map { String($0).trimmingCharacters(in: .whitespaces) }
                guard pair.count == 2, !pair[0].isEmpty else { continue }
                if Self.isExpired(raw) {
                    if cookies.removeValue(forKey: pair[0]) != nil { changed = true }
                } else if cookies[pair[0]] != nil, cookies[pair[0]] != pair[1] {
                    // Only cookies the session already has are kept fresh; new
                    // tracking cookies a response tries to set are not taken.
                    cookies[pair[0]] = pair[1]
                    changed = true
                }
            }
        }
        return changed
    }
}
