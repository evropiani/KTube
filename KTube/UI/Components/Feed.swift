import Observation
import SwiftUI
import UIKit

/** A list that loads page after page: a feed, results, a channel's videos. */
@MainActor
@Observable
final class FeedModel {
    private(set) var items: [FeedItem] = []
    private(set) var continuation: String?
    private(set) var loading = false
    private(set) var loadingMore = false
    private(set) var error: String?
    private(set) var loaded = false

    @ObservationIgnored var first: () async throws -> FeedPage
    @ObservationIgnored var more: (String) async throws -> FeedPage
    /** Told about each item as its card comes on screen. */
    @ObservationIgnored var onShow: (@MainActor (FeedItem) -> Void)?
    @ObservationIgnored private var generation = 0

    init(first: @escaping () async throws -> FeedPage, more: @escaping (String) async throws -> FeedPage = { try await AppModel.shared.api.browseContinuation($0) }) {
        self.first = first
        self.more = more
    }

    func loadIfNeeded() async {
        guard !loaded, !loading else { return }
        await load()
    }

    /**
     * Loads the first page again. With [visibly], the list empties into its
     * loading cards straight away, so a refresh is seen to happen; if it
     * fails, what was there comes back.
     */
    func load(visibly: Bool = false) async {
        generation += 1
        let mine = generation
        let previous = (items: items, continuation: continuation)
        if visibly, !items.isEmpty {
            withAnimation(.easeOut(duration: 0.2)) {
                items = []
                continuation = nil
            }
        }
        loading = true
        error = nil
        do {
            let page = try await first()
            guard mine == generation else { return }
            withAnimation(visibly ? .easeOut(duration: 0.25) : nil) {
                items = Self.unique(page.items)
                continuation = page.continuation
            }
            // A first page with almost nothing in it: fetch the next straight away.
            if items.count < 6, let token = continuation, let next = try? await more(token), mine == generation {
                items = Self.unique(items + next.items)
                continuation = next.continuation
            }
        } catch {
            guard mine == generation else { return }
            if items.isEmpty, !previous.items.isEmpty {
                items = previous.items
                continuation = previous.continuation
            }
            if items.isEmpty {
                self.error = error.localizedDescription
            } else if !Self.isCancellation(error) {
                // A refresh that failed leaves the list as it was, and says so.
                AppModel.shared.messages.error("Couldn't refresh: \(error.localizedDescription)")
            }
        }
        loading = false
        loaded = true
    }

    /** The next page; false when it didn't come, and can be asked for again. */
    func loadMore() async -> Bool {
        // A refresh under way brings a new list, or this one back.
        while loading, !Task.isCancelled { try? await Task.sleep(nanoseconds: 200_000_000) }
        guard let token = continuation, !loadingMore else { return true }
        let mine = generation
        loadingMore = true
        defer { loadingMore = false }
        do {
            let page = try await more(token)
            guard mine == generation else { return true }
            items = Self.unique(items + page.items)
            continuation = page.continuation == token ? nil : page.continuation
            return true
        } catch {
            return mine != generation
        }
    }

    /** Replaces the whole list (a feed made on the phone, not paged). */
    func set(_ newItems: [FeedItem], continuation: String? = nil) {
        generation += 1
        items = Self.unique(newItems)
        self.continuation = continuation
        loading = false
        loaded = true
        error = nil
    }

    /** Empties the list for another feed. With [loading], its load is about to follow, and the list waits for that one. */
    func reset(loading: Bool = false, first: @escaping () async throws -> FeedPage) {
        generation += 1
        self.first = first
        items = []
        continuation = nil
        loaded = false
        self.loading = loading
        error = nil
    }

    private static func isCancellation(_ error: Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled
    }

    private static func unique(_ items: [FeedItem]) -> [FeedItem] {
        var seen = Set<String>()
        return items.filter { seen.insert($0.id).inserted }
    }
}

