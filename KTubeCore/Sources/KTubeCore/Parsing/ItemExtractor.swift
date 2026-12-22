import Foundation

/**
 * Finds the videos, Shorts, channels and playlists in any YouTube response,
 * in order, with the token for the next page.
 *
 * Rather than following one fixed layout (which YouTube changes often, and
 * differently on each page), the extractor walks the whole tree and picks out
 * every renderer it knows, old and new. Containers are walked into; known
 * items are read and not walked into; adverts and promotions are skipped, so
 * they never reach the screen.
 */
public enum ItemExtractor {
    /** Renderers that are adverts, promotions or upsells: skipped with everything inside. */
    public static let blocked: Set<String> = [
        "adSlotRenderer", "adSlotAndLayoutMetadata", "promotedSparklesWebRenderer",
        "promotedSparklesTextSearchRenderer", "searchPyvRenderer", "displayAdRenderer",
        "compactPromotedVideoRenderer", "promotedVideoRenderer", "inFeedAdLayoutRenderer",
        "statementBannerRenderer", "bannerPromoRenderer", "brandVideoShelfRenderer",
        "brandVideoSingletonRenderer", "merchandiseShelfRenderer", "ticketShelfRenderer",
        "movieOfferModuleRenderer", "adActionInterstitialRenderer", "mealbarPromoRenderer",
        "compactPromotedItemRenderer", "primetimePromoRenderer", "playerLegacyDesktopWatchAdsRenderer",
        "actionCompanionAdRenderer", "videoMastheadAdV3Renderer", "adBreakServiceRenderer",
        "playerAdsRenderer", "linearAdSequenceRenderer", "instreamVideoAdRenderer",
        "promotedSparklesCompactRenderer", "carouselAdRenderer", "textImageNoButtonLayoutRenderer",
        "backgroundPromoRenderer", "feedNudgeRenderer", "emergencyOneboxRenderer",
        "clarificationRenderer", "infoPanelContainerRenderer", "universalWatchCardRenderer",
        "productListRenderer", "shoppingCarouselRenderer", "sponsorshipsOfferRenderer",
        "youChatEntryPointViewModel", "statementBannerViewModel", "surveyTriggerRenderer",
        "engagementPanels", "frameworkUpdates", "topbar", "responseContext",
        "endScreenVideoRenderer", "endScreenPlaylistRenderer", "menu", "menuRenderer",
        "playerOverlays", "header", "microformat", "metadata", "sidebar",
        "onResponseReceivedEndpoints", "commentsEntryPointHeaderRenderer",
    ]

    public static func extract(_ json: JSON, playlistId: String? = nil) -> FeedPage {
        var state = State(playlistId: playlistId)
        walk(json, into: &state)
        return FeedPage(items: state.items, continuation: state.continuation)
    }

    private struct State {
        var playlistId: String?
        var items: [FeedItem] = []
        var seen: Set<String> = []
        var continuation: String?

        mutating func add(_ item: FeedItem?) {
            guard let item, !seen.contains(item.id) else { return }
            seen.insert(item.id)
            items.append(item)
        }
    }

    private static func walk(_ json: JSON, into state: inout State) {
        switch json {
        case .array(let list):
            for entry in list { walk(entry, into: &state) }
        case .object(let object):
            // Objects keep no order, but every list that matters is an array,
            // and its entries are objects with a single renderer each.
            for key in object.keys.sorted() {
                let value = object[key]!
                if blocked.contains(key) { continue }
                if let item = parse(key: key, value, playlistId: state.playlistId) {
                    state.add(item)
                    continue
                }
                if isItemRenderer(key) { continue }
                if key == "continuationItemRenderer" || key == "continuationItemViewModel" {
                    if let token = continuationToken(value) { state.continuation = token }
                    continue
                }
                if key == "nextContinuationData", let token = value["continuation"].string {
                    state.continuation = token
                    continue
                }
                walk(value, into: &state)
            }
        default:
            return
        }
    }

    /** Renderers read as items: when one fails to parse, nothing inside it is wanted either. */
    private static func isItemRenderer(_ key: String) -> Bool {
        itemKeys.contains(key)
    }

