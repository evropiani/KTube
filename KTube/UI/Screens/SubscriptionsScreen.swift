import Observation
import SwiftUI

/** The new videos of all subscriptions, or of one channel group. */
@MainActor
@Observable
final class SubscriptionsModel {
    enum Kind: Equatable {
        /** YouTube's own subscriptions feed. */
        case account
        /** The channels followed on the phone. */
        case phone
        case group(String)
    }

    /** What the feed is made of; the same kind with the same channels is the same feed. */
    struct Source: Equatable {
        var kind: Kind
        var channels: [ChannelItem] = []

        static func == (a: Source, b: Source) -> Bool {
            a.kind == b.kind && a.channels.map(\.id) == b.channels.map(\.id)
        }
    }

    let feed = FeedModel(first: { FeedPage() })
    @ObservationIgnored private var shown: Source?
    /** Set once a feed has loaded: loading it again means asking the channels again. */
    @ObservationIgnored private var again = false

    func show(_ source: Source) async {
        guard source != shown else { return }
        shown = source
        again = false
        let channels = source.channels
        switch source.kind {
        case .account:
            feed.reset(loading: true) { try await AppModel.shared.api.subscriptionsFeed() }
            feed.more = { try await AppModel.shared.api.browseContinuation($0) }
        case .phone:
            feed.reset(loading: true) { [weak self] in
                let entries = try await LocalFeeds.uploads(Array(channels.prefix(LocalFeeds.most)), days: 60, fresh: self?.isAgain() ?? true)
                return FeedPage(items: entries.prefix(300).map { .video($0.video) })
            }
        case .group:
            // No limit in days: a group of channels that rarely post still has something to show.
            feed.reset(loading: true) { [weak self] in
                let entries = try await LocalFeeds.uploads(channels, detailed: true, fresh: self?.isAgain() ?? true)
                return FeedPage(items: entries.prefix(500).map { .video($0.video) })
            }
        }
        // In a task of its own: SwiftUI cancels the page's when another page opens over it.
        await Task { await feed.load() }.value
    }

    private func isAgain() -> Bool {
        defer { again = true }
        return again
    }
}

/** A group being made (nil) or changed, for the editor sheet. */
struct GroupEdit: Identifiable {
    var group: ChannelGroup?
    var id: String { group?.id ?? "new" }
}

struct SubscriptionsScreen: View {
    @Environment(\.theme) private var theme
    /** Opened from You (a page with a back button) rather than as a tab. */
    private let asPage: Bool
    @State private var subs = SubscriptionsModel()
    /** The group on show; nil for all subscriptions. */
    @State private var groupId: String?
    @State private var editing: GroupEdit?
    @State private var deleting: ChannelGroup?

    init(asPage: Bool = false, group: String? = nil) {
        self.asPage = asPage
        _groupId = State(initialValue: group)
    }

    var body: some View {
        let model = AppModel.shared
        let signedIn = model.account.isSignedIn
        let group = model.library.groups.first { $0.id == groupId }
        let channels = group.map { model.channels(in: $0) } ?? model.subscriptions
        FeedList(
            feed: subs.feed,
            emptyTitle: emptyTitle(group: group, channels: channels),
            emptyMessage: emptyMessage(group: group, channels: channels, signedIn: signedIn),
            emptyIcon: group == nil ? "play.square.stack" : "folder"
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
            if !model.subscriptions.isEmpty || !model.library.groups.isEmpty {
                GroupChips(selected: group?.id, editing: $editing, deleting: $deleting) { id in
                    Haptics.select()
                    groupId = id
                }
            }
            if !channels.isEmpty {
                ChannelsShelf(channels: channels)
                    .padding(.bottom, 10)
            }
        }
        .background(theme.colors.background)
        .navigationTitle(group?.name ?? "Subscriptions")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(asPage ? .visible : .hidden, for: .navigationBar)
        .toolbar {
            if asPage {
                ToolbarItem(placement: .topBarTrailing) {
                    if let group {
                        Button("Edit") { editing = GroupEdit(group: group) }
                    } else {
                        Button("Channels") { model.open(.localSubscriptions) }
                    }
                }
            }
        }
        .task(id: source(group: group, channels: channels, signedIn: signedIn)) {
            await subs.show(source(group: group, channels: channels, signedIn: signedIn))
        }
        .sheet(item: $editing) { edit in
            GroupEditor(group: edit.group) { groupId = $0.id }
                .environment(\.theme, theme)
        }
        .confirmsGroupDeletion($deleting)
    }

    private func source(group: ChannelGroup?, channels: [ChannelItem], signedIn: Bool) -> SubscriptionsModel.Source {
        if let group { return .init(kind: .group(group.id), channels: channels) }
        return signedIn ? .init(kind: .account) : .init(kind: .phone, channels: channels)
    }

    private func emptyTitle(group: ChannelGroup?, channels: [ChannelItem]) -> String {
        if !channels.isEmpty { return "No new videos" }
        return group == nil ? "No subscriptions yet" : "No channels in this group"
    }

    private func emptyMessage(group: ChannelGroup?, channels: [ChannelItem], signedIn: Bool) -> String {
        if !channels.isEmpty { return "Pull down to check again." }
        if group != nil { return "Tap Edit to pick some of the channels you subscribe to." }
        return signedIn
            ? "Channels you subscribe to on YouTube show up here."
            : "Subscribe to channels and their new videos show up here. Without signing in, subscriptions stay on this phone."
    }
}

/** Channels' pictures in a row; a tap opens the channel. */
struct ChannelsShelf: View {
    @Environment(\.theme) private var theme
    let channels: [ChannelItem]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 14) {
                ForEach(channels) { channel in
                    Button { AppModel.shared.open(.channel(channel.id)) } label: {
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
    }
}
