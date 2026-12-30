import Foundation
import Network
import Observation
import SwiftUI

enum MainTab: String, CaseIterable, Hashable {
    case home, shorts, library, downloads, search

    static let bar: [MainTab] = [.home, .shorts, .library, .downloads]

    var label: String {
        switch self {
        case .home: return "Home"
        case .shorts: return "Shorts"
        case .library: return "You"
        case .downloads: return "Downloads"
        case .search: return "Search"
        }
    }

    var icon: String {
        switch self {
        case .home: return "house.fill"
        case .shorts: return "play.rectangle.on.rectangle.fill"
        case .library: return "person.crop.circle.fill"
        case .downloads: return "arrow.down.circle.fill"
        case .search: return "magnifyingglass"
        }
    }
}

enum Route: Hashable {
    case channel(String)
    case playlist(String)
    case history
    case watchLater
    case accountPlaylists
    case accountHistory
    case localSubscriptions
    case subscriptions
    /** The subscriptions page, on one of the channel groups. */
    case channelGroup(String)
    case settings
    case settingsPage(SettingsPage)
    case notifications
    case hashtag(String)
}

enum SettingsPage: String, Hashable, CaseIterable {
    case account, appearance, playback, sponsorBlock, content, downloads, privacy, about
}

/** What's on screen: the tab, each tab's pages, the sheets. */
@MainActor
@Observable
final class UIState {
    var tab: MainTab = .home
    var previousTab: MainTab = .home
    var paths: [MainTab: [Route]] = [:]
    var searchQuery = ""
    var submittedQuery = ""
    var showLogin = false
    var commentsOpen = false
    var descriptionOpen = false
    /** What's new: once on the first start after an update, and from Settings → About. */
    var whatsNewOpen = false
    var downloadVideo: VideoItem?
    var clipOpen = false
    var playerSettingsOpen = false
    /** The video's info cards. */
    var cardsOpen = false
    /** "Link with TV code". */
    var tvLinkOpen = false
    /** The account's channels, to act as another. */
    var switchChannelOpen = false
    /** Searching by voice. */
    var voiceSearchOpen = false
    var shareItem: ShareItem?
    /** The Shorts player opened from a feed, over everything. */
    var shortsViewer: ShortsLaunch?
    var shortsComments: CommentsTarget?
    /** A Short's menu, description, sound or report page. */
    var shortsSheet: ShortsSheet?
    /** The "Save to playlist" sheet, for a video or a Short. */
    var saveToPlaylist: VideoItem?
    /** Videos taken out of the feeds with "Not interested" (this run of the app). */
    var hiddenVideos: Set<String> = []
    /** Where the tab bar (and what rides above it) begins, from the top of the screen. */
    var barTop: CGFloat?

    /** Shorts fill the screen: the Shorts tab's own page, or the viewer. */
    var onShorts: Bool { (tab == .shorts && path(for: .shorts).isEmpty) || shortsViewer != nil }

    func path(for tab: MainTab) -> [Route] { paths[tab] ?? [] }
    func setPath(_ path: [Route], for tab: MainTab) { paths[tab] = path }

    func push(_ route: Route) {
        var p = path(for: tab)
        p.append(route)
        paths[tab] = p
    }

    /** Back one page in the tab on screen. */
    func goBack() {
        var p = path(for: tab)
        guard !p.isEmpty else { return }
        p.removeLast()
        paths[tab] = p
    }

    func selectDownloads() { select(.downloads) }

    /** How often each tab was tapped while already on its start page: Home and Shorts refresh. */
    private(set) var tabTaps: [MainTab: Int] = [:]

    func select(_ newTab: MainTab) {
        if newTab == tab {
            // Tapping the tab you're on goes back to its start; on its start, it refreshes.
            if path(for: newTab).isEmpty {
                tabTaps[newTab, default: 0] += 1
            } else {
                paths[newTab] = []
            }
        } else {
            if tab != .search { previousTab = tab }
            tab = newTab
        }
    }
}

struct ShareItem: Identifiable {
    let id = UUID()
    let items: [Any]
}