    private static let itemKeys: Set<String> = [
        "videoRenderer", "compactVideoRenderer", "gridVideoRenderer", "playlistVideoRenderer",
        "playlistPanelVideoRenderer", "videoWithContextRenderer", "reelItemRenderer",
        "shortsLockupViewModel", "lockupViewModel", "channelRenderer", "gridChannelRenderer",
        "playlistRenderer", "gridPlaylistRenderer", "radioRenderer", "compactRadioRenderer",
        "compactPlaylistRenderer", "movieRenderer", "compactMovieRenderer",
    ]

    /** The token in a `continuationItemRenderer`, wherever this one keeps it. */
    public static func continuationToken(_ renderer: JSON) -> String? {
        if let t = renderer[path: "continuationEndpoint", "continuationCommand", "token"].string { return t }
        if let t = renderer[path: "button", "buttonRenderer", "command", "continuationCommand", "token"].string { return t }
        if let t = renderer[path: "continuationCommand", "innertubeCommand", "continuationCommand", "token"].string { return t }
        if let t = renderer.find("continuationCommand")["token"].string { return t }
        return nil
    }

    public static func parse(key: String, _ r: JSON, playlistId: String? = nil) -> FeedItem? {
        guard let item = parseItem(key: key, r, playlistId: playlistId) else { return nil }
        // "Not interested" / "Don't recommend channel", which the menus only have signed in.
        switch item {
        case .video(var video):
            addFeedback(r, to: &video)
            return .video(video)
        case .short(var video):
            addFeedback(r, to: &video)
            return .short(video)
        default:
            return item
        }
    }

    /**
     * The feedback tokens in an item's menu. The menu items are told apart by
     * their icon, which doesn't change with the language, or else by the
     * English or German title.
     */
    static func addFeedback(_ r: JSON, to video: inout VideoItem) {
        let entries = r.findAll("menuServiceItemRenderer", limit: 20) + r.findAll("listItemViewModel", limit: 20)
        for entry in entries {
            guard let token = entry.find("feedbackEndpoint")["feedbackToken"].string else { continue }
            let icon = (entry[path: "icon", "iconType"].string ?? entry.find("clientResource")["imageName"].string ?? "").uppercased()
            let title = (entry["text"].text ?? entry[path: "title", "content"].string ?? "").lowercased()
            if icon.contains("NOT_INTERESTED") || title.contains("not interested") || title.contains("kein interesse") {
                video.notInterestedToken = token
            } else if icon == "REMOVE" || icon.contains("REMOVE_CIRCLE") || title.contains("recommend") || title.contains("nicht empfehlen") {
                video.dontRecommendToken = token
            }
        }
    }

    private static func parseItem(key: String, _ r: JSON, playlistId: String?) -> FeedItem? {
        switch key {
        case "videoRenderer", "compactVideoRenderer", "gridVideoRenderer", "playlistVideoRenderer",
             "playlistPanelVideoRenderer", "videoWithContextRenderer":
            guard var video = classicVideo(r) else { return nil }
            if key == "playlistVideoRenderer" || key == "playlistPanelVideoRenderer" {
                video.playlistId = playlistId ?? r[path: "navigationEndpoint", "watchEndpoint", "playlistId"].string
            }
            return video.isShort ? .short(video) : .video(video)
        case "reelItemRenderer":
            return reelItem(r).map(FeedItem.short)
        case "shortsLockupViewModel":
            return shortsLockup(r).map(FeedItem.short)
        case "lockupViewModel":
            return lockup(r)
        case "channelRenderer", "gridChannelRenderer":
            return channelRenderer(r).map(FeedItem.channel)
        case "playlistRenderer", "gridPlaylistRenderer", "radioRenderer", "compactRadioRenderer", "compactPlaylistRenderer":
            return playlistRenderer(r).map(FeedItem.playlist)
        default:
            return nil
        }
    }

    // ------------------------------------------------------------ videos --

