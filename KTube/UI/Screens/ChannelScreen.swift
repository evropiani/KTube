import Observation
import SwiftUI
import UIKit

@MainActor
@Observable
final class ChannelModel {
    let id: String
    private(set) var page: ChannelPage?
    private(set) var error: String?
    var tab: String = "Videos"
    let feed: FeedModel

    init(id: String) {
        self.id = id
        feed = FeedModel(first: { FeedPage() })
    }

    func load() async {
        guard page == nil else { return }
        do {
            let result = try await AppModel.shared.api.channel(id)
            page = result
            tab = result.tabs.first { $0.selected }?.title ?? "Videos"
            AppModel.shared.library.updateChannel(result.channel)
            feed.set(result.feed.items, continuation: result.feed.continuation)
        } catch {
            self.error = error.localizedDescription
        }
    }

    func select(_ title: String) {
        guard let page, let target = page.tabs.first(where: { $0.title == title }), title != tab else { return }
        tab = title
        // The Posts tab loads its own list.
        guard title != "Posts" else { return }
        let channelId = page.channel.id
        feed.reset { try await AppModel.shared.api.channel(channelId, params: target.params).feed }
        feed.more = { try await AppModel.shared.api.browseContinuation($0) }
        Task { await feed.load() }
    }
}

struct ChannelScreen: View {
    @Environment(\.theme) private var theme
    let channelId: String
    @State private var model: ChannelModel?

    var body: some View {
        let c = theme.colors
        Group {
            if let model {
                if let page = model.page, model.tab == "Posts" {
                    // Posts aren't videos: their own list, under the same header.
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ChannelHeader(page: page)
                            ChipsRow(chips: page.tabs.map(\.title), selected: model.tab) { model.select($0) }
                            ChannelPostsView(channelId: page.channel.id)
                        }
                        .padding(.bottom, 30)
                    }
                    .navigationTitle(page.channel.title)
                } else if let page = model.page {
                    FeedList(feed: model.feed, emptyTitle: "Nothing here", emptyMessage: "This channel hasn't posted anything here.", emptyIcon: "rectangle.stack", compact: model.tab != "Videos" && model.tab != "Live") {
                        ChannelHeader(page: page)
                        ChipsRow(chips: page.tabs.map(\.title), selected: model.tab) { model.select($0) }
                    }
                    .navigationTitle(page.channel.title)
                } else if let error = model.error {
                    ErrorState(message: error) {
                        let fresh = ChannelModel(id: channelId)
                        self.model = fresh
                        Task { await fresh.load() }
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                Color.clear
            }
        }
        .background(c.background)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    AppModel.shared.ui.shareItem = ShareItem(items: [Links.share(channelId: model?.page?.channel.id ?? channelId)])
                } label: { Image(systemName: "square.and.arrow.up") }
            }
        }
        .task {
            if model == nil {
                let fresh = ChannelModel(id: channelId)
                model = fresh
                await fresh.load()
            }
        }
    }
}

private struct ChannelHeader: View {
    @Environment(\.theme) private var theme
    let page: ChannelPage
    @State private var expanded = false

    var body: some View {
        let c = theme.colors
        let channel = page.channel
        VStack(alignment: .leading, spacing: 12) {
            if let banner = page.banner {
                c.glassStrong
                    .aspectRatio(6.2, contentMode: .fit)
                    .overlay { RemoteImage(url: banner, pixelSize: 1600) }
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .padding(.horizontal, 16)
            }
            HStack(spacing: 14) {
                Avatar(url: channel.avatar, name: channel.title, size: 72)
                VStack(alignment: .leading, spacing: 3) {
                    Text(channel.title).font(KFont.headlineSmall).foregroundStyle(c.ink).lineLimit(2)
                    Text([channel.handle, channel.subscribersText].compactMap { $0 }.joined(separator: " · "))
                        .font(KFont.labelMedium)
                        .foregroundStyle(c.ink3)
                    if let videos = channel.videoCountText {
                        Text(videos).font(KFont.labelMedium).foregroundStyle(c.ink3)
                    }
                }
            }
            .padding(.horizontal, 16)
            if let description = page.description, !description.isEmpty {
                Text(description)
                    .font(KFont.bodySmall)
                    .foregroundStyle(c.ink2)
                    .lineLimit(expanded ? nil : 2)
                    .onTapGesture { withAnimation(theme.ease) { expanded.toggle() } }
                    .padding(.horizontal, 16)
            }
            HStack(spacing: 8) {
                SubscribeButton(channel: channel)
                ChannelGroupsButton(channel: channel)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
        }
        .padding(.top, 8)
        .padding(.bottom, 14)
    }
}

// ------------------------------------------------------------ playlist --

struct PlaylistScreen: View {
    @Environment(\.theme) private var theme
    let playlistId: String
    /** One of the account's own playlists: it can be renamed, emptied and deleted. */
    var owned = false
    @State private var editing = false
    @State private var renaming = false
    @State private var newName = ""
    @State private var confirmDelete = false
    @State private var title: String?
    @State private var page: PlaylistPage?
    @State private var videos: [VideoItem] = []
    @State private var continuation: String?
    @State private var error: String?

