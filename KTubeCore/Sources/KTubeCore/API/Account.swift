import Foundation

/** One of the account's playlists, as the "Save to playlist" sheet lists it. */
public struct PlaylistChoice: Identifiable, Hashable, Sendable {
    public var id: String
    public var title: String
    /** Whether the video is in it already. */
    public var contains: Bool
    public var privacy: String?

    public init(id: String, title: String, contains: Bool, privacy: String? = nil) {
        self.id = id
        self.title = title
        self.contains = contains
        self.privacy = privacy
    }
}

public enum PlaylistPrivacy: String, CaseIterable, Sendable {
    case `private` = "PRIVATE", unlisted = "UNLISTED", `public` = "PUBLIC"

    public var label: String {
        switch self {
        case .private: return "Private"
        case .unlisted: return "Unlisted"
        case .public: return "Public"
        }
    }
}

/**
 * What a signed-in account can change on YouTube: its playlists and the
 * feedback that steers its recommendations. Each needs the account and
 * throws `notSignedIn` without it.
 */
extension InnerTube {
    /** "Not interested", "Don't recommend channel" and the like, from a menu's token. */
    public func feedback(_ token: String) async throws {
        _ = try await signedInPost("feedback", ["feedbackTokens": [token], "isFeedbackTokenUnencrypted": false, "shouldMerge": false])
    }

    /** The account's playlists, each saying whether [videoId] is in it. */
    public func playlistChoices(for videoId: String) async throws -> [PlaylistChoice] {
        let json = try await signedInPost("playlist/get_add_to_playlist", ["videoIds": [videoId], "excludeWatchLater": false])
        return AccountParser.playlistChoices(json)
    }

    /**
     * Whether the account can change a playlist: YouTube lists the ones it can
     * when asked where to save a video ([videoId], one of the playlist's own).
     */
    public func ownsPlaylist(_ playlistId: String, videoId: String?) async -> Bool {
        guard session.isSignedIn else { return false }
        // Watch Later and Liked videos.
        if ["WL", "LL"].contains(playlistId) { return true }
        guard let choices = try? await playlistChoices(for: videoId ?? "jNQXAC9IVRw") else { return false }
        return choices.contains { $0.id == playlistId }
    }

    public func addToPlaylist(_ playlistId: String, videoId: String) async throws {
        _ = try await signedInPost("browse/edit_playlist", ["playlistId": playlistId, "actions": [["addedVideoId": videoId, "action": "ACTION_ADD_VIDEO"]]])
    }

    public func removeFromPlaylist(_ playlistId: String, videoId: String) async throws {
        _ = try await signedInPost("browse/edit_playlist", ["playlistId": playlistId, "actions": [["removedVideoId": videoId, "action": "ACTION_REMOVE_VIDEO_BY_VIDEO_ID"]]])
    }

    /** A new playlist, with [videoId] in it if given. Returns its id. */
    @discardableResult
    public func createPlaylist(title: String, privacy: PlaylistPrivacy, videoId: String? = nil) async throws -> String? {
        var body: [String: Any] = ["title": title, "privacyStatus": privacy.rawValue]
        if let videoId { body["videoIds"] = [videoId] }
        let json = try await signedInPost("playlist/create", body)
        return json["playlistId"].string
    }

    public func renamePlaylist(_ playlistId: String, title: String) async throws {
        _ = try await signedInPost("browse/edit_playlist", ["playlistId": playlistId, "actions": [["action": "ACTION_SET_PLAYLIST_NAME", "playlistName": title]]])
    }

    public func setPlaylistPrivacy(_ playlistId: String, _ privacy: PlaylistPrivacy) async throws {
        _ = try await signedInPost("browse/edit_playlist", ["playlistId": playlistId, "actions": [["action": "ACTION_SET_PLAYLIST_PRIVACY", "playlistPrivacy": "PLAYLIST_PRIVACY_" + privacy.rawValue]]])
    }

    public func deletePlaylist(_ playlistId: String) async throws {
        _ = try await signedInPost("playlist/delete", ["playlistId": playlistId])
    }
}

// --------------------------------------------------------------- comments --

extension InnerTube {
    /** Posts a comment under [videoId]. [params] from the comments page if it had them. */
    public func createComment(videoId: String, text: String, params: String? = nil) async throws {
        _ = try await signedInPost("comment/create_comment", [
            "createCommentParams": params ?? CommentParams.create(videoId: videoId),
            "commentText": text,
        ])
    }

    /** Replies to a comment. */
    public func replyToComment(videoId: String, commentId: String, text: String, params: String? = nil) async throws {
        _ = try await signedInPost("comment/create_comment_reply", [
            "createReplyParams": params ?? CommentParams.reply(videoId: videoId, commentId: commentId),
            "commentText": text,
        ])
    }

    /** Likes or un-likes a comment, with the command YouTube gave for it. */
    public func performCommentAction(_ action: String) async throws {
        _ = try await signedInPost("comment/perform_comment_action", ["actions": [action]])
    }
}

/** The params youtube.com sends with a new comment or reply, for when the page didn't give them. */
public enum CommentParams {
    /** { 2: video id, 5: { 1: 0 }, 10: 7 } */
    public static func create(videoId: String) -> String {
        var inner = Proto()
        inner.varint(1, 0)
        var message = Proto()
        message.bytes(2, Array(videoId.utf8))
        message.bytes(5, inner.bytes)
        message.varint(10, 7)
        return encode(message)
    }