    /** The older family of video renderers, which share most of their fields. */
    static func classicVideo(_ r: JSON) -> VideoItem? {
        guard let id = r["videoId"].string, !id.isEmpty else { return nil }
        // Videos that can't be played in a playlist ("[Deleted video]") have no byline.
        if r["isPlayable"].bool == false { return nil }
        let title = r["title"].text ?? r["headline"].text ?? ""
        let byline = [r["longBylineText"], r["ownerText"], r["shortBylineText"]].first { $0.exists } ?? .null
        let channelName = byline.text
        let channelId = byline[path: "runs", 0, "navigationEndpoint", "browseEndpoint", "browseId"].string
        let avatarList = r[path: "channelThumbnailSupportedRenderers", "channelThumbnailWithLinkRenderer", "thumbnail", "thumbnails"].exists
            ? r[path: "channelThumbnailSupportedRenderers", "channelThumbnailWithLinkRenderer", "thumbnail", "thumbnails"]
            : (r[path: "channelThumbnail", "thumbnails"].exists ? r[path: "channelThumbnail", "thumbnails"] : r[path: "channelThumbnail", "channelThumbnailWithLinkRenderer", "thumbnail", "thumbnails"])

        var durationText = r["lengthText"].text
        var isLive = false
        var isUpcoming = r["upcomingEventData"].exists
        var isShort = false
        var watched: Double?
        for overlay in r["thumbnailOverlays"].array {
            let status = overlay["thumbnailOverlayTimeStatusRenderer"]
            if status.exists {
                let style = status["style"].string ?? ""
                if style == "LIVE" { isLive = true }
                if style == "UPCOMING" { isUpcoming = true }
                if style == "SHORTS" { isShort = true }
                if durationText == nil, let t = status["text"].text, Format.parseDuration(t) != nil { durationText = t }
            }
            if let p = overlay[path: "thumbnailOverlayResumePlaybackRenderer", "percentDurationWatched"].double {
                watched = p / 100
            }
        }
        for badge in r["badges"].array {
            let style = badge[path: "metadataBadgeRenderer", "style"].string ?? ""
            if style.contains("LIVE") { isLive = true }
        }
        if r[path: "navigationEndpoint", "reelWatchEndpoint"].exists { isShort = true }

        var views = r["shortViewCountText"].text ?? r["viewCountText"].text
        var published = r["publishedTimeText"].text
        // Playlists put both in one line: "1.2M views • 3 years ago".
        if views == nil, published == nil, let info = r["videoInfo"].text {
            let parts = info.components(separatedBy: " • ")
            views = parts.first
            published = parts.count > 1 ? parts[1] : nil
        }
        if isLive, views == nil { views = r["viewCountText"].text }
        if views == "" { views = nil }

        let lengthSeconds = r["lengthSeconds"].int
        return VideoItem(
            id: id,
            title: title,
            channelName: channelName,
            channelId: channelId,
            channelAvatar: Thumbnails.best(avatarList),
            thumbnail: Thumbnails.best(r[path: "thumbnail", "thumbnails"]),
            durationText: durationText ?? lengthSeconds.map { Format.clock(Double($0)) },
            durationSeconds: lengthSeconds,
            viewsText: views,
            publishedText: published,
            isLive: isLive,
            isUpcoming: isUpcoming,
            isShort: isShort,
            watchedFraction: watched
        )
    }

    static func reelItem(_ r: JSON) -> VideoItem? {
        guard let id = r["videoId"].string else { return nil }
        return VideoItem(
            id: id,
            title: r["headline"].text ?? "",
            thumbnail: Thumbnails.best(r[path: "thumbnail", "thumbnails"]),
            viewsText: r["viewCountText"].text,
            isShort: true
        )
    }

    static func shortsLockup(_ r: JSON) -> VideoItem? {
        let id = r.find("reelWatchEndpoint")["videoId"].string
            ?? r["entityId"].string?.replacingOccurrences(of: "shorts-shelf-item-", with: "")
        guard let id, !id.isEmpty else { return nil }
        let title = r[path: "overlayMetadata", "primaryText", "content"].string
            ?? r["accessibilityText"].string?.components(separatedBy: ",").first ?? ""
        let thumb = r[path: "thumbnail", "sources"].exists
            ? r[path: "thumbnail", "sources"]
            : r.find("thumbnailViewModel")[path: "image", "sources"]
        return VideoItem(
            id: id,
            title: title,
            thumbnail: Thumbnails.best(thumb),
            viewsText: r[path: "overlayMetadata", "secondaryText", "content"].string,
            isShort: true
        )
    }

