import SwiftUI
import UIKit

/** You: the account, history, Watch Later, playlists. */
struct LibraryScreen: View {
    @Environment(\.theme) private var theme
    @State private var accountPlaylists: [PlaylistItem] = []
    /** Which of the account's channels they're from (see AccountStore.switches). */
    @State private var playlistsOf: Int?

    var body: some View {
        let c = theme.colors
        let model = AppModel.shared
        let library = model.library
        let account = model.account
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                BrandBar {
                NotificationsButton()
                AccountButton()
            }
                AccountCard()
                    .padding(.horizontal, 16)
                    .padding(.top, 6)

                SubscriptionsShelf()

                SectionHeader(title: "History", action: library.history.isEmpty ? nil : { model.open(.history) })
                if library.history.isEmpty {
                    Text("Videos you watch show up here. Your history stays on this phone.")
                        .font(KFont.bodyMedium)
                        .foregroundStyle(c.ink3)
                        .padding(.horizontal, 16)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 12) {
                            ForEach(library.history.prefix(20)) { entry in
                                ShelfCard(video: entry.video)
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                }

                VStack(spacing: 0) {
                    LibraryLink(icon: "play.square.stack", title: "Subscriptions", detail: nil) { model.open(.subscriptions) }
                    LibraryLink(icon: "clock", title: "Watch Later", detail: library.watchLater.isEmpty ? nil : "\(library.watchLater.count)") { model.open(.watchLater) }
                    LibraryLink(icon: "arrow.down.circle", title: "Downloads", detail: model.downloads.records.isEmpty ? nil : "\(model.downloads.records.count)") { model.ui.select(.downloads) }
                    LibraryLink(icon: "person.2", title: "Channels", detail: nil) { model.open(.localSubscriptions) }
                    if account.isSignedIn {
                        LibraryLink(icon: "clock.arrow.circlepath", title: "YouTube history", detail: nil) { model.open(.accountHistory) }
                    }
                }
                .padding(.top, 18)

                let saved = library.playlists
                if !saved.isEmpty || !accountPlaylists.isEmpty {
                    SectionHeader(title: "Playlists", action: account.isSignedIn ? { model.open(.accountPlaylists) } : nil)
                    VStack(spacing: 12) {
                        ForEach(uniquePlaylists(saved + accountPlaylists)) { playlist in
                            PlaylistRow(playlist: playlist)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
            .padding(.bottom, 30)
        }
        .background(c.background)
        .toolbar(.hidden, for: .navigationBar)
        .task(id: account.isSignedIn ? account.switches : -1) {
            guard account.isSignedIn else {
                accountPlaylists = []
                playlistsOf = nil
                return
            }
            // Another channel's playlists don't stay on screen while its own load.
            if playlistsOf != account.switches { accountPlaylists = [] }
            if let playlists = try? await model.api.libraryPlaylists() {
                accountPlaylists = playlists
                playlistsOf = account.switches
            }
        }
    }

    private func uniquePlaylists(_ list: [PlaylistItem]) -> [PlaylistItem] {
        var seen = Set<String>()
        return list.filter { seen.insert($0.id).inserted }
    }
}

/** The channels subscribed to, in a row, and the way to their new videos. */
private struct SubscriptionsShelf: View {
    @Environment(\.theme) private var theme

    var body: some View {
        let c = theme.colors
        let model = AppModel.shared
        let signedIn = model.account.isSignedIn
        let channels = model.subscriptions
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: "Subscriptions", action: { model.open(.subscriptions) })
            if channels.isEmpty {
                Text(signedIn ? "Channels you subscribe to on YouTube show up here." : "Subscribe to channels and they show up here, with their new videos one tap away.")
                    .font(KFont.bodyMedium)
                    .foregroundStyle(c.ink3)
                    .padding(.horizontal, 16)
            } else {
                ChannelsShelf(channels: Array(channels.prefix(40)))
            }
            // Straight to a group's own feed.
            if !model.library.groups.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(model.library.groups) { group in
                            Button { model.open(.channelGroup(group.id)) } label: { ChipLabel(title: group.name, icon: "folder") }
                                .buttonStyle(PressScaleStyle())
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .padding(.top, 12)
            }
        }
        .task(id: signedIn) {
            if signedIn, model.account.subscribedChannels.isEmpty { await model.account.loadSubscriptions() }
        }
    }
}

private struct AccountCard: View {
    @Environment(\.theme) private var theme

