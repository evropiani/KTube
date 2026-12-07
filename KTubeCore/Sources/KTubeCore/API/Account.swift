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
