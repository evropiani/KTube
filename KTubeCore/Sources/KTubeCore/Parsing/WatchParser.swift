import Foundation

/** Reads the watch page (the `next` endpoint): details, channel, related videos, comments, chapters. */
public enum WatchParser {
    public static func parse(_ json: JSON, videoId: String) -> VideoDetails {
        let results = json[path: "contents", "twoColumnWatchNextResults"]
        let primaryList = results[path: "results", "results", "contents"].array
        let primary = primaryList.first { $0["videoPrimaryInfoRenderer"].exists }?["videoPrimaryInfoRenderer"] ?? .null
        let secondary = primaryList.first { $0["videoSecondaryInfoRenderer"].exists }?["videoSecondaryInfoRenderer"] ?? .null

        var details = VideoDetails(id: videoId, title: primary["title"].text ?? "")
        let viewCount = primary[path: "viewCount", "videoViewCountRenderer"]
        details.viewsText = viewCount["viewCount"].text
        details.shortViewsText = viewCount["extraShortViewCount"].text.map { $0.lowercased().contains("view") ? $0 : $0 + " views" }
            ?? viewCount["shortViewCount"].text
        if viewCount["isLive"].bool == true, let live = viewCount["viewCount"].text {
            details.viewsText = live
            details.shortViewsText = live
        }
        details.dateText = primary["dateText"].text
        details.relativeDateText = primary["relativeDateText"].text

        // Likes: the newer view models first, then the older toggle buttons.
        let likeModel = primary.find("likeButtonViewModel").find("toggleButtonViewModel")
        if likeModel.exists {
            details.likesText = likeModel[path: "toggleButtonViewModel", "defaultButtonViewModel", "buttonViewModel", "title"].string
                ?? likeModel.find("defaultButtonViewModel")[path: "buttonViewModel", "title"].string
        }
        if details.likesText == nil {
            details.likesText = primary.find("segmentedLikeDislikeButtonRenderer")[path: "likeButton", "toggleButtonRenderer", "defaultText"].text
        }
        if let status = primary.find("likeButtonViewModel")["likeStatusEntity"]["likeStatus"].string {
            details.likeStatus = LikeStatus(rawValue: status)
        }
        if details.likesText?.lowercased() == "like" { details.likesText = nil }

        // The channel.
        let owner = secondary[path: "owner", "videoOwnerRenderer"]
        if let channelId = owner[path: "navigationEndpoint", "browseEndpoint", "browseId"].string
            ?? owner[path: "title", "runs", 0, "navigationEndpoint", "browseEndpoint", "browseId"].string {
            let handleURL = owner[path: "navigationEndpoint", "browseEndpoint", "canonicalBaseUrl"].string
            details.channel = ChannelItem(
                id: channelId,
                title: owner["title"].text ?? "",
                avatar: Thumbnails.best(owner[path: "thumbnail", "thumbnails"]),
                handle: handleURL.flatMap { $0.hasPrefix("/@") ? String($0.dropFirst()) : nil },
                subscribersText: owner["subscriberCountText"].text
            )
        }
        let subscribe = secondary[path: "subscribeButton", "subscribeButtonRenderer"]
        if let subscribed = subscribe["subscribed"].bool { details.isSubscribed = subscribed }
        if details.isSubscribed == nil {
            let state = json.find("subscriptionStateEntity")
            if let subscribed = state["subscribed"].bool { details.isSubscribed = subscribed }
        }

        details.description = secondary[path: "attributedDescription", "content"].string
            ?? secondary["description"].text
            ?? ""

        details.heatmap = HeatmapParser.parse(json)
        // Live chat (or its replay, for a stream that has ended).
        let chat = results[path: "conversationBar", "liveChatRenderer"]
        if chat.exists {
            details.liveChatIsReplay = chat["isReplay"].bool ?? false
            details.liveChatToken = LiveChatParser.startToken(chat)
        } else {
            details.liveChatNotice = results[path: "conversationBar", "conversationBarRenderer", "availabilityMessage", "messageRenderer", "text"].text
        }

        // Related videos (sidebar), without adverts.
        let related = ItemExtractor.extract(results["secondaryResults"])
        details.related = related.items
        details.relatedContinuation = related.continuation

        // Comments: the token in the comments section, and its header's count when present.
        for section in primaryList {
            let item = section["itemSectionRenderer"]
            guard item["sectionIdentifier"].string == "comment-item-section" || item["targetId"].string == "comments-section" else { continue }
            if let token = item[path: "contents", 0, "continuationItemRenderer"].exists ? ItemExtractor.continuationToken(item[path: "contents", 0, "continuationItemRenderer"]) : nil {
                details.commentsToken = token
            }
        }
        if details.commentsToken == nil {
            for panel in json["engagementPanels"].array {
                let p = panel["engagementPanelSectionListRenderer"]
                guard (p["panelIdentifier"].string ?? "").contains("comment") else { continue }
                let cont = p.find("continuationItemRenderer")
                if cont.exists { details.commentsToken = ItemExtractor.continuationToken(cont) }
                details.commentsCountText = p.find("contextualInfo").text
            }
        }
        let entry = json.find("commentsEntryPointHeaderRenderer")
        if entry.exists, let count = entry["commentCount"].text { details.commentsCountText = count }

        details.chapters = chapters(json)
        if details.chapters.isEmpty {
            details.chapters = DescriptionChapters.parse(details.description)
        }

        // The playlist this video was opened in.
        let playlist = results[path: "playlist", "playlist"]
        if playlist.exists, let id = playlist["playlistId"].string {
            let page = ItemExtractor.extract(playlist["contents"], playlistId: id)
            let videos = page.videos
            details.playlist = PlaylistQueue(
                id: id,
                title: playlist["title"].text ?? "Playlist",
                channelName: playlist["ownerName"].text,
                videos: videos,
                currentIndex: videos.firstIndex { $0.id == videoId } ?? playlist["currentIndex"].int
            )
        }
        return details
    }

