import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/** A TV linked with its code ("Link with TV code" in YouTube on the TV). */
public struct LinkedScreen: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var loungeToken: String
    /** When the token runs out (ms since 1970); it's renewed before that. */
    public var expiration: Double

    public init(id: String, name: String, loungeToken: String, expiration: Double) {
        self.id = id
        self.name = name
        self.loungeToken = loungeToken
        self.expiration = expiration
    }
}

public enum TVLinkError: Error, LocalizedError, Equatable {
    case badCode
    case unlinked
    case unreachable(String)

    public var errorDescription: String? {
        switch self {
        case .badCode: return "That code didn't work. On the TV, open YouTube's settings, pick Link with TV code, and type the code it shows."
        case .unlinked: return "The link with this TV has run out. Link it again with a new code: on the TV, YouTube's settings, Link with TV code."
        case .unreachable(let why): return "The TV didn't answer (\(why)). Make sure YouTube is open on it."
        }
    }
}

/**
 * Sends videos to YouTube on a TV, the way YouTube's phone app does after
 * "Link with TV code": the code gives a lounge token for that TV, a session
 * is bound with it, and commands (play this video from here, pause, seek)
 * go through YouTube's servers to the TV. No account is involved.
 */
public actor TVLink {
    private let urlSession: URLSession
    private let deviceId = UUID().uuidString
    private var rid = Int.random(in: 10000...80000)
    private var ofs = 0
    private var sid: String?
    private var gsession: String?
    private var boundScreen: String?

    public init(urlSession: URLSession = URLSession(configuration: .ephemeral)) {
        self.urlSession = urlSession
    }

    /** The TV showing [code] (12 digits, spaces allowed). */
    public func pair(code: String) async throws -> LinkedScreen {
        let digits = code.filter(\.isNumber)
        guard digits.count >= 6 else { throw TVLinkError.badCode }
        let json = try await form("https://www.youtube.com/api/lounge/pairing/get_screen", ["pairing_code": digits])
        let screen = json["screen"]
        guard let id = screen["screenId"].string, let token = screen["loungeToken"].string else { throw TVLinkError.badCode }
        return LinkedScreen(id: id, name: screen["name"].string ?? "YouTube on TV", loungeToken: token, expiration: screen["expiration"].double ?? 0)
    }

    /** A fresh token for a TV linked before, when its token is near its end. */
    public func refresh(_ screen: LinkedScreen) async throws -> LinkedScreen {
        guard screen.expiration - Date().timeIntervalSince1970 * 1000 < 86_400_000 else { return screen }
        let json = try await form("https://www.youtube.com/api/lounge/pairing/get_lounge_token_batch", ["screen_ids": screen.id])
        guard let fresh = json["screens"].array.first(where: { $0["screenId"].string == screen.id }),
              let token = fresh["loungeToken"].string else { return screen }
        var renewed = screen
        renewed.loungeToken = token
        renewed.expiration = fresh["expiration"].double ?? screen.expiration
        return renewed
    }

    /** Plays [videoId] on the TV from [time] seconds. */
    public func play(_ videoId: String, at time: Double, on screen: LinkedScreen) async throws {
        try await send("setPlaylist", [
            "videoId": videoId,
            "currentTime": String(Int(time)),
            "currentIndex": "0",
            "listId": "",
            "videoIds": videoId,
        ], to: screen)
    }

    public func pause(on screen: LinkedScreen) async throws { try await send("pause", [:], to: screen) }
    public func resume(on screen: LinkedScreen) async throws { try await send("play", [:], to: screen) }
    public func seek(to time: Double, on screen: LinkedScreen) async throws { try await send("seekTo", ["newTime": String(Int(time))], to: screen) }

    // ------------------------------------------------------------ the session --

    private func bindParams(_ screen: LinkedScreen) -> [String: String] {
        var params = [
            "device": "REMOTE_CONTROL",
            "id": deviceId,
            "name": "KTube",
            "app": "youtube-desktop",
            "mdx-version": "3",
            "loungeIdToken": screen.loungeToken,
            "VER": "8",
            "v": "2",
            "t": "1",
            "CVER": "1",
            "auth_failure_option": "send_error",
            "zx": String((0..<12).map { _ in "abcdefghijklmnopqrstuvwxyz0123456789".randomElement()! }),
        ]
        rid += 1
        params["RID"] = String(rid)
        if let sid { params["SID"] = sid }
        if let gsession { params["gsessionid"] = gsession }
        return params
    }

    /** Opens a session with the TV's lounge (once per TV). */
    private func bind(_ screen: LinkedScreen) async throws {
        if boundScreen == screen.id, sid != nil { return }
        sid = nil
        gsession = nil
        ofs = 0
        var components = URLComponents(string: "https://www.youtube.com/api/lounge/bc/bind")!
        components.queryItems = bindParams(screen).map { URLQueryItem(name: $0.key, value: $0.value) }
        let text = try await post(components.url!, ["count": "0"])
        // Chunks of "length\n[[n,[...]],…]": the session id is in ["c", SID, …], the
        // other one in ["S", gsessionid].
        if let range = text.range(of: #"\["c","([^"]+)""#, options: .regularExpression) {
            sid = String(text[range].dropFirst(5).dropLast())
        }
        if let range = text.range(of: #"\["S","([^"]+)""#, options: .regularExpression) {
            gsession = String(text[range].dropFirst(5).dropLast())
        }
        guard sid != nil else { throw TVLinkError.unreachable("no session") }
        boundScreen = screen.id
    }

    private func send(_ command: String, _ args: [String: String], to screen: LinkedScreen) async throws {
        do {
            try await bind(screen)
            try await sendCommand(command, args, screen)
        } catch {
            // The session may have expired: once more with a new one.
            sid = nil
            boundScreen = nil
            do {
                try await bind(screen)
                try await sendCommand(command, args, screen)
            } catch TVLinkError.badCode {
                // No code was typed here: it's the link that YouTube no longer knows.
                throw TVLinkError.unlinked
            }
        }
    }

    private func sendCommand(_ command: String, _ args: [String: String], _ screen: LinkedScreen) async throws {
        var components = URLComponents(string: "https://www.youtube.com/api/lounge/bc/bind")!
        components.queryItems = bindParams(screen).map { URLQueryItem(name: $0.key, value: $0.value) }
        var fields = ["count": "1", "ofs": String(ofs), "req0__sc": command]
        for (key, value) in args { fields["req0_" + key] = value }
        ofs += 1
        _ = try await post(components.url!, fields)
    }

    // --------------------------------------------------------------- requests --

    private func form(_ url: String, _ fields: [String: String]) async throws -> JSON {
        let text = try await post(URL(string: url)!, fields)
        guard let json = try? JSON(data: Data(text.utf8)) else { throw TVLinkError.badCode }
        return json
    }

    private func post(_ url: URL, _ fields: [String: String]) async throws -> String {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        request.setValue(ClientProfile.safariUserAgent, forHTTPHeaderField: "User-Agent")
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        request.httpBody = fields.map { key, value in
            "\(key)=\(value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value)"
        }.joined(separator: "&").data(using: .utf8)
        request.timeoutInterval = 15
        let (data, response) = try await urlSession.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 404 || status == 400 { throw TVLinkError.badCode }
        guard (200..<300).contains(status) else { throw TVLinkError.unreachable("HTTP \(status)") }
        return String(decoding: data, as: UTF8.self)
    }
}
