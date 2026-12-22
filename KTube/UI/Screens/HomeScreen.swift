import Observation
import SwiftUI
import UIKit

/** Feeds made on the phone, for people who don't sign in. */
@MainActor
enum LocalFeeds {
    /** The channels a feed of all the phone's subscriptions asks at most, and a group's feed asks in full. */
    static let most = 80
    /** Requests under way at once. */
    private nonisolated static let atOnce = 8

    private struct Kept {
        var at: Date
        var detailed: Bool
        var entries: [ChannelFeed.Entry]
    }

    /** What channels answered lately, so going from one group to another and back doesn't load them again. */
    private static var kept: [String: Kept] = [:]
    private static let keep: TimeInterval = 600

    /** Signed in, channels are asked without the account: no browser opens dozens of them at a time, and it isn't needed. */
    private static let guest = InnerTube()

    private static func asker() async -> InnerTube {
        let model = AppModel.shared
        guard model.account.isSignedIn else { return model.api }
        await guest.updateRegion(gl: model.settings.settings.region)
        await guest.setRestrictedMode(model.settings.settings.restrictedMode)
        return guest
    }

    /**
     * The newest uploads of [channels] in one list, newest first, without
     * Shorts. [detailed] asks for the videos' lengths too, which takes a bigger
     * request per channel. Unless it's [fresh], a channel's answer from the
     * last ten minutes will do. A channel that doesn't answer is left out;
     * throws when none does.
     */
    static func uploads(_ channels: [ChannelItem], days: Int? = nil, detailed: Bool = false, fresh: Bool = true) async throws -> [ChannelFeed.Entry] {
        var all: [ChannelFeed.Entry] = []
        var asked: [ChannelItem] = []
        for channel in channels {
            if !fresh, let had = kept[channel.id], had.detailed || !detailed, Date().timeIntervalSince(had.at) < keep {
                all += had.entries
            } else {
                asked.append(channel)
            }
        }
        // Lengths are left out when that would open a page each for more channels than this: YouTube would take it for a bot.
        let detailed = detailed && asked.count <= most
        let api = await asker()
        // Once, before the requests that would each do it.
        if detailed, !asked.isEmpty { await api.bootstrap() }
        let results = await answers(from: asked, detailed: detailed, api: api)
        var answered = channels.count - asked.count
        var failure: Error?
        for (id, answer) in results {
            switch answer {
            case .success(let entries):
                answered += 1
                kept[id] = Kept(at: Date(), detailed: detailed, entries: entries)
                all += entries
            case .failure(let error):
                failure = error
                // What it had before beats nothing.
                all += kept[id]?.entries ?? []
            }
        }
        if answered == 0, let failure { throw failure }
        let cutoff = days.map { Date().addingTimeInterval(-Double($0) * 86400) } ?? .distantPast
        return all.filter { $0.published >= cutoff }.sorted { $0.published > $1.published }
    }

    private nonisolated static func answers(from channels: [ChannelItem], detailed: Bool, api: InnerTube) async -> [(String, Result<[ChannelFeed.Entry], Error>)] {
        await withTaskGroup(of: (String, Result<[ChannelFeed.Entry], Error>).self) { group in
            var waiting = channels.makeIterator()
            for _ in 0..<atOnce {
                guard let channel = waiting.next() else { break }
                group.addTask { await ask(channel, detailed: detailed, api: api) }
            }
            var answers: [(String, Result<[ChannelFeed.Entry], Error>)] = []
            while let answer = await group.next() {
                answers.append(answer)
                if let channel = waiting.next() {
                    group.addTask { await ask(channel, detailed: detailed, api: api) }
                }
            }
            return answers
        }
    }

    private nonisolated static func ask(_ channel: ChannelItem, detailed: Bool, api: InnerTube) async -> (String, Result<[ChannelFeed.Entry], Error>) {
        do {
            let entries = try await api.uploads(channel, detailed: detailed).map { entry in
                var entry = entry
                if entry.video.channelAvatar == nil { entry.video.channelAvatar = channel.avatar }
                return entry
            }
            return (channel.id, .success(entries))
        } catch {
            return (channel.id, .failure(error))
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
        let subscriptions = Array(model.library.subscriptions.prefix(most))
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
        async let fresh = (try? await uploads(subscriptions, days: 14)) ?? []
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

    func clear() {
        saveTask?.cancel()
        seen = [:]
        UserDefaults.standard.removeObject(forKey: Self.key)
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
        // Another of the account's channels has a Home of its own.
        .onChange(of: model.account.switches) { _, _ in
            Task { await home.refresh() }
        }
        // Home tapped again while on it: back to the top, with a fresh feed.
        .onChange(of: model.ui.tabTaps[.home]) { _, _ in
            Haptics.tap()
            Task { await home.refresh() }
        }
    }
}

/** A word on a pill, filled when it's the one on show. */
struct ChipLabel: View {
    @Environment(\.theme) private var theme
    var title: String?
    var icon: String?
    var on = false

    var body: some View {
        let c = theme.colors
        HStack(spacing: 6) {
            if let icon { Image(systemName: icon).font(.system(size: 13, weight: .bold)) }
            if let title { Text(title).lineLimit(1) }
        }
        .font(KFont.labelLarge)
        .foregroundStyle(on ? (c.dark ? Color.black : Color.white) : c.ink)
        .padding(.horizontal, 14)
        .frame(height: 34)
        .background(Capsule().fill(on ? c.ink : c.glassStrong))
        .contentShape(Capsule())
    }
}

/** A row of filter chips that scrolls sideways. */
struct ChipsRow: View {
    let chips: [String]
    let selected: String?
    let pick: (String) -> Void

    var body: some View {
        if !chips.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(chips, id: \.self) { chip in
                        Button { pick(chip) } label: { ChipLabel(title: chip, on: chip == selected) }
                            .buttonStyle(PressScaleStyle())
                    }
                }
                .padding(.horizontal, 16)
            }
            .padding(.bottom, 12)
        }
    }
}