    // ----------------------------------------------------------- lockups --

    /** The newer `lockupViewModel`, used for videos, playlists, mixes and more. */
    static func lockup(_ r: JSON) -> FeedItem? {
        guard let id = r["contentId"].string, !id.isEmpty else { return nil }
        let type = r["contentType"].string ?? ""
        let meta = r[path: "metadata", "lockupMetadataViewModel"]
        let title = meta["title"].text ?? ""

        let image = r["contentImage"]
        let thumbSources: JSON = {
            if image["thumbnailViewModel"].exists { return image[path: "thumbnailViewModel", "image", "sources"] }
            if image["collectionThumbnailViewModel"].exists {
                return image[path: "collectionThumbnailViewModel", "primaryThumbnail", "thumbnailViewModel", "image", "sources"]
            }
            return image.find("image")["sources"]
        }()
        let badges = image.findAll("thumbnailBadgeViewModel")
        let badgeTexts = badges.compactMap { $0["text"].string }
        let live = badges.contains { ($0["badgeStyle"].string ?? "").contains("LIVE") } || badgeTexts.contains("LIVE")
        let upcoming = badgeTexts.contains { $0.uppercased() == "UPCOMING" }
        let duration = badgeTexts.first { Format.parseDuration($0) != nil }
        let watched = image.find("thumbnailOverlayProgressBarViewModel")["startPercent"].double.map { $0 / 100 }

        // Avatar and channel id, from the round picture beside the title.
        let avatarModel = meta[path: "image", "decoratedAvatarViewModel"]
        let avatar = Thumbnails.best(avatarModel.find("avatarViewModel")[path: "image", "sources"])
        var channelId = avatarModel.find("browseEndpoint")["browseId"].string

        // The lines under the title: a channel, then views and age (or a count of videos).
        var channelName: String?
        var views: String?
        var published: String?
        var countText: String?
        var linkedName = false
        let rows = meta[path: "metadata", "contentMetadataViewModel", "metadataRows"].array
        for row in rows {
            for part in row["metadataParts"].array {
                guard let text = part["text"].text?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { continue }
                // A part that opens a channel is its name, whatever words are in it.
                let link = part.find("browseEndpoint")["browseId"].string.flatMap { $0.hasPrefix("UC") ? $0 : nil }
                switch link != nil ? .name : MetadataPart(text, label: part["accessibilityLabel"].string) {
                case .views: views = text.lowercased().contains("view") || text.lowercased().contains("watching") ? text : text + " views"
                case .date: published = text
                case .count: countText = text
                case .other: break
                case .name:
                    if channelName == nil || (link != nil && !linkedName) {
                        channelName = text
                        linkedName = link != nil
                        if channelId == nil { channelId = link }
                    }
                }
            }
        }
        if channelId?.hasPrefix("UC") == false { channelId = nil }

        if type.contains("PLAYLIST") || type.contains("ALBUM") || type.contains("PODCAST") || type.contains("MIX") {
            let firstVideo = r.find("watchEndpoint")["videoId"].string
            return .playlist(PlaylistItem(
                id: id,
                title: title,
                thumbnail: Thumbnails.best(thumbSources),
                channelName: channelName,
                channelId: channelId,
                videoCountText: countText ?? badgeTexts.first { $0.lowercased().contains("video") || $0.lowercased().contains("episode") } ?? (id.hasPrefix("RD") ? "Mix" : nil),
                firstVideoId: firstVideo
            ))
        }
        if type.contains("CHANNEL") {
            return .channel(ChannelItem(id: id, title: title, avatar: avatar ?? Thumbnails.best(thumbSources)))
        }
        guard type.isEmpty || type.contains("VIDEO") || type.contains("SHORT") else { return nil }
        let isShort = type.contains("SHORT") || r.find("reelWatchEndpoint").exists
        let video = VideoItem(
            id: id,
            title: title,
            channelName: channelName,
            channelId: channelId,
            channelAvatar: avatar,
            thumbnail: Thumbnails.best(thumbSources),
            durationText: duration,
            viewsText: views,
            publishedText: published,
            isLive: live,
            isUpcoming: upcoming,
            isShort: isShort,
            watchedFraction: watched
        )
        return isShort ? .short(video) : .video(video)
    }