/** What a feed shows after the settings: no Shorts, no watched videos, if asked. */
@MainActor
func visibleItems(_ items: [FeedItem], settings: Settings) -> [FeedItem] {
    let library = AppModel.shared.library
    let hidden = AppModel.shared.ui.hiddenVideos
    return items.filter { item in
        switch item {
        case .short(let v):
            return !settings.hideShorts && !hidden.contains(v.id)
        case .video(let v):
            if hidden.contains(v.id) { return false }
            if settings.hideShorts, v.isShort { return false }
            if settings.hideWatched, (library.progress(v.id) ?? v.watchedFraction ?? 0) > 0.9 { return false }
            return true
        default:
            return true
        }
    }
}

/** A scrolling list of feed items: big cards for videos, a row of Shorts, rows for channels and playlists. */
struct FeedList<Header: View>: View {
    @Environment(\.theme) private var theme
    #if DEBUG
    @Environment(\.scrollProbeName) private var probeName
    #endif
    let feed: FeedModel
    var emptyTitle = "Nothing here"
    var emptyMessage = ""
    var emptyIcon = "play.rectangle"
    var compact = false
    /** Changes when the list should go back to its top (its tab tapped again). */
    var scrollToTop = 0
    @ViewBuilder var header: Header
    /** Where the list was when landscape full screen began. */
    @State private var place = PlaceKeeper()

    var body: some View {
        let shown = visibleItems(feed.items, settings: theme.settings)
        ScrollViewReader { proxy in
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                Color.clear.frame(height: 0).id("feed-top")
                header
                if feed.loading && feed.items.isEmpty {
                    LoadingCards()
                } else if let error = feed.error, feed.items.isEmpty {
                    ErrorState(message: error) { Task { await feed.load() } }
                        .padding(.top, 60)
                } else if shown.isEmpty && feed.loaded {
                    EmptyState(icon: emptyIcon, title: emptyTitle, message: emptyMessage)
                        .padding(.top, 60)
                } else {
                    FeedItems(items: shown, compact: compact, onShow: feed.onShow)
                    if let token = feed.continuation {
                        MoreRow(token: token) { await feed.loadMore() }
                    }
                }
            }
            .padding(.bottom, 24)
            .background(ScrollFinder { scroll in
                place.scroll = scroll
                PlaceKeeper.register(place)
                #if DEBUG
                if !probeName.isEmpty { ScreenshotDriver.places[probeName] = ScreenshotDriver.WeakPlace(place) }
                #endif
            })
        }
        // Pulled down: the load runs in a task of its own. SwiftUI cancels the
        // pull's own task as soon as the list redraws (the load marks it
        // loading), which cancelled YouTube's answer and left the feed as it was.
        .refreshable { await Task { await feed.load() }.value }
        .onChange(of: scrollToTop) { _, _ in
            withAnimation(.easeOut(duration: 0.3)) { proxy.scrollTo("feed-top", anchor: .top) }
        }
        }
        .task { await feed.loadIfNeeded() }
    }
}

extension FeedList where Header == EmptyView {
    init(feed: FeedModel, emptyTitle: String = "Nothing here", emptyMessage: String = "", emptyIcon: String = "play.rectangle", compact: Bool = false) {
        self.feed = feed
        self.emptyTitle = emptyTitle
        self.emptyMessage = emptyMessage
        self.emptyIcon = emptyIcon
        self.compact = compact
        self.header = EmptyView()
    }
}

/**
 * The end of a list that goes on: the next page loads as this comes into
 * view. If it doesn't come, a button asks for it again, instead of the list
 * looking as if it ended there.
 */
struct MoreRow: View {
    @Environment(\.theme) private var theme
    /** What asks for the next page; another one is another page. */
    let token: String
    /** Loads it; false when that failed. */
    let load: () async -> Bool
    @State private var failed = false

    var body: some View {
        Group {
            if failed {
                Button { failed = false } label: {
                    Label("Couldn't load more. Try again", systemImage: "arrow.clockwise")
                        .font(KFont.labelLarge)
                        .foregroundStyle(theme.colors.accent)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    // Scrolled away in the middle isn't a failure: it's asked for again when it's back.
                    .task(id: token) { if await !load(), !Task.isCancelled { failed = true } }
            }
        }
        .padding(20)
    }
}

/** The items themselves, Shorts gathered into rows of their own. */
struct FeedItems: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    let items: [FeedItem]
    var compact = false
    /** Told about each item as its card comes on screen. */
    var onShow: (@MainActor (FeedItem) -> Void)? = nil

