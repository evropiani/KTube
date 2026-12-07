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
        let recent = Array(model.library.history.prefix(8).map(\.video.id))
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
        return LocalRecommendations.mix([newUploads] + related, watched: watched, limit: 120)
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

    func configure(signedIn: Bool, force: Bool = false) async {
        guard force || configuredFor != signedIn else { return }
        configuredFor = signedIn
        selected = nil
        if signedIn {
            feed.reset { [weak self] in
                let result = try await AppModel.shared.api.home()
                self?.chips = result.chips.map { Chip(title: $0.title, token: $0.token) }
                if self?.selected == nil { self?.selected = self?.chips.first?.title }
                return result.page
            }
            feed.more = { try await AppModel.shared.api.browseContinuation($0) }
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
            feed.reset { try await AppModel.shared.api.browseContinuation(token) }
            feed.more = { try await AppModel.shared.api.browseContinuation($0) }
        } else if title == "For You" {
            feed.reset {
                let videos = await LocalFeeds.recommendations()
                return FeedPage(items: videos.map { .video($0) })
            }
        } else if chip?.token == nil, configuredFor == true, title == chips.first?.title {
            feed.reset { try await AppModel.shared.api.home().page }
            feed.more = { try await AppModel.shared.api.browseContinuation($0) }
        } else {
            let query = title == "Popular" ? "trending" : title
            let filter = SearchFilter(sort: title == "Popular" ? .viewCount : .relevance, kind: .video, uploadDate: title == "Popular" ? .week : .month)
            feed.reset { try await AppModel.shared.api.search(query, filter: filter) }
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
            emptyIcon: "house"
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
        .background(theme.colors.background)
        .toolbar(.hidden, for: .navigationBar)
        .task(id: signedIn) { await home.configure(signedIn: signedIn) }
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
