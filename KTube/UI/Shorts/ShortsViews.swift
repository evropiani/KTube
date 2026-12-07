import AVFoundation
import SwiftUI
import UIKit

// ------------------------------------------------------------- the tab --

/** The Shorts tab: YouTube's Shorts feed, one Short per screen, swiped up for the next. */
struct ShortsScreen: View {
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let model = AppModel.shared
        let ui = model.ui
        let shorts = model.shorts
        let active = ui.tab == .shorts
            && ui.shortsViewer == nil
            && ui.path(for: .shorts).isEmpty
            && model.player.presentation != .expanded
            && scenePhase == .active
        ZStack {
            Color.black.ignoresSafeArea()
            if !shorts.videos.isEmpty {
                ShortsPager(shorts: shorts, fullScreen: false) { channelId in
                    ui.push(.channel(channelId))
                }
            } else if let error = shorts.feedError {
                ErrorState(message: error) { Task { await shorts.loadFeed() } }
                    .environment(\.colorScheme, .dark)
            } else {
                ProgressView().tint(.white)
            }
        }
        .overlay(alignment: .topTrailing) {
            Button { ui.select(.search) } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.5), radius: 4)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Search")
            .padding(.trailing, 8)
        }
        .toolbar(.hidden, for: .navigationBar)
        .onChange(of: active, initial: true) { _, on in
            // The feed loads the first time the tab is opened, not at launch.
            if on { Task { await shorts.start() } }
            shorts.setActive(on)
        }
    }
}

// ------------------------------------------------------------ the viewer --

/** The Shorts player opened from a feed: over everything, from the Short tapped, on through YouTube's sequence. */
struct ShortsViewer: View {
    let launch: ShortsLaunch
    @Environment(\.scenePhase) private var scenePhase
    @State private var shorts: ShortsModel

    init(launch: ShortsLaunch) {
        self.launch = launch
        _shorts = State(initialValue: ShortsModel(launch: launch))
    }

    var body: some View {
        let model = AppModel.shared
        let active = scenePhase == .active && model.player.presentation != .expanded
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()
            ShortsPager(shorts: shorts, fullScreen: true) { channelId in
                close()
                model.open(.channel(channelId))
            }
            Button { close() } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.5), radius: 4)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Close Shorts")
            .padding(.leading, 6)
        }
        .gesture(
            // A swipe from the left edge closes, as in YouTube.
            DragGesture(minimumDistance: 24)
                .onEnded { value in
                    if value.startLocation.x < 30, value.translation.width > 90, abs(value.translation.height) < 80 { close() }
                }
        )
        .task { await shorts.start() }
        .onChange(of: active, initial: true) { _, on in shorts.setActive(on) }
        .onDisappear { shorts.shutdown() }
    }

    private func close() {
        shorts.setActive(false)
        AppModel.shared.ui.shortsViewer = nil
    }
}

// ------------------------------------------------------------- the pager --

/** The Shorts, a screen each, paging vertically. */
struct ShortsPager: View {
    let shorts: ShortsModel
    /** The viewer covers the whole screen; the tab's Shorts run down behind the tab bar. */
    let fullScreen: Bool
    let openChannel: (String) -> Void
    @State private var position: String?

    var body: some View {
        // Every page is exactly the scroll view, which covers the whole screen;
        // the bars' room (status bar, tab bar, home indicator) is kept inside each page.
        GeometryReader { geo in
            let insets = geo.safeAreaInsets
            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    ForEach(shorts.videos) { video in
                        ShortPage(
                            video: video,
                            shorts: shorts,
                            isCurrent: shorts.currentId == video.id,
                            topInset: insets.top,
                            bottomInset: insets.bottom,
                            openChannel: openChannel
                        )
                        .containerRelativeFrame([.horizontal, .vertical])
                        .clipped()
                        .id(video.id)
                    }
                    if shorts.continuation != nil {
                        ProgressView().tint(.white)
                            .containerRelativeFrame([.horizontal, .vertical])
                            .task { await shorts.loadMore() }
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $position)
            .scrollIndicators(.hidden)
            .ignoresSafeArea()
            .onAppear { position = shorts.currentId }
            .onChange(of: position) { _, id in
                if let id { shorts.show(id) }
            }
            .onChange(of: shorts.currentId) { _, id in
                if position == nil || !shorts.videos.contains(where: { $0.id == position }) { position = id }
            }
        }
    }
}

// --------------------------------------------------------------- a Short --

