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

/** A batch of chat messages and how to get the next one. */
public struct ChatPage: Sendable {
    public var messages: [ChatMessage]
    public var continuation: String?
    /** How long YouTube asks to wait before the next batch. */
    public var wait: Double

    public init(messages: [ChatMessage] = [], continuation: String? = nil, wait: Double = 5) {
        self.messages = messages
        self.continuation = continuation
        self.wait = wait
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
