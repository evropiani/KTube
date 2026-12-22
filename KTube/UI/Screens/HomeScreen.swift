import Observation
import SwiftUI
import UIKit

/** Feeds made on the phone, for people who don't sign in. */
@MainActor
enum LocalFeeds {
    /** The newest uploads of [channels], from their public feeds, newest first. */
    static func uploads(_ channels: [ChannelItem], days: Int = 30) async -> [ChannelFeed.Entry] {
        let api = AppModel.shared.api
        let cutoff = Date().addingTimeInterval(-Double(days) * 86400)
        return await withTaskGroup(of: [ChannelFeed.Entry].self) { group in
            for channel in channels.prefix(80) {
                group.addTask {
                    guard let data = try? await api.get(ChannelFeed.url(channelId: channel.id)) else { return [] }
                    return ChannelFeed.parse(String(decoding: data, as: UTF8.self)).map { entry in
                        var e = entry
                        if e.video.channelAvatar == nil { e.video.channelAvatar = channel.avatar }
                        return e
                    }
                }
            }
            var all: [ChannelFeed.Entry] = []
            for await list in group { all += list }
            return all.filter { $0.published > cutoff && !$0.video.isShort }.sorted { $0.published > $1.published }
        }
    }

    /** Videos like the ones watched lately, mixed with new uploads from followed channels. */
    static func recommendations() async -> [VideoItem] {
        let model = AppModel.shared
        let api = model.api
        // The last two watched always count; six more come from the 25 before, picked
        // afresh each time, so a refresh brings other videos up.
        let history = model.library.history.map(\.video.id)
        let recent = Array(history.prefix(2)) + Array(history.dropFirst(2).prefix(25).shuffled().prefix(6))
        let watched = Set(model.library.history.map(\.video.id))
        let subscriptions = model.library.subscriptions
        async let relatedLists: [[VideoItem]] = withTaskGroup(of: (Int, [VideoItem]).self) { group in
            for (index, id) in recent.enumerated() {
                group.addTask {
                    guard let details = try? await api.next(videoId: id) else { return (index, []) }
                    return (index, details.related.compactMap { item -> VideoItem? in
                        if case .video(let v) = item, !v.isLive { return v }
                        return nil
                    })
                }
            }
            var lists: [(Int, [VideoItem])] = []
            for await pair in group { lists.append(pair) }
            return lists.sorted { $0.0 < $1.0 }.map(\.1)
        }
        async let fresh = uploads(subscriptions, days: 14)
        let related = await relatedLists
        let newUploads = await fresh.map(\.video)
        // Each list starts a little further in each time, and the lists take turns in a new order.
        let shuffled = related.map { list in Array(list.dropFirst(list.count > 8 ? Int.random(in: 0...3) : 0)) }.shuffled()
        return LocalRecommendations.mix([newUploads] + shuffled, watched: watched, limit: 120)
    }
}

/**
 * What Home has put on screen lately, kept for three days, across launches.
 * A refresh leaves these out, so it brings videos not seen yet instead of
 * the same ones again further down.
 */
@MainActor
final class HomeSeen {
    static let shared = HomeSeen()
    private static let key = "ktube.home.seen"
    private static let keep: TimeInterval = 3 * 86400
    private static let limit = 4000

    private var seen: [String: Date] = [:]
    private var saveTask: Task<Void, Never>?

    private init() {
        let stored = UserDefaults.standard.dictionary(forKey: Self.key) as? [String: Double] ?? [:]
        let cutoff = Date().addingTimeInterval(-Self.keep)
        for (id, time) in stored {
            let date = Date(timeIntervalSince1970: time)
            if date > cutoff { seen[id] = date }
        }
    }

    func contains(_ item: FeedItem) -> Bool {
        seen[Self.key(item)] != nil
    }

    func mark(_ item: FeedItem) {
        let key = Self.key(item)
        guard seen[key] == nil else { return }
        seen[key] = Date()
        scheduleSave()
    }