private struct ShortPage: View {
    let video: VideoItem
    let shorts: ShortsModel
    let isCurrent: Bool
    let topInset: CGFloat
    let bottomInset: CGFloat
    let openChannel: (String) -> Void
    @State private var pressTask: Task<Void, Never>?

    var body: some View {
        let id = video.id
        let shown = shorts.video(id) ?? video
        let error = shorts.errors[id]
        ZStack {
            // The picture: the first frame until the video runs. In an overlay, so
            // its own size never stretches the page.
            Color.black
                .overlay {
                    RemoteImage(url: video.thumbnail ?? ShortsParser.frame(id), pixelSize: 720)
                        .opacity(isCurrent && shorts.ready ? 0 : 1)
                }
                .clipped()
            if isCurrent {
                ShortsLayerView(player: shorts.player, fill: shorts.upright)
                    .opacity(shorts.ready ? 1 : 0)
            }
            // Taps pause, a press and hold plays at 2×.
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { if isCurrent { shorts.togglePause() } }
                .onLongPressGesture(minimumDuration: 0.3, maximumDistance: 16, perform: {}, onPressingChanged: pressing)
            if isCurrent, shorts.paused {
                Image(systemName: "play.fill")
                    .font(.system(size: 54))
                    .foregroundStyle(.white.opacity(0.85))
                    .shadow(color: .black.opacity(0.4), radius: 8)
                    .allowsHitTesting(false)
                    .transition(.opacity.combined(with: .scale(scale: 1.3)))
            }
            if isCurrent, shorts.boosted {
                Label("2×", systemImage: "forward.fill")
                    .font(KFont.labelLarge)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background(Capsule().fill(.black.opacity(0.55)))
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, topInset + 14)
                    .allowsHitTesting(false)
            }
            if isCurrent, !shorts.ready, error == nil {
                ProgressView().tint(.white).allowsHitTesting(false)
            }
            if let error {
                ShortError(message: error) { shorts.retry(id) }
                    .padding(.horizontal, 36)
            }
            ShortOverlay(video: shown, details: shorts.details[id], openChannel: openChannel)
                .padding(.bottom, bottomInset + 14)
            if isCurrent, shorts.duration > 0 {
                ShortProgress(shorts: shorts)
                    .padding(.bottom, bottomInset)
            }
        }
        .animation(.easeOut(duration: 0.18), value: shorts.paused)
        .animation(.easeOut(duration: 0.2), value: shorts.ready)
    }

    private func pressing(_ down: Bool) {
        pressTask?.cancel()
        guard isCurrent else { return }
        if down {
            pressTask = Task {
                try? await Task.sleep(nanoseconds: 300_000_000)
                if !Task.isCancelled { shorts.boost(true) }
            }
        } else {
            shorts.boost(false)
        }
    }
}

private struct ShortError: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 34))
                .foregroundStyle(.white)
            Text(message)
                .font(KFont.bodyMedium)
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
            Button(action: retry) {
                Text("Try Again")
                    .font(KFont.labelLarge)
                    .foregroundStyle(.black)
                    .padding(.horizontal, 18)
                    .frame(height: 36)
                    .background(Capsule().fill(.white))
            }
            Text("Swipe up for the next Short.")
                .font(KFont.labelMedium)
                .foregroundStyle(.white.opacity(0.7))
        }
        .padding(20)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.black.opacity(0.55)))
    }
}

/** The channel and title at the bottom, the buttons up the right, as in YouTube. */
private struct ShortOverlay: View {
    let video: VideoItem
    let details: VideoDetails?
    let openChannel: (String) -> Void

    var body: some View {
        VStack {
            Spacer()
            HStack(alignment: .bottom, spacing: 10) {
                VStack(alignment: .leading, spacing: 10) {
                    if let channel = details?.channel ?? video.channelId.map({ ChannelItem(id: $0, title: video.channelName ?? "", avatar: video.channelAvatar) }) {
                        HStack(spacing: 8) {
                            Button { openChannel(channel.id) } label: {
                                HStack(spacing: 8) {
                                    Avatar(url: channel.avatar, name: channel.title, size: 32)
                                    Text(channel.handle ?? channel.title)
                                        .font(KFont.labelLarge)
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                }
                            }
                            .buttonStyle(.plain)
                            SubscribeButton(channel: channel, accountState: details?.isSubscribed, compact: true)
                        }
                    }
                    if !video.title.isEmpty {
                        Text(video.title)
                            .font(KFont.bodyMedium)
                            .foregroundStyle(.white)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                ShortActions(video: video, details: details)
            }
            .padding(.horizontal, 14)
            .shadow(color: .black.opacity(0.35), radius: 3)
        }
        .background(alignment: .bottom) {
            LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .top, endPoint: .bottom)
                .frame(height: 260)
                .allowsHitTesting(false)
        }
    }
}

private struct ShortActions: View {
    let video: VideoItem
    let details: VideoDetails?
    @State private var likeStatus: LikeStatus?
    @State private var statusFor: String?