    /** { 2: video id, 4: comment id, 5: { 1: 0 }, 10: 7 } */
    public static func reply(videoId: String, commentId: String) -> String {
        var inner = Proto()
        inner.varint(1, 0)
        var message = Proto()
        message.bytes(2, Array(videoId.utf8))
        message.bytes(4, Array(commentId.utf8))
        message.bytes(5, inner.bytes)
        message.varint(10, 7)
        return encode(message)
    }

    static func encode(_ proto: Proto) -> String {
        let base64 = Data(proto.bytes).base64EncodedString()
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-_.!~*'()")
        return base64.addingPercentEncoding(withAllowedCharacters: allowed) ?? base64
    }
}

extension AccountParser {
    /** playlist/get_add_to_playlist, in its older renderer shape or the newer view-model one. */
    public static func playlistChoices(_ json: JSON) -> [PlaylistChoice] {
        var choices: [PlaylistChoice] = []
        for option in json.findAll("playlistAddToOptionRenderer") {
            guard let id = option["playlistId"].string else { continue }
            choices.append(PlaylistChoice(
                id: id,
                title: option["title"].text ?? id,
                contains: option["containsSelectedVideos"].string == "ALL",
                privacy: option["privacy"].string
            ))
        }
        if choices.isEmpty {
            // The view-model shape: a list item per playlist, with the add and remove commands.
            for item in json.findAll("listItemViewModel") {
                guard let id = item.find("playlistId").string,
                      let title = item[path: "title", "content"].string else { continue }
                let selected = item.find("isSelected").bool ?? (item[path: "trailingButtons"].find("iconName").string?.contains("CHECK") ?? false)
                choices.append(PlaylistChoice(id: id, title: title, contains: selected))
            }
        }
        return choices
    }
}

// ---------------------------------------------------------- notifications --

/** A notification from the bell: a new upload, a reply, a mention. */
public struct NotificationItem: Identifiable, Sendable, Equatable {
    public var id: String
    public var text: String
    public var time: String?
    /** The channel's picture. */
    public var avatar: URL?
    /** The video's thumbnail, when it's about a video. */
    public var thumbnail: URL?
    public var videoId: String?
    public var channelId: String?
    public var read: Bool

    public init(id: String, text: String, time: String? = nil, avatar: URL? = nil, thumbnail: URL? = nil, videoId: String? = nil, channelId: String? = nil, read: Bool = false) {
        self.id = id
        self.text = text
        self.time = time
        self.avatar = avatar
        self.thumbnail = thumbnail
        self.videoId = videoId
        self.channelId = channelId
        self.read = read
    }
}

public struct NotificationsPage: Sendable {
    public var items: [NotificationItem]
    public var continuation: String?
}

/** One of the channels the signed-in account can act as. */
public struct AccountChoice: Identifiable, Sendable, Equatable {
    public var id: String { pageId ?? "primary" }
    public var name: String
    public var handle: String?
    public var avatar: URL?
    /** The brand account's page id; nil for the account's own channel. */
    public var pageId: String?
    public var selected: Bool
}

extension InnerTube {
    /** The bell's notifications, newest first. */
    public func notifications() async throws -> NotificationsPage {
        let json = try await signedInPost("notification/get_notification_menu", ["notificationsMenuRequestType": "NOTIFICATIONS_MENU_REQUEST_TYPE_INBOX"])
        return AccountParser.notifications(json)
    }

    public func notificationsContinuation(_ token: String) async throws -> NotificationsPage {
        let json = try await signedInPost("notification/get_notification_menu", ["ctoken": token])
        return AccountParser.notifications(json)
    }

    /** How many notifications haven't been seen. */
    public func unseenNotifications() async throws -> Int {
        let json = try await signedInPost("notification/get_unseen_count", [:])
        return json["unseenCount"].int ?? json.find("unseenCount").int ?? 0
    }

    /** The account's channels (its own and any brand accounts). */
    public func accountChoices() async throws -> [AccountChoice] {
        let json = try await signedInPost("account/accounts_list", [
            "requestType": "ACCOUNTS_LIST_REQUEST_TYPE_CHANNEL_SWITCHER",
            "callCircumstance": "SWITCHING_USERS_FULL",
        ])
        return AccountParser.accountChoices(json)
    }

}

extension AccountParser {
    public static func notifications(_ json: JSON) -> NotificationsPage {
        let items = json.findAll("notificationRenderer").compactMap { n -> NotificationItem? in
            guard let text = n["shortMessage"].text else { return nil }
            let endpoint = n["navigationEndpoint"]
            return NotificationItem(
                id: n["notificationId"].string ?? n["trackingParams"].string ?? text,
                text: text,
                time: n["sentTimeText"].text,
                avatar: Thumbnails.best(n[path: "thumbnail", "thumbnails"]),
                thumbnail: Thumbnails.best(n[path: "videoThumbnail", "thumbnails"]),
                videoId: endpoint.find("watchEndpoint")["videoId"].string,
                channelId: endpoint.find("browseEndpoint")["browseId"].string,
                read: n["read"].bool ?? false
            )
        }
        let continuation = json.find("continuationItemRenderer").find("token").string
        return NotificationsPage(items: items, continuation: continuation)
    }

    public static func accountChoices(_ json: JSON) -> [AccountChoice] {
        json.findAll("accountItem").compactMap { item in
            guard let name = item["accountName"].text else { return nil }
            var pageId: String?
            for token in item.find("selectActiveIdentityEndpoint")["supportedTokens"].array {
                if let id = token[path: "pageIdToken", "pageId"].string { pageId = id }
            }
            return AccountChoice(
                name: name,
                handle: item["channelHandle"].text ?? item["accountByline"].text,
                avatar: Thumbnails.best(item[path: "accountPhoto", "thumbnails"]),
                pageId: pageId,
                selected: item["isSelected"].bool ?? false
            )
        }
    }
}