/** The app's object graph, built once. */
@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    let settings = SettingsStore()
    let messages = UiMessages()
    let ui = UIState()
    let library = LibraryStore()
    let api: InnerTube
    @ObservationIgnored private(set) lazy var account = AccountStore(model: self)
    @ObservationIgnored private(set) lazy var downloads = DownloadManager(model: self)
    @ObservationIgnored private(set) lazy var player = PlayerModel(model: self)
    @ObservationIgnored private(set) lazy var clips = ClipExporter(model: self)
    /** Sends what's watched to the account's YouTube history, when that's turned on. */
    @ObservationIgnored private(set) lazy var youtubeHistory = YouTubeHistory(model: self)
    /** The Shorts tab's feed and player. */
    @ObservationIgnored private(set) lazy var shorts = ShortsModel()
    /** The Shorts viewer's own feed while it's open. */
    @ObservationIgnored weak var viewerShorts: ShortsModel?

    /** When a link last opened KTube on something of its own. */
    @ObservationIgnored var linkOpened = Date.distantPast

    /** True on mobile data or a hotspot, where streams are kept smaller. */
    private(set) var metered = false
    private let monitor = NWPathMonitor()

    private init() {
        var session = WebSession()
        session.gl = UserDefaults.standard.string(forKey: "ktube.region") ?? Locale.current.region?.identifier ?? "US"
        api = InnerTube(session: session)
        _ = (account, downloads, player, clips)
        monitor.pathUpdateHandler = { [weak self] path in
            let expensive = path.isExpensive || path.isConstrained
            Task { @MainActor in self?.metered = expensive }
        }
        monitor.start(queue: DispatchQueue(label: "ktube.network"))
        Task { await api.updateRegion(gl: settings.settings.region) }
        let restricted = settings.settings.restrictedMode
        Task { await api.setRestrictedMode(restricted) }
        account.restore()
    }

    func setRestrictedMode(_ on: Bool) {
        settings.update { $0.restrictedMode = on }
        Task { await api.setRestrictedMode(on) }
    }

    func setRegion(_ code: String) {
        settings.update { $0.region = code }
        Task { await api.updateRegion(gl: code) }
    }

    // --------------------------------------------------------- navigation --

    func open(_ route: Route) {
        if player.presentation == .expanded { player.minimize() }
        // A page opened from the Shorts viewer (a hashtag, a channel) shows in place of it.
        if ui.shortsViewer != nil { ui.shortsViewer = nil }
        ui.push(route)
    }

    /** "Not interested" and the like: tells YouTube, and the video leaves the feeds. */
    func sendFeedback(_ token: String, hiding id: String, done: String) {
        Task {
            do {
                try await api.feedback(token)
                ui.hiddenVideos.insert(id)
                messages.show(done)
            } catch {
                messages.error(error.localizedDescription)
            }
        }
    }

    func openChannel(_ id: String?) {
        guard let id, !id.isEmpty else { return }
        open(.channel(id))
    }

    func play(_ video: VideoItem, playlistId: String? = nil, startAt: Double? = nil) {
        // A Short opens in the Shorts player, as in YouTube.
        if video.isShort, playlistId == nil {
            openShorts([video], start: 0)
            return
        }
        // The video in the player already only opens its page; it doesn't start again.
        switch player.tap(on: video.id, playlistId: playlistId, startAt: startAt) {
        case .play: player.play(video, playlistId: playlistId, startAt: startAt)
        case .open: player.reopen()
        case .openInPlaylist(let id): player.reopen(playlistId: id)
        }
    }

    /** Opens the Shorts player at [start] in [videos], going on with YouTube's Shorts after them. */
    func openShorts(_ videos: [VideoItem], start: Int) {
        guard !videos.isEmpty else { return }
        if player.presentation == .expanded { player.minimize() }
        player.pause()
        ui.shortsViewer = ShortsLaunch(videos: videos, start: min(max(0, start), videos.count - 1))
    }

    func playPlaylist(_ playlist: PlaylistItem, shuffle: Bool = false) {
        if let first = playlist.firstVideoId {
            player.play(VideoItem(id: first, title: playlist.title, channelName: playlist.channelName), playlistId: playlist.id, shuffle: shuffle)
        } else {
            Task {
                do {
                    let page = try await api.playlist(playlist.id)
                    var videos = page.feed.videos
                    if shuffle { videos.shuffle() }
                    guard let first = videos.first else { return }
                    player.play(first, playlistId: playlist.id, shuffle: shuffle)
                } catch {
                    messages.error(error.localizedDescription)
                }
            }
        }
    }

    /** Opens a link: a video plays, a channel or playlist opens, anything else is searched. */
    func handle(link: String) -> Bool {
        guard let target = Links.parse(link) else { return false }
        switch target {
        case .video(let id, let start, let list):
            if link.contains("/shorts/") {
                openShorts([VideoItem(id: id, title: "", thumbnail: ShortsParser.frame(id), isShort: true)], start: 0)
            } else {
                play(VideoItem(id: id, title: ""), playlistId: list, startAt: start.map(Double.init))
            }
        case .playlist(let id):
            open(.playlist(id))
        case .channel(let id):
            open(.channel(id))
        case .search(let q):
            if player.presentation == .expanded { player.minimize() }
            if ui.shortsViewer != nil { ui.shortsViewer = nil }
            ui.select(.search)
            ui.searchQuery = q
            ui.submittedQuery = q
        case .hashtag(let tag):
            open(.hashtag(tag))
        case .unresolved(let url):
            Task {
                switch try? await api.resolve(url) {
                case .channel(let id)?: open(.channel(id))
                case .playlist(let id)?: open(.playlist(id))
                case .video(let id, let start)?: play(VideoItem(id: id, title: ""), startAt: start.map(Double.init))
                case nil: messages.error("KTube couldn't open that link.")
                }
            }
        }
        return true
    }

    /** Runs the search typed in the bar; a pasted link opens what it points at instead. */
    func submitSearch(_ text: String? = nil) {
        let q = (text ?? ui.searchQuery).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        if text != nil { ui.searchQuery = q }
        if (q.contains("youtu") || q.contains("://")) && !q.contains(" "), handle(link: q) {
            return
        }
        library.recordSearch(q)
        ui.submittedQuery = q
    }

    func share(_ video: VideoItem, at seconds: Int? = nil) {
        ui.shareItem = ShareItem(items: [Links.share(videoId: video.id, at: seconds)])
    }

    // ------------------------------------------------------ subscriptions --

    /** Subscribed, on the account when signed in, on the phone otherwise. */
    func isSubscribed(_ channelId: String, accountState: Bool? = nil) -> Bool {
        if account.isSignedIn, let accountState { return accountState }
        if account.isSignedIn { return account.subscribedIds.contains(channelId) }
        return library.isSubscribed(channelId)
    }

    func toggleSubscription(_ channel: ChannelItem, currentlySubscribed: Bool) async -> Bool {
        if account.isSignedIn {
            do {
                if currentlySubscribed {
                    try await api.unsubscribe(channel.id)
                    account.subscribedIds.remove(channel.id)
                } else {
                    try await api.subscribe(channel.id)
                    account.noteSubscribed(channel)
                }
                Haptics.success()
                return !currentlySubscribed
            } catch {
                messages.error(error.localizedDescription)
                return currentlySubscribed
            }
        }
        library.toggleSubscription(channel)
        Haptics.success()
        return library.isSubscribed(channel.id)
    }

    /** The channels subscribed to: the account's when signed in, the phone's otherwise. */
    var subscriptions: [ChannelItem] {
        account.isSignedIn ? account.subscribedChannels : library.subscriptions
    }

    /**
     * A group's channels, by name. Only those subscribed to now: one you
     * unsubscribe from leaves the group's feed, and is back in it when you
     * subscribe again. Until YouTube has said what the account subscribes to,
     * all of them.
     */
    func channels(in group: ChannelGroup) -> [ChannelItem] {
        let known = Dictionary(subscriptions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let unknown = account.isSignedIn && !account.subscriptionsLoaded
        return group.channels
            .filter { unknown || isSubscribed($0.id) }
            .map { known[$0.id] ?? $0 }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    // --------------------------------------------------------- watch later --

    func toggleWatchLater(_ video: VideoItem) {
        let adding = !library.isInWatchLater(video.id)
        library.toggleWatchLater(video)
        messages.show(adding ? "Saved to Watch Later" : "Removed from Watch Later", .success)
        if account.isSignedIn {
            Task {
                if adding { try? await api.addToWatchLater(video.id) } else { try? await api.removeFromWatchLater(video.id) }
            }
        }
    }
}