    private enum Block: Identifiable {
        case item(FeedItem)
        case shorts([VideoItem])

        var id: String {
            switch self {
            case .item(let i): return i.id
            case .shorts(let list): return "shorts:" + (list.first?.id ?? "")
            }
        }
    }

    private var blocks: [Block] {
        var result: [Block] = []
        var shorts: [VideoItem] = []
        func flush() {
            if !shorts.isEmpty { result.append(.shorts(shorts)) }
            shorts = []
        }
        for item in items {
            if case .short(let v) = item {
                shorts.append(v)
            } else {
                flush()
                result.append(.item(item))
            }
        }
        flush()
        return result
    }

    /**
     * Cards side by side on a wide iPad screen. Never on iPhone: a big one
     * turned sideways for full screen counts as wide, and the list under the
     * video turning into a grid lost its place.
     */
    private var grid: Bool {
        #if DEBUG
        if ScreenshotDriver.keepOff { return sizeClass == .regular && !compact }
        #endif
        return sizeClass == .regular && !compact && UIDevice.current.userInterfaceIdiom != .phone
    }

    var body: some View {
        if grid {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 16, alignment: .top)], spacing: 20) {
                ForEach(items) { item in
                    Group {
                        switch item {
                        case .video(let v), .short(let v): VideoCard(video: v)
                        case .channel(let c): ChannelRow(channel: c)
                        case .playlist(let p): PlaylistRow(playlist: p)
                        }
                    }
                    .onAppear { onShow?(item) }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
        } else {
            ForEach(blocks) { block in
                Group {
                    switch block {
                    case .shorts(let list):
                        ShortsShelf(videos: list)
                    case .item(let item):
                        switch item {
                        case .video(let v), .short(let v):
                            if compact { VideoRow(video: v).padding(.horizontal, 16).padding(.vertical, 6) } else { VideoCard(video: v).padding(.bottom, 18) }
                        case .channel(let c):
                            ChannelRow(channel: c).padding(.horizontal, 16).padding(.vertical, 8)
                        case .playlist(let p):
                            PlaylistRow(playlist: p).padding(.horizontal, 16).padding(.vertical, 8)
                        }
                    }
                }
                .onAppear {
                    guard let onShow else { return }
                    switch block {
                    case .shorts(let list): list.forEach { onShow(.short($0)) }
                    case .item(let item): onShow(item)
                    }
                }
            }
        }
    }
}

// ------------------------------------------------------------- the cards --

/** A video as YouTube shows it in feeds: the picture across the screen, then the channel and title. */
struct VideoCard: View {
    @Environment(\.theme) private var theme
    @Environment(\.horizontalSizeClass) private var sizeClass
    let video: VideoItem