    var body: some View {
        let c = theme.colors
        let model = AppModel.shared
        let account = model.account
        HStack(spacing: 14) {
            if let info = account.info {
                Avatar(url: info.avatar, name: info.name, size: 56)
                VStack(alignment: .leading, spacing: 2) {
                    Text(info.name).font(KFont.titleMedium).foregroundStyle(c.ink)
                    Text(info.handle ?? "Signed in to YouTube").font(KFont.labelMedium).foregroundStyle(c.ink3)
                }
                Spacer()
                if let channel = info.channelId {
                    Button("Your channel") { model.open(.channel(channel)) }
                        .font(KFont.labelLarge)
                        .foregroundStyle(c.accent)
                }
            } else if account.isSignedIn {
                Image(systemName: "person.crop.circle.fill").font(.system(size: 50)).foregroundStyle(c.ink4)
                Text("Signed in to YouTube").font(KFont.titleSmall).foregroundStyle(c.ink)
                Spacer()
            } else {
                Image(systemName: "person.crop.circle.badge.plus")
                    .font(.system(size: 40))
                    .foregroundStyle(c.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sign in to YouTube").font(KFont.titleSmall).foregroundStyle(c.ink)
                    Text("Your subscriptions, recommendations and playlists. Optional: KTube works without it.")
                        .font(KFont.labelMedium)
                        .foregroundStyle(c.ink3)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(c.elevated))
        .contentShape(Rectangle())
        .onTapGesture {
            if !account.isSignedIn { model.ui.showLogin = true } else { model.open(.settingsPage(.account)) }
        }
    }
}

private struct LibraryLink: View {
    @Environment(\.theme) private var theme
    let icon: String
    let title: String
    let detail: String?
    let action: () -> Void

    var body: some View {
        let c = theme.colors
        Button(action: action) {
            HStack(spacing: 16) {
                Image(systemName: icon)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(c.ink)
                    .frame(width: 28)
                Text(title).font(KFont.bodyLarge).foregroundStyle(c.ink)
                Spacer()
                if let detail { Text(detail).font(KFont.labelMedium).foregroundStyle(c.ink3) }
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(c.ink4)
            }
            .padding(.horizontal, 18)
            .frame(height: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// --------------------------------------------------------------- lists --

/** A plain page of videos with a title, for history, Watch Later and the like. */
struct VideoListPage<Toolbar: View>: View {
    @Environment(\.theme) private var theme
    let title: String
    let videos: [VideoItem]
    var emptyIcon = "play.rectangle"
    var emptyTitle = "Nothing here"
    var emptyMessage = ""
    var onDelete: ((VideoItem) -> Void)?
    @ViewBuilder var toolbar: Toolbar

    var body: some View {
        let c = theme.colors
        List {
            if videos.isEmpty {
                EmptyState(icon: emptyIcon, title: emptyTitle, message: emptyMessage)
                    .padding(.top, 60)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            ForEach(videos) { video in
                VideoRow(video: video)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 12))
                    .swipeActions {
                        if let onDelete {
                            Button(role: .destructive) { onDelete(video) } label: { Label("Remove", systemImage: "trash") }
                        }
                    }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(c.background)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.large)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { toolbar } }
    }
}

struct HistoryScreen: View {
    @State private var confirm = false

    var body: some View {
        let library = AppModel.shared.library
        VideoListPage(
            title: "History",
            videos: library.history.map(\.video),
            emptyIcon: "clock.arrow.circlepath",
            emptyTitle: "No history",
            emptyMessage: "Videos you watch show up here.",
            onDelete: { library.removeFromHistory($0.id) }
        ) {
            Menu {
                Button(role: .destructive) { confirm = true } label: { Label("Clear History", systemImage: "trash") }
            } label: { Image(systemName: "ellipsis.circle") }
        }
        .confirmationDialog("Clear all history?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Clear History", role: .destructive) { library.clearHistory() }
        } message: {
            Text("This removes your watch history from this phone. Your home feed is made from it, so it starts over too.")
        }
    }
}

struct WatchLaterScreen: View {
    var body: some View {
        let model = AppModel.shared
        let library = model.library
        VideoListPage(
            title: "Watch Later",
            videos: library.watchLater,
            emptyIcon: "clock",
            emptyTitle: "Nothing saved",
            emptyMessage: "Save videos to watch later from their ⋮ menu or the watch page.",
            onDelete: { model.toggleWatchLater($0) }
        ) {
            if let first = library.watchLater.first {
                Button { model.play(first) } label: { Image(systemName: "play.circle.fill") }
            }
        }
    }
}

/** The account's own watch history on YouTube. */
struct AccountHistoryScreen: View {
    @Environment(\.theme) private var theme
    @State private var feed = FeedModel(first: { try await AppModel.shared.api.history() })

    var body: some View {
        FeedList(feed: feed, emptyTitle: "No history", emptyMessage: "Your YouTube history is empty or paused.", emptyIcon: "clock.arrow.circlepath", compact: true)
            .background(theme.colors.background)
            .navigationTitle("YouTube history")
    }
}

struct AccountPlaylistsScreen: View {
    @Environment(\.theme) private var theme
    @State private var playlists: [PlaylistItem] = []
    @State private var loading = true
    @State private var error: String?

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                if loading {
                    ProgressView().padding(40)
                } else if let error {
                    ErrorState(message: error) { Task { await load() } }.padding(.top, 60)
                } else if playlists.isEmpty {
                    EmptyState(icon: "list.bullet.rectangle", title: "No playlists").padding(.top, 60)
                }
                ForEach(playlists) { PlaylistRow(playlist: $0) }
            }
            .padding(16)
        }
        .background(theme.colors.background)
        .navigationTitle("Playlists")
        // Again each time it's come back to: a playlist may have been renamed or deleted on its own page.
        .task { await load() }
    }

    private func load() async {
        if playlists.isEmpty { loading = true }
        error = nil
        do {
            playlists = try await AppModel.shared.api.libraryPlaylists()
        } catch {
            if playlists.isEmpty, !Task.isCancelled { self.error = error.localizedDescription }
        }
        loading = false
    }
}

/** The channels followed (on the account when signed in, on the phone otherwise), under the groups they're sorted into. */
struct LocalSubscriptionsScreen: View {
    @Environment(\.theme) private var theme
    @State private var editing: GroupEdit?
    @State private var deleting: ChannelGroup?
    /** The channel whose groups are being picked. */
    @State private var sorting: ChannelItem?