    /** A video counts once, whether it came as a card or a Short. */
    private static func key(_ item: FeedItem) -> String {
        item.video?.id ?? item.id
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            self?.save()
        }
    }

    private func save() {
        let cutoff = Date().addingTimeInterval(-Self.keep)
        var kept = seen.filter { $0.value > cutoff }
        if kept.count > Self.limit {
            kept = Dictionary(uniqueKeysWithValues: kept.sorted { $0.value > $1.value }.prefix(Self.limit).map { ($0.key, $0.value) })
        }
        seen = kept
        UserDefaults.standard.set(kept.mapValues { $0.timeIntervalSince1970 }, forKey: Self.key)
    }
}

/** Home: YouTube's own recommendations when signed in; made on the phone otherwise. */
@MainActor
@Observable
final class HomeModel {
    struct Chip: Hashable {
        var title: String
        var token: String?
    }

    static let topics = ["Popular", "Music", "Gaming", "News", "Sports", "Podcasts", "Science", "Comedy", "Cooking"]

    let feed = FeedModel(first: { FeedPage() })
    private(set) var chips: [Chip] = []
    var selected: String?
    @ObservationIgnored private var configuredFor: Bool?
    private var seen: HomeSeen { HomeSeen.shared }

    init() {
        feed.onShow = { item in HomeSeen.shared.mark(item) }
    }

    /**
     * A paged feed with what Home showed before left out. When too little is
     * left, the pages after it are fetched too (YouTube's feeds go on a long
     * way), until there's enough new to fill the screen. If YouTube has
     * nothing new at all, the page is shown as it is, and Home says so.
     */
    private func unseen(_ page: FeedPage, more: (String) async throws -> FeedPage, minimum: Int = 8, maxPages: Int = 5, announce: Bool = true) async -> FeedPage {
        var result = page
        result.items = page.items.filter { !seen.contains($0) }
        var token = page.continuation
        var pages = 0
        while result.items.filter({ if case .short = $0 { return false } else { return true } }).count < minimum, let current = token, pages < maxPages {
            pages += 1
            guard let next = try? await more(current) else { break }
            let known = Set(result.items.map(\.id))
            result.items += next.items.filter { !seen.contains($0) && !known.contains($0.id) }
            token = next.continuation == current ? nil : next.continuation
        }
        result.continuation = token
        if result.items.isEmpty {
            if announce, !page.items.isEmpty {
                AppModel.shared.messages.show("Nothing new from YouTube yet. These are ones you've seen.")
            }
            return page
        }
        return result
    }

    /** The next page of a paged feed, with what Home showed before (or shows now) left out. */
    private func unseenMore(_ token: String, more: @escaping (String) async throws -> FeedPage) async throws -> FeedPage {
        let page = try await more(token)
        let listed = Set(feed.items.map(\.id))
        var result = page
        result.items = page.items.filter { !seen.contains($0) && !listed.contains($0.id) }
        // Keep going while a page brings nothing new, so the list never stalls on a spinner.
        var pages = 0
        while result.items.count < 4, let current = result.continuation, pages < 5 {
            pages += 1
            let next = try await more(current)
            let known = listed.union(result.items.map(\.id))
            result.items += next.items.filter { !seen.contains($0) && !known.contains($0.id) }
            result.continuation = next.continuation == current ? nil : next.continuation
        }
        if result.items.isEmpty { result.continuation = nil }
        return result
    }

    /** A feed made in one piece (For You, topic searches): what Home showed before goes to the end. */
    private func unseenFirst(_ page: FeedPage, shuffle: Bool) -> FeedPage {
        var fresh: [FeedItem] = []
        var old: [FeedItem] = []
        for item in page.items {
            if seen.contains(item) { old.append(item) } else { fresh.append(item) }
        }
        if shuffle { fresh.shuffle() }
        var result = page
        result.items = fresh + old
        return result
    }

    /** Loads the chip on show again, with only videos Home hasn't shown yet. */
    func refresh() async {
        await feed.load(visibly: true)
    }