    var body: some View {
        let c = theme.colors
        let inset = sizeClass == .regular
        VStack(alignment: .leading, spacing: 10) {
            Thumbnail(video: video, corner: inset ? 14 : 0)
            HStack(alignment: .top, spacing: 12) {
                if !inset || video.channelAvatar != nil {
                    Avatar(url: video.channelAvatar, name: video.channelName ?? video.title, size: 36)
                        .onTapGesture { AppModel.shared.openChannel(video.channelId) }
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(video.title)
                        .font(KFont.titleSmall)
                        .foregroundStyle(c.ink)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(video.subtitle)
                        .font(KFont.bodySmall)
                        .foregroundStyle(c.ink3)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
                VideoMenu(video: video) {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(c.ink2)
                        .rotationEffect(.degrees(90))
                        .frame(width: 28, height: 32)
                        .contentShape(Rectangle())
                }
            }
            .padding(.horizontal, inset ? 0 : 14)
        }
        .contentShape(Rectangle())
        .onTapGesture { AppModel.shared.play(video, playlistId: video.playlistId) }
        .contextMenu { VideoMenuItems(video: video) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

/** A video in a list: the picture small on the left, the words beside it. */
struct VideoRow: View {
    @Environment(\.theme) private var theme
    let video: VideoItem
    var playlistId: String?
    var index: Int?
    var highlighted = false
    var trailing: AnyView?

    var body: some View {
        let c = theme.colors
        HStack(alignment: .top, spacing: 12) {
            if let index {
                Text("\(index)")
                    .font(KFont.labelSmall)
                    .foregroundStyle(highlighted ? c.accent : c.ink3)
                    .frame(width: 22)
                    .padding(.top, 30)
            }
            Thumbnail(video: video, corner: 10)
                .frame(width: 160)
            VStack(alignment: .leading, spacing: 4) {
                Text(video.title)
                    .font(KFont.labelLarge)
                    .foregroundStyle(highlighted ? c.accent : c.ink)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                Text([video.channelName, video.viewsText, video.publishedText].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(KFont.labelSmall)
                    .foregroundStyle(c.ink3)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
            if let trailing {
                trailing
            } else {
                VideoMenu(video: video) {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(c.ink2)
                        .rotationEffect(.degrees(90))
                        .frame(width: 24, height: 30)
                        .contentShape(Rectangle())
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { AppModel.shared.play(video, playlistId: playlistId ?? video.playlistId) }
        .contextMenu { VideoMenuItems(video: video) }
    }
}

/** The picture of a video, with its length, how much was watched, and a mark when downloaded. */
struct Thumbnail: View {
    @Environment(\.theme) private var theme
    let video: VideoItem
    var corner: CGFloat = 12

    var body: some View {
        let c = theme.colors
        let model = AppModel.shared
        let progress = model.library.progress(video.id) ?? video.watchedFraction
        c.glassStrong
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay { RemoteImage(url: video.thumbnailURL, pixelSize: 720) }
            .overlay(alignment: .bottomTrailing) {
                if video.isLive {
                    Badge(text: "LIVE", color: Color(argb: 0xE5322D))
                } else if video.isUpcoming {
                    Badge(text: "UPCOMING", color: .black.opacity(0.75))
                } else if let duration = video.durationText ?? video.durationSeconds.map({ Format.clock(Double($0)) }) {
                    Badge(text: duration, color: .black.opacity(0.75))
                }
            }
            .overlay(alignment: .topLeading) {
                if model.downloads.isDownloaded(video.id) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white, c.accent)
                        .padding(6)
                }
            }
            .overlay(alignment: .bottom) {
                if let progress, progress > 0.02 {
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(.white.opacity(0.35))
                            Rectangle().fill(Color(argb: 0xE5322D)).frame(width: proxy.size.width * min(1, progress))
                        }
                    }
                    .frame(height: 3)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
    }
}

struct Badge: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .bold).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(color))
            .padding(6)
    }
}

/** A round picture of a channel, or its first letter until there is one. */
struct Avatar: View {
    @Environment(\.theme) private var theme
    let url: URL?
    let name: String
    var size: CGFloat = 36

    var body: some View {
        let c = theme.colors
        Circle()
            .fill(c.sand)
            .overlay {
                Text(name.first.map { String($0).uppercased() } ?? "")
                    .font(.system(size: size * 0.42, weight: .semibold))
                    .foregroundStyle(c.accent)
            }
            .overlay { RemoteImage(url: Thumbnails.avatar(url, size: Int(size * 3)), pixelSize: Int(size * 3)).clipShape(Circle()) }
            .frame(width: size, height: size)
            .clipShape(Circle())
            .accessibilityHidden(true)
    }
}

/** A row of Shorts, side by side, as YouTube shows them in feeds. */
struct ShortsShelf: View {
    @Environment(\.theme) private var theme
    let videos: [VideoItem]

    var body: some View {
        let c = theme.colors
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "bolt.horizontal.fill").foregroundStyle(Color(argb: 0xE5322D))
                Text("Shorts").font(KFont.titleMedium).foregroundStyle(c.ink)
            }
            .padding(.horizontal, 16)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 10) {
                    ForEach(Array(videos.enumerated()), id: \.element.id) { index, video in
                        Button { AppModel.shared.openShorts(videos, start: index) } label: {
                            ZStack(alignment: .bottomLeading) {
                                c.glassStrong
                                RemoteImage(url: Thumbnails.video(video.id, quality: "oar2"), pixelSize: 540)
                                    .background(RemoteImage(url: video.thumbnailURL, pixelSize: 540))
                                LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .center, endPoint: .bottom)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(video.title)
                                        .font(KFont.labelLarge)
                                        .foregroundStyle(.white)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                    if let views = video.viewsText {
                                        Text(views).font(KFont.labelSmall).foregroundStyle(.white.opacity(0.8))
                                    }
                                }
                                .padding(10)
                            }
                            .frame(width: 160, height: 284)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(PressScaleStyle())
                        .contextMenu { VideoMenuItems(video: video) }
                    }
                }
                .padding(.horizontal, 16)
            }
        }
        .padding(.vertical, 12)
        .padding(.bottom, 10)
    }
}

