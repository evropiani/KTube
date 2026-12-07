import Foundation

public enum ChannelParser {
    /** The Videos tab, which a channel's page opens on in KTube. */
    public static let videosParams = "EgZ2aWRlb3PyBgQKAjoA"

    /** The tabs KTube shows, in this order. */
    public static let shownTabs = ["Videos", "Shorts", "Live", "Playlists", "Posts", "Podcasts", "Releases"]

    public static func parse(_ json: JSON, id: String) -> ChannelPage {
        let metadata = json[path: "metadata", "channelMetadataRenderer"]
        let channelId = metadata["externalId"].string ?? id
        var channel = ChannelItem(id: channelId, title: metadata["title"].string ?? "")
        var banner: URL?
        var description = metadata["description"].string

        let header = json["header"]
        let model = header.find("pageHeaderViewModel")
        if model.exists {
            channel.title = model["title"].text ?? model[path: "title", "dynamicTextViewModel", "text", "content"].string ?? channel.title
            channel.avatar = Thumbnails.best(model.find("avatarViewModel")[path: "image", "sources"])
            for row in model[path: "metadata", "contentMetadataViewModel", "metadataRows"].array {
                for part in row["metadataParts"].array {
                    guard let text = part["text"].text else { continue }
                    let lower = text.lowercased()
                    if text.hasPrefix("@") { channel.handle = text }
                    else if lower.contains("subscriber") { channel.subscribersText = text }
                    else if lower.contains("video") { channel.videoCountText = text }
                }
            }
            banner = Thumbnails.best(model[path: "banner", "imageBannerViewModel", "image", "sources"])
            if let d = model.find("descriptionPreviewViewModel")[path: "description", "content"].string { description = d }
        } else {
            let c4 = header["c4TabbedHeaderRenderer"]
            if c4.exists {
                channel.title = c4["title"].text ?? channel.title
                channel.avatar = Thumbnails.best(c4[path: "avatar", "thumbnails"])
                channel.subscribersText = c4["subscriberCountText"].text
                channel.videoCountText = c4["videosCountText"].text
                channel.handle = c4["channelHandleText"].text
                banner = Thumbnails.best(c4[path: "banner", "thumbnails"])
            }
        }
        if channel.avatar == nil {
            channel.avatar = Thumbnails.best(metadata[path: "avatar", "thumbnails"])
        }

        var tabs: [ChannelTab] = []
        var feed = FeedPage()
        for raw in json[path: "contents", "twoColumnBrowseResultsRenderer", "tabs"].array {
            let tab = raw["tabRenderer"]
            guard tab.exists, let title = tab["title"].string else { continue }
            let endpoint = tab[path: "endpoint", "browseEndpoint"]
            let selected = tab["selected"].bool ?? false
            if shownTabs.contains(title) {
                tabs.append(ChannelTab(
                    title: title,
                    browseId: endpoint["browseId"].string ?? channelId,
                    params: endpoint["params"].string?.removingPercentEncoding,
                    selected: selected
                ))
            }
            if selected {
                feed = ItemExtractor.extract(tab["content"])
            }
        }
        tabs.sort { (shownTabs.firstIndex(of: $0.title) ?? 99) < (shownTabs.firstIndex(of: $1.title) ?? 99) }
        // The channel's own videos don't name it; fill it in.
        feed.items = feed.items.map { item in
            switch item {
            case .video(var v):
                if v.channelName == nil { v.channelName = channel.title }
                if v.channelId == nil { v.channelId = channel.id }
                if v.channelAvatar == nil { v.channelAvatar = channel.avatar }
                return .video(v)
            case .short(var v):
                if v.channelName == nil { v.channelName = channel.title }
                if v.channelId == nil { v.channelId = channel.id }
                return .short(v)
            default:
                return item
            }
        }
        return ChannelPage(channel: channel, banner: banner, description: description, tabs: tabs, feed: feed)
    }
}

public enum PlaylistParser {
    public static func parse(_ json: JSON, id: String) -> PlaylistPage {
        let micro = json[path: "microformat", "microformatDataRenderer"]
        var playlist = PlaylistItem(id: id, title: micro["title"].string ?? "Playlist", thumbnail: Thumbnails.best(micro[path: "thumbnail", "thumbnails"]))
        var description = micro["description"].string

        let model = json["header"].find("pageHeaderViewModel")
        if model.exists {
            playlist.title = model["title"].text ?? model[path: "title", "dynamicTextViewModel", "text", "content"].string ?? playlist.title
            for row in model[path: "metadata", "contentMetadataViewModel", "metadataRows"].array {
                for part in row["metadataParts"].array {
                    if let text = part[path: "avatarStack", "avatarStackViewModel", "text", "content"].string {
                        playlist.channelName = text.hasPrefix("by ") ? String(text.dropFirst(3)) : text
                        playlist.channelId = part.find("browseEndpoint")["browseId"].string
                    } else if let text = part["text"].text, text.lowercased().contains("video") || text.lowercased().contains("episode") {
                        playlist.videoCountText = text
                    }
                }
            }
            if let d = model.find("descriptionPreviewViewModel")[path: "description", "content"].string { description = d }
        }
        let old = json[path: "header", "playlistHeaderRenderer"]
        if old.exists {
            playlist.title = old["title"].text ?? playlist.title
            playlist.channelName = old["ownerText"].text ?? playlist.channelName
            playlist.videoCountText = old["numVideosText"].text ?? playlist.videoCountText
            description = old["descriptionText"].text ?? description
        }
        if description?.isEmpty == true { description = nil }

        var feed = ItemExtractor.extract(json["contents"], playlistId: id)
        feed.items = feed.items.map { item in
            if case .video(var v) = item {
                v.playlistId = id
                return .video(v)
            }
            return item
        }
        playlist.firstVideoId = feed.videos.first?.id
        if playlist.thumbnail == nil { playlist.thumbnail = feed.videos.first?.thumbnailURL }
        return PlaylistPage(playlist: playlist, description: description, feed: feed)
    }
}

public enum AccountParser {
    public static func parse(_ json: JSON) -> AccountInfo? {
        let header = json.find("activeAccountHeaderRenderer")
        guard header.exists, let name = header["accountName"].text else { return nil }
        let channelId = header.find("browseEndpoint")["browseId"].string
        return AccountInfo(
            name: name,
            handle: header["channelHandle"].text,
            avatar: Thumbnails.best(header[path: "accountPhoto", "thumbnails"]),
            channelId: channelId?.hasPrefix("UC") == true ? channelId : nil
        )
    }
}