    /** YouTube's own paged feeds (signed-in Home and its chips), with what was seen left out. */
    private func usePaged(_ first: @escaping () async throws -> FeedPage) {
        let more: (String) async throws -> FeedPage = { try await AppModel.shared.api.browseContinuation($0) }
        feed.reset { [weak self] in
            let page = try await first()
            guard let self else { return page }
            return await self.unseen(page, more: more)
        }
        feed.more = { [weak self] token in
            guard let self else { return try await more(token) }
            return try await self.unseenMore(token, more: more)
        }
    }

    func configure(signedIn: Bool, force: Bool = false) async {
        guard force || configuredFor != signedIn else { return }
        configuredFor = signedIn
        selected = nil
        if signedIn {
            usePaged { [weak self] in
                let result = try await AppModel.shared.api.home()
                self?.chips = result.chips.map { Chip(title: $0.title, token: $0.token) }
                if self?.selected == nil { self?.selected = self?.chips.first?.title }
                return result.page
            }
        } else {
            let library = AppModel.shared.library
            let hasHistory = !library.history.isEmpty || !library.subscriptions.isEmpty
            chips = (hasHistory ? [Chip(title: "For You")] : []) + Self.topics.map { Chip(title: $0) }
            select(chips.first?.title ?? "Popular", load: false)
        }
        await feed.load()
    }

    func select(_ title: String, load: Bool = true) {
        selected = title
        let chip = chips.first { $0.title == title }
        if let token = chip?.token {
            usePaged { try await AppModel.shared.api.browseContinuation(token) }
        } else if title == "For You" {
            feed.reset { [weak self] in
                let videos = await LocalFeeds.recommendations()
                let page = FeedPage(items: videos.map { .video($0) })
                return self?.unseenFirst(page, shuffle: true) ?? page
            }
        } else if chip?.token == nil, configuredFor == true, title == chips.first?.title {
            usePaged { try await AppModel.shared.api.home().page }
        } else {
            var query = title == "Popular" ? "trending" : title
            var filter = SearchFilter(sort: title == "Popular" ? .viewCount : .relevance, kind: .video, uploadDate: title == "Popular" ? .week : .month)
            // CI's screenshots: freely licensed videos only (see ScreenshotContent).
            if let screenshotQuery = ScreenshotContent.homeQuery {
                query = screenshotQuery
                filter = SearchFilter(kind: .video)
            }
            feed.reset { [weak self] in
                // Two pages, so a refresh has more to choose from.
                var page = try await AppModel.shared.api.search(query, filter: filter)
                if let token = page.continuation, let next = try? await AppModel.shared.api.searchContinuation(token) {
                    page.items += next.items
                    page.continuation = next.continuation
                }
                return self?.unseenFirst(page, shuffle: true) ?? page
            }
            feed.more = { try await AppModel.shared.api.searchContinuation($0) }
        }
        if load { Task { await feed.load() } }
    }
}

struct HomeScreen: View {
    @Environment(\.theme) private var theme
    @State private var home = HomeModel()

    var body: some View {
        let model = AppModel.shared
        let signedIn = model.account.isSignedIn
        FeedList(
            feed: home.feed,
            emptyTitle: signedIn ? "Nothing to show yet" : "Your Home fills up as you watch",
            emptyMessage: signedIn ? "Pull down to try again." : "Watch a few videos or subscribe to channels, and KTube puts together a feed for you, on your phone.",
            emptyIcon: "house",
            scrollToTop: model.ui.tabTaps[.home] ?? 0
        ) {
            BrandBar {
                NotificationsButton()
                AccountButton()
            }
            ChipsRow(chips: home.chips.map(\.title), selected: home.selected) { title in
                Haptics.select()
                home.select(title)
            }
        }
        #if DEBUG
        .environment(\.scrollProbeName, "home")
        #endif
        .background(theme.colors.background)
        .toolbar(.hidden, for: .navigationBar)
        .task(id: signedIn) { await home.configure(signedIn: signedIn) }
        // Home tapped again while on it: back to the top, with a fresh feed.
        .onChange(of: model.ui.tabTaps[.home]) { _, _ in
            Haptics.tap()
            Task { await home.refresh() }
        }
    }
}