struct ChannelRow: View {
    @Environment(\.theme) private var theme
    let channel: ChannelItem

    var body: some View {
        let c = theme.colors
        Button { AppModel.shared.open(.channel(channel.id)) } label: {
            HStack(spacing: 14) {
                Avatar(url: channel.avatar, name: channel.title, size: 64)
                VStack(alignment: .leading, spacing: 3) {
                    Text(channel.title).font(KFont.titleSmall).foregroundStyle(c.ink).lineLimit(1)
                    Text([channel.handle, channel.subscribersText, channel.videoCountText].compactMap { $0 }.joined(separator: " · "))
                        .font(KFont.labelSmall)
                        .foregroundStyle(c.ink3)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
                SubscribeButton(channel: channel, compact: true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct PlaylistRow: View {
    @Environment(\.theme) private var theme
    let playlist: PlaylistItem

    var body: some View {
        let c = theme.colors
        Button {
            if playlist.isMix { AppModel.shared.playPlaylist(playlist) } else { AppModel.shared.open(.playlist(playlist.id)) }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                ZStack(alignment: .bottomTrailing) {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(c.glassStrong)
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .overlay { RemoteImage(url: playlist.thumbnail ?? playlist.firstVideoId.map { Thumbnails.video($0) }, pixelSize: 480) }
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    HStack(spacing: 3) {
                        Image(systemName: playlist.isMix ? "dot.radiowaves.left.and.right" : "list.bullet")
                        if let count = playlist.videoCountText { Text(count.replacingOccurrences(of: " videos", with: "")) }
                    }
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 4).fill(.black.opacity(0.75)))
                    .padding(6)
                }
                .frame(width: 160)
                VStack(alignment: .leading, spacing: 4) {
                    Text(playlist.title).font(KFont.labelLarge).foregroundStyle(c.ink).lineLimit(2).multilineTextAlignment(.leading)
                    Text([playlist.channelName, playlist.isMix ? "Mix" : "Playlist", playlist.videoCountText].compactMap { $0 }.joined(separator: " · "))
                        .font(KFont.labelSmall)
                        .foregroundStyle(c.ink3)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button { AppModel.shared.playPlaylist(playlist) } label: { Label("Play", systemImage: "play.fill") }
            Button { AppModel.shared.playPlaylist(playlist, shuffle: true) } label: { Label("Shuffle", systemImage: "shuffle") }
            if !playlist.isMix {
                Button { AppModel.shared.library.toggleSaved(playlist) } label: {
                    AppModel.shared.library.isSaved(playlist.id)
                        ? Label("Remove from Library", systemImage: "minus.circle")
                        : Label("Save to Library", systemImage: "plus.square.on.square")
                }
            }
            Button { AppModel.shared.ui.shareItem = ShareItem(items: [Links.share(playlistId: playlist.id)]) } label: { Label("Share", systemImage: "square.and.arrow.up") }
        }
    }
}

/** Subscribe / Subscribed, on the account when signed in, on the phone otherwise. */
struct SubscribeButton: View {
    @Environment(\.theme) private var theme
    let channel: ChannelItem
    var accountState: Bool?
    var compact = false
    @State private var override: Bool?
    @State private var busy = false

    var body: some View {
        let c = theme.colors
        let model = AppModel.shared
        let subscribed = override ?? model.isSubscribed(channel.id, accountState: accountState)
        Button {
            guard !busy else { return }
            busy = true
            Task {
                let now = await model.toggleSubscription(channel, currentlySubscribed: subscribed)
                withAnimation(theme.ease) { override = now }
                busy = false
            }
        } label: {
            HStack(spacing: 5) {
                if subscribed { Image(systemName: "bell.fill").font(.system(size: 12, weight: .semibold)) }
                Text(subscribed ? "Subscribed" : "Subscribe")
            }
            .font(KFont.labelLarge)
            .foregroundStyle(subscribed ? c.ink : (c.dark ? Color.black : Color.white))
            .padding(.horizontal, compact ? 12 : 16)
            .frame(height: compact ? 32 : 36)
            .background(Capsule().fill(subscribed ? c.glassStrong : c.ink))
            .opacity(busy ? 0.6 : 1)
        }
        .buttonStyle(PressScaleStyle())
        .onChange(of: accountState) { _, _ in override = nil }
    }
}

// ------------------------------------------------------------- the menus --

/** The ⋮ menu of a video. */
struct VideoMenu<Label: View>: View {
    let video: VideoItem
    @ViewBuilder var label: Label

    var body: some View {
        Menu { VideoMenuItems(video: video) } label: { label }
    }
}

struct VideoMenuItems: View {
    let video: VideoItem

    var body: some View {
        let model = AppModel.shared
        Button { model.play(video, playlistId: video.playlistId) } label: { Label("Play", systemImage: "play.fill") }
        if model.player.video != nil, model.player.video?.id != video.id {
            Button { model.player.playNextInQueue(video) } label: { Label("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") }
            Button { model.player.addToQueue(video) } label: { Label("Add to Queue", systemImage: "text.badge.plus") }
        }
        Button { model.toggleWatchLater(video) } label: {
            model.library.isInWatchLater(video.id)
                ? Label("Remove from Watch Later", systemImage: "clock.badge.xmark")
                : Label("Save to Watch Later", systemImage: "clock")
        }
        Button { model.ui.saveToPlaylist = video } label: { Label("Save to Playlist…", systemImage: "text.badge.plus") }
        if model.downloads.isDownloaded(video.id) {
            Button { model.ui.selectDownloads() } label: { Label("Downloaded", systemImage: "checkmark.circle") }
        } else {
            Button { model.ui.downloadVideo = video } label: { Label("Download", systemImage: "arrow.down.circle") }
        }
        Button { model.share(video) } label: { Label("Share", systemImage: "square.and.arrow.up") }
        if let channel = video.channelId {
            Button { model.openChannel(channel) } label: { Label("Go to Channel", systemImage: "person.crop.square") }
        }
        if let token = video.notInterestedToken {
            Button { model.sendFeedback(token, hiding: video.id, done: "You'll see fewer videos like this.") } label: {
                Label("Not Interested", systemImage: "hand.thumbsdown")
            }
        }
        if let token = video.dontRecommendToken {
            Button { model.sendFeedback(token, hiding: video.id, done: "YouTube won't recommend this channel.") } label: {
                Label("Don't Recommend Channel", systemImage: "nosign")
            }
        }
        if model.library.progress(video.id) != nil {
            Button(role: .destructive) { model.library.removeFromHistory(video.id) } label: { Label("Remove from History", systemImage: "trash") }
        }
    }
}

// ------------------------------------------------------- states and bits --

struct LoadingCards: View {
    @Environment(\.theme) private var theme
    @State private var pulse = false

    var body: some View {
        let c = theme.colors
        VStack(alignment: .leading, spacing: 22) {
            ForEach(0..<3, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 10) {
                    Rectangle().fill(c.glassStrong).aspectRatio(16 / 9, contentMode: .fit)
                    HStack(alignment: .top, spacing: 12) {
                        Circle().fill(c.glassStrong).frame(width: 36, height: 36)
                        VStack(alignment: .leading, spacing: 6) {
                            RoundedRectangle(cornerRadius: 4).fill(c.glassStrong).frame(height: 14)
                            RoundedRectangle(cornerRadius: 4).fill(c.glassStrong).frame(width: 180, height: 12)
                        }
                    }
                    .padding(.horizontal, 14)
                }
            }
        }
        .opacity(pulse ? 0.5 : 1)
        .animation(theme.reduceMotion ? nil : .easeInOut(duration: 0.9).repeatForever(), value: pulse)
        .onAppear { pulse = true }
        .accessibilityLabel("Loading")
    }
}

struct EmptyState: View {
    @Environment(\.theme) private var theme
    let icon: String
    let title: String
    var message = ""
    var action: (title: String, run: () -> Void)?

    var body: some View {
        let c = theme.colors
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 40, weight: .regular))
                .foregroundStyle(c.ink4)
            Text(title).font(KFont.titleMedium).foregroundStyle(c.ink).multilineTextAlignment(.center)
            if !message.isEmpty {
                Text(message).font(KFont.bodyMedium).foregroundStyle(c.ink3).multilineTextAlignment(.center)
            }
            if let action {
                Button(action.title, action: action.run)
                    .font(KFont.labelLarge)
                    .foregroundStyle(c.onAccent)
                    .padding(.horizontal, 18)
                    .frame(height: 40)
                    .background(Capsule().fill(c.accent))
                    .padding(.top, 6)
            }
        }
        .padding(.horizontal, 36)
        .frame(maxWidth: .infinity)
    }
}

struct ErrorState: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        EmptyState(icon: "wifi.exclamationmark", title: "Couldn't load this", message: message, action: ("Try Again", retry))
    }
}

