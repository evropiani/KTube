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
                if let page = model.page {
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
            HStack {
                SubscribeButton(channel: channel)
                    .frame(maxWidth: .infinity, alignment: .leading)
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
                        VideoRow(video: video, playlistId: page.playlist.id, index: offset + 1)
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
        .navigationTitle(page?.playlist.title ?? "Playlist")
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
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
        .task { if page == nil { await load() } }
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