    var body: some View {
        let c = theme.colors
        let model = AppModel.shared
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                if let page {
                    PlaylistHeader(page: page, videos: videos)
                    ForEach(Array(videos.enumerated()), id: \.offset) { offset, video in
                        HStack(spacing: 8) {
                            if editing {
                                Button { remove(video) } label: {
                                    Image(systemName: "minus.circle.fill").font(.system(size: 22)).foregroundStyle(.red)
                                }
                                .accessibilityLabel("Remove from the playlist")
                            }
                            VideoRow(video: video, playlistId: page.playlist.id, index: offset + 1)
                        }
                        .padding(.horizontal, 12)
                    }
                    if continuation != nil {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(20)
                            .task(id: videos.count) { await more() }
                    }
                } else if let error {
                    ErrorState(message: error) { Task { await load() } }
                        .padding(.top, 80)
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 120)
                }
            }
            .padding(.bottom, 30)
        }
        .background(c.background)
        .navigationTitle(title ?? page?.playlist.title ?? "Playlist")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if let playlist = page?.playlist {
                        Button { model.library.toggleSaved(playlist) } label: {
                            model.library.isSaved(playlist.id)
                                ? Label("Remove from Library", systemImage: "minus.circle")
                                : Label("Save to Library", systemImage: "plus.square.on.square")
                        }
                    }
                    Button { model.ui.shareItem = ShareItem(items: [Links.share(playlistId: playlistId)]) } label: { Label("Share", systemImage: "square.and.arrow.up") }
                    if owned {
                        Divider()
                        Button { editing.toggle() } label: {
                            editing ? Label("Done Removing", systemImage: "checkmark") : Label("Remove Videos", systemImage: "minus.circle")
                        }
                        if !Self.builtIn.contains(playlistId) {
                            Button {
                                newName = title ?? page?.playlist.title ?? ""
                                renaming = true
                            } label: { Label("Rename", systemImage: "pencil") }
                            Menu {
                                ForEach(PlaylistPrivacy.allCases, id: \.self) { privacy in
                                    Button(privacy.label) { setPrivacy(privacy) }
                                }
                            } label: { Label("Who Can See It", systemImage: "lock") }
                            Button(role: .destructive) { confirmDelete = true } label: { Label("Delete Playlist", systemImage: "trash") }
                        }
                    }
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
        .alert("Rename playlist", isPresented: $renaming) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Rename") { rename() }
        }
        .confirmationDialog("Delete this playlist from your YouTube account?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete Playlist", role: .destructive) { delete() }
        }
        .task { if page == nil { await load() } }
    }

    /** Watch Later and Liked videos: videos come and go, but they can't be renamed or deleted. */
    private static let builtIn: Set<String> = ["WL", "LL", "LM"]

    private func remove(_ video: VideoItem) {
        let model = AppModel.shared
        Task {
            do {
                if playlistId == "LL" {
                    try await model.api.removeLike(video.id)
                } else {
                    try await model.api.removeFromPlaylist(playlistId, videoId: video.id)
                }
                videos.removeAll { $0.id == video.id }
            } catch {
                model.messages.error(error.localizedDescription)
            }
        }
    }

    private func rename() {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        Task {
            do {
                try await AppModel.shared.api.renamePlaylist(playlistId, title: name)
                title = name
                AppModel.shared.messages.show("Renamed.")
            } catch {
                AppModel.shared.messages.error(error.localizedDescription)
            }
        }
    }

    private func setPrivacy(_ privacy: PlaylistPrivacy) {
        Task {
            do {
                try await AppModel.shared.api.setPlaylistPrivacy(playlistId, privacy)
                AppModel.shared.messages.show("The playlist is \(privacy.label.lowercased()) now.")
            } catch {
                AppModel.shared.messages.error(error.localizedDescription)
            }
        }
    }

    private func delete() {
        Task {
            do {
                try await AppModel.shared.api.deletePlaylist(playlistId)
                AppModel.shared.messages.show("Playlist deleted.")
                AppModel.shared.ui.goBack()
            } catch {
                AppModel.shared.messages.error(error.localizedDescription)
            }
        }
    }

    private func load() async {
        error = nil
        do {
            let result = try await AppModel.shared.api.playlist(playlistId)
            page = result
            videos = result.feed.videos
            continuation = result.feed.continuation
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func more() async {
        guard let token = continuation else { return }
        guard let next = try? await AppModel.shared.api.browseContinuation(token) else {
            continuation = nil
            return
        }
        let seen = Set(videos.map(\.id))
        videos += next.videos.filter { !seen.contains($0.id) }
        continuation = next.continuation == token ? nil : next.continuation
    }
}

private struct PlaylistHeader: View {
    @Environment(\.theme) private var theme
    let page: PlaylistPage
    let videos: [VideoItem]

    var body: some View {
        let c = theme.colors
        let model = AppModel.shared
        let playlist = page.playlist
        VStack(alignment: .leading, spacing: 10) {
            c.glassStrong
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay { RemoteImage(url: playlist.thumbnail ?? videos.first?.thumbnailURL, pixelSize: 1000) }
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            Text(playlist.title).font(KFont.headlineSmall).foregroundStyle(c.ink)
            Text([playlist.channelName, playlist.videoCountText].compactMap { $0 }.joined(separator: " · "))
                .font(KFont.labelMedium)
                .foregroundStyle(c.ink3)
            if let description = page.description, !description.isEmpty {
                Text(description).font(KFont.bodySmall).foregroundStyle(c.ink2).lineLimit(3)
            }
            HStack(spacing: 10) {
                WideButton(title: "Play All", icon: "play.fill", prominent: true, enabled: !videos.isEmpty) {
                    if let first = videos.first { model.play(first, playlistId: playlist.id) }
                }
                WideButton(title: "Shuffle", icon: "shuffle", prominent: false, enabled: !videos.isEmpty) {
                    if let pick = videos.randomElement() { model.player.play(pick, playlistId: playlist.id, shuffle: true) }
                }
            }
        }
        .padding(16)
    }
}
