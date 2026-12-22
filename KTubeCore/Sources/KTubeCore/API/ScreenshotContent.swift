import Foundation

/**
 * For CI's simulator screenshots only (Debug builds). With KTUBE_ONLY set in
 * the environment (channel names, separated by "|"), every list keeps only
 * videos from those channels, comments are left out, and Home shows a search
 * for KTUBE_HOME instead of YouTube's own picks, so the pictures show nothing
 * but freely licensed videos (Blender Studio's films, Creative Commons
 * Attribution). Without it, always outside CI, nothing changes.
 */
public enum ScreenshotContent {
    public static let channels: [String]? = {
        #if DEBUG
        guard let raw = ProcessInfo.processInfo.environment["KTUBE_ONLY"], !raw.isEmpty else { return nil }
        let names = raw.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
        return names.isEmpty ? nil : names
        #else
        return nil
        #endif
    }()

    /**
     * Words a title must have (KTUBE_TITLES, separated by "|"), so a channel's
     * other uploads (which may not share its films' licence) stay out.
     */
    public static let titleWords: [String]? = {
        #if DEBUG
        guard let raw = ProcessInfo.processInfo.environment["KTUBE_TITLES"], !raw.isEmpty else { return nil }
        let words = raw.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
        return words.isEmpty ? nil : words
        #else
        return nil
        #endif
    }()

    /** While the list is set, a video that can't play shows its poster instead of the error. */
    public static var isActive: Bool { channels != nil }

    /** What Home searches for while the list is set. */
    public static var homeQuery: String? {
        guard channels != nil else { return nil }
        return ProcessInfo.processInfo.environment["KTUBE_HOME"] ?? channels?.first
    }

    static func allows(channel name: String?) -> Bool {
        guard let channels else { return true }
        guard let name = name?.lowercased() else { return false }
        return channels.contains(name)
    }

    static func allows(title: String) -> Bool {
        guard let titleWords else { return true }
        let title = title.lowercased()
        return titleWords.contains { title.contains($0) }
    }

    static func allows(_ item: FeedItem) -> Bool {
        switch item {
        case .video(let video), .short(let video): return allows(channel: video.channelName) && allows(title: video.title)
        case .channel(let channel): return allows(channel: channel.title)
        case .playlist(let playlist): return allows(channel: playlist.channelName) && allows(title: playlist.title)
        }
    }

    static func filter(_ page: FeedPage) -> FeedPage {
        guard channels != nil else { return page }
        var page = page
        page.items = page.items.filter(allows)
        return page
    }

    static func filter(_ details: VideoDetails) -> VideoDetails {
        guard channels != nil else { return details }
        var details = details
        details.related = details.related.filter(allows)
        details.commentsToken = nil
        details.commentsCountText = nil
        // A premiere's chat replay is other people's messages.
        details.liveChatToken = nil
        details.liveChatIsReplay = false
        details.liveChatNotice = nil
        return details
    }
}