/** A row of filter chips that scrolls sideways. */
struct ChipsRow: View {
    @Environment(\.theme) private var theme
    let chips: [String]
    let selected: String?
    let pick: (String) -> Void

    var body: some View {
        let c = theme.colors
        if !chips.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(chips, id: \.self) { chip in
                        let on = chip == selected
                        Button { pick(chip) } label: {
                            Text(chip)
                                .font(KFont.labelLarge)
                                .foregroundStyle(on ? (c.dark ? Color.black : Color.white) : c.ink)
                                .padding(.horizontal, 14)
                                .frame(height: 34)
                                .background(Capsule().fill(on ? c.ink : c.glassStrong))
                        }
                        .buttonStyle(PressScaleStyle())
                    }
                }
                .padding(.horizontal, 16)
            }
            .padding(.bottom, 12)
        }
    }
}

// --------------------------------------------------------- subscriptions --

@MainActor
@Observable
final class SubscriptionsModel {
    let feed = FeedModel(first: { FeedPage() })
    @ObservationIgnored private var configuredFor: Bool?

    func configure(signedIn: Bool, force: Bool = false) async {
        guard force || configuredFor != signedIn else { return }
        configuredFor = signedIn
        if signedIn {
            feed.reset { try await AppModel.shared.api.subscriptionsFeed() }
            feed.more = { try await AppModel.shared.api.browseContinuation($0) }
        } else {
            feed.reset {
                let entries = await LocalFeeds.uploads(AppModel.shared.library.subscriptions, days: 60)
                return FeedPage(items: entries.prefix(300).map { .video($0.video) })
            }
        }
        await feed.load()
    }
}

struct SubscriptionsScreen: View {
    @Environment(\.theme) private var theme
    /** Opened from You (a page with a back button) rather than as a tab. */
    var asPage = false
    @State private var subs = SubscriptionsModel()

    var body: some View {
        let model = AppModel.shared
        let signedIn = model.account.isSignedIn
        let channels = signedIn ? model.account.subscribedChannels : model.library.subscriptions
        FeedList(
            feed: subs.feed,
            emptyTitle: channels.isEmpty ? "No subscriptions yet" : "No new videos",
            emptyMessage: channels.isEmpty
                ? (signedIn ? "Channels you subscribe to on YouTube show up here." : "Subscribe to channels and their new videos show up here. Without signing in, subscriptions stay on this phone.")
                : "Pull down to check again.",
            emptyIcon: "play.square.stack"
        ) {
            if !asPage {
                BrandBar {
                    Button { model.open(.localSubscriptions) } label: {
                        Text("Channels")
                            .font(KFont.labelLarge)
                            .foregroundStyle(theme.colors.accent)
                    }
                    AccountButton()
                }
            }
            if !channels.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 14) {
                        ForEach(channels) { channel in
                            Button { model.open(.channel(channel.id)) } label: {
                                VStack(spacing: 5) {
                                    Avatar(url: channel.avatar, name: channel.title, size: 56)
                                    Text(channel.title)
                                        .font(KFont.labelSmall)
                                        .foregroundStyle(theme.colors.ink2)
                                        .lineLimit(1)
                                        .frame(width: 64)
                                }
                            }
                            .buttonStyle(PressScaleStyle())
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .frame(height: 86)
                .padding(.bottom, 10)
            }
        }
        .background(theme.colors.background)
        .navigationTitle("Subscriptions")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(asPage ? .visible : .hidden, for: .navigationBar)
        .toolbar {
            if asPage {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Channels") { model.open(.localSubscriptions) }
                }
            }
        }
        .task(id: signedIn) { await subs.configure(signedIn: signedIn) }
        .onChange(of: model.library.subscriptions.count) { _, _ in
            guard !signedIn else { return }
            Task { await subs.configure(signedIn: false, force: true) }
        }
    }
}