/** A heading over a shelf, with "See all" when there's more. */
struct SectionHeader: View {
    @Environment(\.theme) private var theme
    let title: String
    var action: (() -> Void)?

    var body: some View {
        let c = theme.colors
        HStack {
            Text(title).font(KFont.titleLarge).foregroundStyle(c.ink)
            Spacer()
            if let action {
                Button("See all", action: action)
                    .font(KFont.labelLarge)
                    .foregroundStyle(c.accent)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 18)
        .padding(.bottom, 10)
    }
}

/** A small card of a video for horizontal shelves. */
struct ShelfCard: View {
    @Environment(\.theme) private var theme
    let video: VideoItem

    var body: some View {
        let c = theme.colors
        Button { AppModel.shared.play(video) } label: {
            VStack(alignment: .leading, spacing: 6) {
                Thumbnail(video: video, corner: 10)
                Text(video.title).font(KFont.labelLarge).foregroundStyle(c.ink).lineLimit(2).multilineTextAlignment(.leading)
                Text(video.channelName ?? "").font(KFont.labelSmall).foregroundStyle(c.ink3).lineLimit(1)
            }
            .frame(width: 170, alignment: .leading)
        }
        .buttonStyle(PressScaleStyle())
        .contextMenu { VideoMenuItems(video: video) }
    }
}

/** The toast at the top of the screen. */
struct ToastView: View {
    @Environment(\.theme) private var theme
    let message: UiMessage

    var body: some View {
        let c = theme.colors
        let icon: String = {
            switch message.kind {
            case .error: return "exclamationmark.triangle.fill"
            case .warning: return "exclamationmark.circle.fill"
            case .success: return "checkmark.circle.fill"
            case .info: return "info.circle.fill"
            }
        }()
        let tint: Color = {
            switch message.kind {
            case .error: return c.danger
            case .warning: return c.warning
            case .success: return c.success
            case .info: return c.accent
            }
        }()
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(tint)
            Text(message.text)
                .font(KFont.bodyMedium)
                .foregroundStyle(c.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .kGlass(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(.horizontal, 12)
        .onTapGesture { AppModel.shared.messages.dismiss() }
        .accessibilityAddTraits(.isStaticText)
    }
}

/** The system share sheet. */
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
