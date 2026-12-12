import Foundation

/** A message in a live chat. */
public struct ChatMessage: Sendable, Equatable, Identifiable {
    public var id: String
    public var author: String
    public var avatar: URL?
    public var text: String
    /** A Super Chat's amount ("€5.00"); nil for a plain message. */
    public var amount: String?
    /** A member, moderator or the channel itself. */
    public var badge: String?
    /** For a replay: when in the video it was sent. */
    public var offset: Double?

    public init(id: String, author: String, avatar: URL? = nil, text: String, amount: String? = nil, badge: String? = nil, offset: Double? = nil) {
        self.id = id
        self.author = author
        self.avatar = avatar
        self.text = text
        self.amount = amount
        self.badge = badge
        self.offset = offset
    }
}

/** One way of reading a chat: "Top chat" (YouTube leaves out what may be spam) or "Live chat" (everything). */
public struct ChatMode: Sendable, Equatable, Identifiable {
    public var title: String
    public var subtitle: String?
    /** Starts the chat over in this mode. */
    public var token: String
    public var selected: Bool
    public var id: String { title }

    public init(title: String, subtitle: String? = nil, token: String, selected: Bool = false) {
        self.title = title
        self.subtitle = subtitle
        self.token = token
        self.selected = selected
    }
}

/** A batch of chat messages and how to get the next one. */
public struct ChatPage: Sendable {
    public var messages: [ChatMessage]
    public var continuation: String?
    /** How long YouTube asks to wait before the next batch. */
    public var wait: Double
    /** The chat's modes, from the first batch's header (empty in later ones). */
    public var modes: [ChatMode]

    public init(messages: [ChatMessage] = [], continuation: String? = nil, wait: Double = 5, modes: [ChatMode] = []) {
        self.messages = messages
        self.continuation = continuation
        self.wait = wait
        self.modes = modes
    }
}

extension InnerTube {
    /** The next messages of a live stream's chat. */
    public func liveChat(_ token: String) async throws -> ChatPage {
        let json = try await post("live_chat/get_live_chat", ["continuation": token])
        return LiveChatParser.parse(json)
    }

    /** The chat of a stream that has ended, from [offset] seconds into it. */
    public func liveChatReplay(_ token: String, offset: Double) async throws -> ChatPage {
        let json = try await post("live_chat/get_live_chat_replay", [
            "continuation": token,
            "currentPlayerState": ["playerOffsetMs": String(Int(offset * 1000))],
        ])
        return LiveChatParser.parse(json)
    }
}

public enum LiveChatParser {
    /**
     * Where a chat starts, from the watch page's `liveChatRenderer`: the token
     * in its own `continuations`. Its header has short tokens for "Top chat"
     * and "Live chat" too, but those only work on youtube.com's chat page and
     * InnerTube answers them with a 400, so they're never taken from there.
     */
    public static func startToken(_ renderer: JSON) -> String? {
        for entry in renderer["continuations"].array {
            for key in ["reloadContinuationData", "invalidationContinuationData", "timedContinuationData", "liveChatReplayContinuationData"] {
                if let token = entry[path: key, "continuation"].string { return token }
            }
        }
        // Not where it should be: the longest token anywhere, which is the full one.
        return renderer.findAll("reloadContinuationData").compactMap { $0["continuation"].string }.max { $0.count < $1.count }
    }

    public static func parse(_ json: JSON) -> ChatPage {
        let chat = json[path: "continuationContents", "liveChatContinuation"]
        var page = ChatPage()
        for raw in chat["continuations"].array {
            for key in ["invalidationContinuationData", "timedContinuationData", "liveChatReplayContinuationData", "reloadContinuationData"] {
                let data = raw[key]
                guard data.exists else { continue }
                if page.continuation == nil { page.continuation = data["continuation"].string }
                if let ms = data["timeoutMs"].double { page.wait = max(1, ms / 1000) }
            }
        }
        // The header's modes. Unlike the watch page's, these tokens are whole and work here.
        let menu = chat[path: "header", "liveChatHeaderRenderer", "viewSelector", "sortFilterSubMenuRenderer", "subMenuItems"]
        page.modes = menu.array.compactMap { item in
            guard let title = item["title"].string,
                  let token = item[path: "continuation", "reloadContinuationData", "continuation"].string else { return nil }
            return ChatMode(title: title, subtitle: item["subtitle"].string, token: token, selected: item["selected"].bool ?? false)
        }
        for action in chat["actions"].array {
            if action["replayChatItemAction"].exists {
                let offset = Double(action[path: "replayChatItemAction", "videoOffsetTimeMsec"].string ?? "").map { $0 / 1000 }
                for inner in action[path: "replayChatItemAction", "actions"].array {
                    if var message = message(inner[path: "addChatItemAction", "item"]) {
                        message.offset = offset
                        page.messages.append(message)
                    }
                }
            } else if let message = message(action[path: "addChatItemAction", "item"]) {
                page.messages.append(message)
            }
        }
        return page
    }

    static func message(_ item: JSON) -> ChatMessage? {
        let text = item["liveChatTextMessageRenderer"]
        let paid = item["liveChatPaidMessageRenderer"]
        let renderer = text.exists ? text : paid
        guard renderer.exists, let id = renderer["id"].string else { return nil }
        let badges = renderer["authorBadges"].array.compactMap { $0[path: "liveChatAuthorBadgeRenderer", "tooltip"].string }
        return ChatMessage(
            id: id,
            author: renderer["authorName"].text ?? "",
            avatar: Thumbnails.best(renderer[path: "authorPhoto", "thumbnails"]),
            text: messageText(renderer["message"]),
            amount: paid.exists ? paid["purchaseAmountText"].text : nil,
            badge: badges.first
        )
    }

    /** A message's runs, with emoji images given as their shortcut. */
    static func messageText(_ message: JSON) -> String {
        message["runs"].array.map { run in
            if let text = run["text"].string { return text }
            let emoji = run["emoji"]
            if let id = emoji["emojiId"].string, id.unicodeScalars.count <= 4 { return id }
            return emoji["shortcuts"].array.first?.string ?? ""
        }.joined()
    }
}