    /** Chapters from the player bar's markers (or the engagement panel's list). */
    static func chapters(_ json: JSON) -> [Chapter] {
        for map in json.findAll("markersMap") {
            for entry in map.array {
                let key = entry["key"].string ?? ""
                guard key.contains("CHAPTERS") else { continue }
                let chapters = entry[path: "value", "chapters"].array.compactMap { c -> Chapter? in
                    let r = c["chapterRenderer"]
                    guard let title = r["title"].text, let ms = r["timeRangeStartMillis"].double else { return nil }
                    return Chapter(title: title, start: ms / 1000, thumbnail: Thumbnails.best(r[path: "thumbnail", "thumbnails"]))
                }
                if !chapters.isEmpty { return chapters }
            }
        }
        // The chapter list in the description panel.
        let items = json.findAll("macroMarkersListItemRenderer")
        let chapters = items.compactMap { r -> Chapter? in
            guard let title = r["title"].text,
                  let seconds = r[path: "onTap", "watchEndpoint", "startTimeSeconds"].double ?? r["timeDescription"].text.flatMap({ Format.parseDuration($0).map(Double.init) }) else { return nil }
            return Chapter(title: title, start: seconds, thumbnail: Thumbnails.best(r[path: "thumbnail", "thumbnails"]))
        }
        var seen = Set<Double>()
        return chapters.filter { seen.insert($0.start).inserted }.sorted { $0.start < $1.start }
    }
}

/** Chapters written in a description: a line per chapter, starting at 0:00. */
public enum DescriptionChapters {
    public static func parse(_ description: String) -> [Chapter] {
        var chapters: [Chapter] = []
        for line in description.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let range = trimmed.range(of: #"^\(?\[?(\d{1,2}:)?\d{1,2}:\d{2}\]?\)?"#, options: .regularExpression) else { continue }
            let stamp = trimmed[range].trimmingCharacters(in: CharacterSet(charactersIn: "()[]"))
            guard let seconds = Format.parseDuration(stamp) else { continue }
            var title = String(trimmed[range.upperBound...])
            title = title.trimmingCharacters(in: CharacterSet(charactersIn: " -–—:|•·").union(.whitespaces))
            if title.isEmpty { title = "Chapter \(chapters.count + 1)" }
            chapters.append(Chapter(title: title, start: Double(seconds)))
        }
        // Real chapter lists start at 0:00, count at least three and go forward.
        guard chapters.count >= 3, chapters.first?.start == 0 else { return [] }
        for i in 1..<chapters.count where chapters[i].start <= chapters[i - 1].start { return [] }
        return chapters
    }
}