    var body: some View {
        let c = theme.colors
        let model = AppModel.shared
        let channels = model.subscriptions
        let groups = model.library.groups
        List {
            if !channels.isEmpty || !groups.isEmpty {
                ListHeading(title: "Groups")
                ForEach(groups) { group in
                    GroupRow(group: group)
                        .listRowBackground(Color.clear)
                        .swipeActions {
                            Button { deleting = group } label: { Label("Delete", systemImage: "trash") }.tint(.red)
                            Button { editing = GroupEdit(group: group) } label: { Label("Edit", systemImage: "pencil") }.tint(c.accent)
                        }
                        .contextMenu {
                            Button { editing = GroupEdit(group: group) } label: { Label("Edit Group", systemImage: "pencil") }
                            Button(role: .destructive) { deleting = group } label: { Label("Delete Group", systemImage: "trash") }
                        }
                }
                .onMove { model.library.moveGroups(from: $0, to: $1) }
                Button { editing = GroupEdit() } label: {
                    Label("New group", systemImage: "plus")
                        .font(KFont.labelLarge)
                        .foregroundStyle(c.accent)
                        .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
            if !channels.isEmpty { ListHeading(title: "Channels") }
            if channels.isEmpty {
                EmptyState(icon: "person.2", title: "No channels yet", message: "Tap Subscribe on a channel or video to follow it.")
                    .padding(.top, 60)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            ForEach(channels) { channel in
                ChannelRow(channel: channel)
                    .listRowBackground(Color.clear)
                    .contextMenu {
                        Button { sorting = channel } label: { Label("Groups…", systemImage: "folder") }
                    }
                    .swipeActions(edge: .leading) {
                        Button { sorting = channel } label: { Label("Groups", systemImage: "folder") }.tint(c.accent)
                    }
                    .swipeActions {
                        if !model.account.isSignedIn {
                            Button(role: .destructive) { model.library.toggleSubscription(channel) } label: { Label("Unsubscribe", systemImage: "minus.circle") }
                        }
                    }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(theme.colors.background)
        .navigationTitle(model.account.isSignedIn ? "Subscriptions" : "Channels")
        .task { if model.account.isSignedIn { await model.account.loadSubscriptions() } }
        .sheet(item: $editing) { edit in
            GroupEditor(group: edit.group).environment(\.theme, theme)
        }
        .sheet(item: $sorting) { channel in
            ChannelGroupsSheet(channel: channel)
                .environment(\.theme, theme)
                .presentationDetents([.medium, .large])
        }
        .confirmsGroupDeletion($deleting)
    }
}

/** A heading that scrolls with a plain list's rows. */
private struct ListHeading: View {
    @Environment(\.theme) private var theme
    let title: String

    var body: some View {
        Text(title)
            .font(KFont.titleLarge)
            .foregroundStyle(theme.colors.ink)
            .padding(.top, 8)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .accessibilityAddTraits(.isHeader)
    }
}