    var body: some View {
        let model = AppModel.shared
        let status = statusFor == video.id ? (likeStatus ?? .indifferent) : (details?.likeStatus ?? .indifferent)
        let downloading = model.downloads.activeDownload(video.id)
        VStack(spacing: 18) {
            ShortButton(icon: status == .like ? "hand.thumbsup.fill" : "hand.thumbsup", title: details?.likesText ?? "Like") {
                rate(status == .like ? .indifferent : .like)
            }
            ShortButton(icon: status == .dislike ? "hand.thumbsdown.fill" : "hand.thumbsdown", title: "Dislike") {
                rate(status == .dislike ? .indifferent : .dislike)
            }
            ShortButton(icon: "text.bubble.fill", title: details?.commentsCountText ?? "Comments") {
                if let token = details?.commentsToken {
                    model.ui.shortsComments = CommentsTarget(token: token)
                } else {
                    model.messages.show("Comments are off for this Short, or still loading.")
                }
            }
            ShortButton(icon: "arrowshape.turn.up.right.fill", title: "Share") {
                model.share(video)
            }
            if model.downloads.isDownloaded(video.id) {
                ShortButton(icon: "checkmark.circle.fill", title: "Saved") {
                    model.messages.show("This Short is in Downloads.")
                }
            } else if let downloading {
                ShortButton(icon: "arrow.down.circle.fill", title: "\(Int(downloading.progress * 100))%") {}
            } else {
                ShortButton(icon: "arrow.down.circle.fill", title: "Download") {
                    model.ui.downloadVideo = video
                }
            }
        }
    }

    private func rate(_ new: LikeStatus) {
        let model = AppModel.shared
        guard model.account.isSignedIn else {
            model.messages.show("Sign in to YouTube (Settings → Account) to like videos.")
            return
        }
        let id = video.id
        statusFor = id
        likeStatus = new
        Haptics.success()
        Task {
            do {
                switch new {
                case .like: try await model.api.like(id)
                case .dislike: try await model.api.dislike(id)
                case .indifferent: try await model.api.removeLike(id)
                }
            } catch {
                model.messages.error(error.localizedDescription)
            }
        }
    }
}

private struct ShortButton: View {
    let icon: String
    let title: String
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 26, weight: .semibold))
                    .frame(width: 44, height: 36)
                Text(title)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(.white)
            .frame(width: 56)
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel(title)
    }
}

/** The thin line along the bottom; drag along it to move through the Short. */
private struct ShortProgress: View {
    let shorts: ShortsModel
    @State private var dragging: Double?

    var body: some View {
        GeometryReader { geo in
            let fraction = dragging ?? (shorts.duration > 0 ? min(1, shorts.time / shorts.duration) : 0)
            VStack {
                Spacer()
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.3))
                    Capsule().fill(.white).frame(width: geo.size.width * fraction)
                }
                .frame(height: dragging == nil ? 2 : 5)
            }
            .frame(height: 26)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let f = max(0, min(1, value.location.x / max(1, geo.size.width)))
                        dragging = f
                        shorts.seek(to: f)
                    }
                    .onEnded { _ in dragging = nil }
            )
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .animation(.easeOut(duration: 0.15), value: dragging == nil)
    }
}

/** The video itself: an AVPlayerLayer on the Shorts player. */
private struct ShortsLayerView: UIViewRepresentable {
    let player: AVPlayer
    let fill: Bool

    final class LayerView: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> LayerView {
        let view = LayerView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        view.playerLayer.player = player
        view.playerLayer.videoGravity = fill ? .resizeAspectFill : .resizeAspect
        return view
    }

    func updateUIView(_ view: LayerView, context: Context) {
        if view.playerLayer.player !== player { view.playerLayer.player = player }
        view.playerLayer.videoGravity = fill ? .resizeAspectFill : .resizeAspect
    }
}

/** The comments of a Short, opened from its button. */
struct CommentsTarget: Identifiable, Equatable {
    let token: String
    var id: String { token }
}