    // ---------------------------------------------- channels, playlists --

    static func channelRenderer(_ r: JSON) -> ChannelItem? {
        guard let id = r["channelId"].string else { return nil }
        // Search results put the handle where the subscribers were, and the
        // subscribers where the video count was; read whichever is which.
        let texts = [r["subscriberCountText"].text, r["videoCountText"].text].compactMap { $0 }
        let handle = texts.first { $0.hasPrefix("@") }
        let subscribers = texts.first { $0.lowercased().contains("subscriber") }
        let videos = texts.first { $0.lowercased().contains("video") }
        return ChannelItem(
            id: id,
            title: r["title"].text ?? "",
            avatar: Thumbnails.best(r[path: "thumbnail", "thumbnails"]),
            handle: handle,
            subscribersText: subscribers,
            videoCountText: videos
        )
    }

    static func playlistRenderer(_ r: JSON) -> PlaylistItem? {
        guard let id = r["playlistId"].string else { return nil }
        let thumbs: JSON = r[path: "thumbnail", "thumbnails"].exists
            ? r[path: "thumbnail", "thumbnails"]
            : (r[path: "thumbnails", 0, "thumbnails"].exists ? r[path: "thumbnails", 0, "thumbnails"] : r.find("thumbnails"))
        let count = r["videoCountText"].text ?? r["videoCount"].string.map { "\($0) videos" } ?? r["videoCountShortText"].text
        let byline = [r["longBylineText"], r["shortBylineText"]].first { $0.exists } ?? .null
        return PlaylistItem(
            id: id,
            title: r["title"].text ?? "",
            thumbnail: Thumbnails.best(thumbs),
            channelName: byline.text,
            channelId: byline[path: "runs", 0, "navigationEndpoint", "browseEndpoint", "browseId"].string,
            videoCountText: count,
            firstVideoId: r[path: "navigationEndpoint", "watchEndpoint", "videoId"].string
        )
    }

    // ------------------------------------------------------------- chips --

    /** The filter chips over a feed ("All", "Music", "Live"…), with each one's token. */
    public static func chips(_ json: JSON) -> [(title: String, token: String?)] {
        json.findAll("chipCloudChipRenderer").compactMap { chip in
            guard let title = chip["text"].text else { return nil }
            let token = chip[path: "navigationEndpoint", "continuationCommand", "token"].string
            return (title, token)
        }
    }
}

/**
 * What a small part under a title says. YouTube doesn't mark them, so numbers
 * and the exact ways it writes dates and counts tell; anything else is a name,
 * also one with "view" or "video" in it.
 */
enum MetadataPart: Equatable {
    case views, date, count, name, other

    /** [label]: what VoiceOver reads for it, where "1.2M" is "1.2 million views". */
    init(_ text: String, label: String? = nil) {
        let lower = text.lowercased().trimmingCharacters(in: .whitespaces)
        func matches(_ pattern: String, _ value: String) -> Bool {
            value.range(of: pattern, options: .regularExpression) != nil
        }
        if matches(#"^(no|[\d.,]+\s*(k|m|b|thousand|million|billion)?)\s+(views?|watching|waiting)( now)?$"#, lower) {
            self = .views
        } else if matches(#"^[\d.,]+\s*[kmb]?$"#, lower), let label, matches(#"\b(views?|watching)\b"#, label.lowercased()) {
            self = .views
        } else if matches(#"\b\d+\s+(second|minute|hour|day|week|month|year)s? ago$"#, lower) || ["today", "yesterday", "just now"].contains(lower)
                    || matches(#"^(updated|streamed|premiered) (\d|today|yesterday|just now|on )"#, lower)
                    || matches(#"^(premieres|scheduled for) "#, lower) {
            self = .date
        } else if matches(#"^(no|[\d.,]+\s*[kmb]?)\s+(videos?|episodes?|lessons?|songs?|shorts?)$"#, lower) {
            self = .count
        } else if ["•", "·", "playlist", "podcast", "course", "album", "mix", "view full playlist", "view full podcast", "view full course", "view all episodes"].contains(lower) {
            self = .other
        } else {
            self = .name
        }
    }
}
