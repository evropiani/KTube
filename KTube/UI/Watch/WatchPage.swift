import Observation
import SwiftUI
import UIKit

/** The watch page under the video: title, channel, the action buttons, comments, the playlist and what's next. */
struct WatchPage: View {
    @Environment(\.theme) private var theme
    let videoHeight: CGFloat
    let topInset: CGFloat
    let bottomInset: CGFloat

    var body: some View {
        let c = theme.colors
        let glow = c.dark && theme.settings.ambientMode
        ZStack(alignment: .top) {
            if glow {
                // Ambient mode: the picture's colours glow behind it and the top of the page.
                AmbientGlow()
                    .frame(height: topInset + videoHeight + 240)
            }
            VStack(spacing: 0) {
                // The video is drawn over this space by the overlay.
                (glow ? Color.clear : Color.black).frame(height: topInset + videoHeight)
                WatchDetails()
                    .background(glow ? Color.clear : c.background)
            }
        }
        .background(c.background)
        .animation(.easeInOut(duration: 1), value: AppModel.shared.player.ambient)
    }
}

struct WatchDetails: View {
    @Environment(\.theme) private var theme
    @State private var moreRelated: [FeedItem] = []
    @State private var relatedToken: String?
    @State private var loadingMore = false
    @State private var detailsId: String?
    @State private var chat = LiveChatModel()
    @State private var pull = PullState()

    var body: some View {
        let model = AppModel.shared
        let player = model.player
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    Color.clear.frame(height: 0).id("top")
                    if let video = player.video {
                        TitleBlock(video: video)
                        ChannelBlock(video: video)
                        ActionsRow(video: video)
                        if !player.userQueue.isEmpty {
                            QueueSection()
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                        }
                        if let queue = player.queue {
                            QueuePanel(queue: queue)
                        }
                        if let details = player.details, details.id == video.id, let token = details.liveChatToken {
                            LiveChatPanel(chat: chat, replay: details.liveChatIsReplay)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .task(id: video.id) { chat.start(videoId: video.id, token: token, replay: details.liveChatIsReplay) }
                                .onDisappear { chat.stop() }
                        } else if let details = player.details, details.id == video.id, details.commentsToken == nil, let notice = details.liveChatNotice {
                            LiveChatNotice(text: notice)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                        }
                        CommentsTeaser()
                        if player.details == nil && player.error == nil {
                            LoadingCards().padding(.top, 8)
                        }
                        related
                    }
                }
                .padding(.bottom, 40)
                .background(PullWatcher(threshold: PullState.threshold, onChange: { pull.amount = $0 }, onRelease: enterFullscreen))
            }
            .overlay(alignment: .top) { PullHint(pull: pull) }
            .onChange(of: player.video?.id) { _, _ in
                reader.scrollTo("top", anchor: .top)
            }
        }
        .onChange(of: player.details?.id) { _, id in
            guard id != detailsId else { return }
            detailsId = id
            moreRelated = []
            relatedToken = player.details?.relatedContinuation
        }
    }

    /** Pulled down far enough from the title and let go: the video goes full screen, the phone staying upright. */
    private func enterFullscreen() {
        let spring: Animation? = theme.reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.86)
        // After the scroll view has finished with the touch: full screen takes this page away.
        DispatchQueue.main.async {
            pull.amount = 0
            withAnimation(spring) { AppModel.shared.player.enterFullscreen(upright: true) }
        }
    }

    @ViewBuilder
    private var related: some View {
        let player = AppModel.shared.player
        let items = visibleItems((player.details?.related ?? []) + moreRelated, settings: theme.settings)
        if !items.isEmpty {
            FeedItems(items: items)
                .padding(.top, 6)
            if let relatedToken {
                MoreRow(token: relatedToken) { await loadMoreRelated() }
            }
        }
    }

    private func loadMoreRelated() async -> Bool {
        guard let token = relatedToken, !loadingMore else { return true }
        loadingMore = true
        defer { loadingMore = false }
        let page = try? await AppModel.shared.api.nextContinuation(token)
        // Another video's by now: its own list is on its way.
        guard token == relatedToken else { return true }
        guard let page else { return false }
        moreRelated += page.items
        relatedToken = page.continuation == token ? nil : page.continuation
        return true
    }
}

private struct TitleBlock: View {
    @Environment(\.theme) private var theme
    let video: VideoItem

    var body: some View {
        let c = theme.colors
        let details = AppModel.shared.player.details
        Button { AppModel.shared.ui.descriptionOpen = true } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(details?.title ?? video.title)
                    .font(KFont.titleMedium)
                    .foregroundStyle(c.ink)
                    .multilineTextAlignment(.leading)
                    .lineLimit(3)
                HStack(spacing: 6) {
                    Text([details?.shortViewsText ?? video.viewsText, details?.relativeDateText ?? video.publishedText].compactMap { $0 }.joined(separator: "  "))
                        .foregroundStyle(c.ink3)
                    Text("...more").foregroundStyle(c.ink)
                }
                .font(KFont.labelMedium)
                .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct ChannelBlock: View {
    @Environment(\.theme) private var theme
    let video: VideoItem

    var body: some View {
        let c = theme.colors
        let model = AppModel.shared
        let details = model.player.details
        let channel = details?.channel ?? video.channelId.map { ChannelItem(id: $0, title: video.channelName ?? "", avatar: video.channelAvatar) }
        HStack(spacing: 10) {
            Button { model.openChannel(channel?.id) } label: {
                HStack(spacing: 10) {
                    Avatar(url: channel?.avatar ?? video.channelAvatar, name: channel?.title ?? video.channelName ?? "", size: 36)
                    Text(channel?.title ?? video.channelName ?? "")
                        .font(KFont.titleSmall)
                        .foregroundStyle(c.ink)
                        .lineLimit(1)
                    if let subs = channel?.subscribersText {
                        Text(subs.replacingOccurrences(of: " subscribers", with: ""))
                            .font(KFont.labelSmall)
                            .foregroundStyle(c.ink3)
                            .lineLimit(1)
                    }
                }
            }
            .buttonStyle(.plain)
            Spacer(minLength: 0)
            if let channel {
                SubscribeButton(channel: channel, accountState: model.account.isSignedIn ? details?.isSubscribed : nil)
                    .id(channel.id)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }
}

/** Like, dislike, share, download, clip, save: capsules in a row that scrolls, as in YouTube. */
private struct ActionsRow: View {
    @Environment(\.theme) private var theme
    let video: VideoItem
    @State private var likeStatus: LikeStatus?
    @State private var statusFor: String?

    var body: some View {
        let c = theme.colors
        let model = AppModel.shared
        let player = model.player
        let details = player.details
        let status = statusFor == video.id ? (likeStatus ?? .indifferent) : (details?.likeStatus ?? .indifferent)
        let downloading = model.downloads.activeDownload(video.id)
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                // Like and dislike share one capsule.
                HStack(spacing: 0) {
                    Button { rate(status == .like ? .indifferent : .like) } label: {
                        HStack(spacing: 6) {
                            Image(systemName: status == .like ? "hand.thumbsup.fill" : "hand.thumbsup")
                            if let likes = details?.likesText { Text(likes) }
                        }
                        .padding(.leading, 14)
                        .padding(.trailing, 10)
                        .frame(height: 36)
                    }
                    Rectangle().fill(c.ink4).frame(width: 1, height: 20)
                    Button { rate(status == .dislike ? .indifferent : .dislike) } label: {
                        Image(systemName: status == .dislike ? "hand.thumbsdown.fill" : "hand.thumbsdown")
                            .padding(.leading, 10)
                            .padding(.trailing, 14)
                            .frame(height: 36)
                    }
                }
                .background(Capsule().fill(c.glassStrong))

                Pill(icon: "square.and.arrow.up", title: "Share") {
                    model.share(video, at: player.time > 5 ? Int(player.time) : nil)
                }
                if model.downloads.isDownloaded(video.id) {
                    Pill(icon: "checkmark.circle.fill", title: "Downloaded", highlighted: true) { model.ui.select(.downloads); player.minimize() }
                } else if let downloading {
                    Pill(icon: "arrow.down.circle", title: "\(Int(downloading.progress * 100))%", highlighted: true) { model.ui.downloadVideo = video }
                } else {
                    Pill(icon: "arrow.down.circle", title: "Download") { model.ui.downloadVideo = video }
                }
                Pill(icon: "scissors", title: "Clip") { model.ui.clipOpen = true }
                Pill(icon: model.library.isInWatchLater(video.id) ? "clock.fill" : "clock", title: "Save", highlighted: model.library.isInWatchLater(video.id)) {
                    model.toggleWatchLater(video)
                }
                Pill(icon: player.loop ? "repeat.1" : "repeat", title: "Loop", highlighted: player.loop) {
                    player.loop.toggle()
                }
            }
            .font(KFont.labelLarge)
            .foregroundStyle(c.ink)
            .buttonStyle(PressScaleStyle())
            .padding(.horizontal, 14)
        }
        .padding(.bottom, 10)
    }

    private func rate(_ new: LikeStatus) {
        let model = AppModel.shared
        guard model.account.isSignedIn else {
            model.messages.show("Sign in to YouTube (Settings → Account) to like videos.")
            return
        }
        let id = video.id
        let before = statusFor == id ? likeStatus : model.player.details?.likeStatus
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
                // YouTube didn't take it: show it as it was (unless it was tapped again since).
                if statusFor == id, likeStatus == new { likeStatus = before }
                model.messages.error(error.localizedDescription)
            }
        }
    }
}

struct Pill: View {
    @Environment(\.theme) private var theme
    let icon: String
    let title: String
    var highlighted = false
    let action: () -> Void

    var body: some View {
        let c = theme.colors
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon)
                Text(title)
            }
            .foregroundStyle(highlighted ? c.accent : c.ink)
            .padding(.horizontal, 14)
            .frame(height: 36)
            .background(Capsule().fill(highlighted ? c.accentSoft : c.glassStrong))
        }
    }
}

/** The first comment, in a card that opens them all. */
private struct CommentsTeaser: View {
    @Environment(\.theme) private var theme
    @State private var first: Comment?
    @State private var count: String?
    @State private var loadedFor: String?

    var body: some View {
        let c = theme.colors
        let details = AppModel.shared.player.details
        if let details, details.commentsToken != nil {
            Button { AppModel.shared.ui.commentsOpen = true } label: {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Text("Comments").font(KFont.titleSmall).foregroundStyle(c.ink)
                        Text(count ?? details.commentsCountText ?? "").font(KFont.labelMedium).foregroundStyle(c.ink3)
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 12, weight: .semibold)).foregroundStyle(c.ink3)
                    }
                    if let first {
                        HStack(alignment: .top, spacing: 8) {
                            Avatar(url: first.authorAvatar, name: first.author, size: 24)
                            Text(first.text)
                                .font(KFont.bodySmall)
                                .foregroundStyle(c.ink2)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(c.glassStrong))
                .padding(.horizontal, 14)
                .padding(.bottom, 12)
            }
            .buttonStyle(PressScaleStyle())
            .task(id: details.id) {
                guard loadedFor != details.id, let token = details.commentsToken else { return }
                loadedFor = details.id
                first = nil
                count = nil
                if let page = try? await AppModel.shared.api.comments(token) {
                    first = page.comments.first
                    count = page.countText?.replacingOccurrences(of: " Comments", with: "")
                }
            }
        }
    }
}

/** The playlist being played: its name, where in it you are, and its videos. */
private struct QueuePanel: View {
    @Environment(\.theme) private var theme
    let queue: PlaylistQueue
    @State private var open = false

    var body: some View {
        let c = theme.colors
        let player = AppModel.shared.player
        let index = queue.videos.firstIndex { $0.id == player.video?.id }
        VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(theme.ease) { open.toggle() } } label: {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(queue.title).font(KFont.titleSmall).foregroundStyle(c.ink).lineLimit(1)
                        Text([queue.channelName, index.map { "\($0 + 1)/\(queue.videos.count)" }].compactMap { $0 }.joined(separator: " · "))
                            .font(KFont.labelSmall)
                            .foregroundStyle(c.ink3)
                    }
                    Spacer()
                    Button { player.toggleShuffle() } label: {
                        Image(systemName: "shuffle").foregroundStyle(player.shuffle ? c.accent : c.ink2)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Shuffle")
                    Image(systemName: open ? "chevron.up" : "chevron.down").foregroundStyle(c.ink2)
                }
                .padding(12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open {
                ScrollViewReader { reader in
                    ScrollView {
                        LazyVStack(spacing: 8) {
                            ForEach(Array(queue.videos.enumerated()), id: \.element.id) { offset, video in
                                VideoRow(video: video, playlistId: queue.id, index: offset + 1, highlighted: video.id == player.video?.id)
                                    .id(video.id)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.bottom, 12)
                    }
                    .frame(maxHeight: 340)
                    .onAppear { if let id = player.video?.id { reader.scrollTo(id, anchor: .center) } }
                }
            }
        }
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(c.glassStrong))
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
    }
}

// ------------------------------------------------------- pull for full screen --

/** How far the page is pulled down past its top, for the hint. */
@Observable
final class PullState {
    /** How far to pull (past the top, as the page moves) before letting go goes full screen. */
    static let threshold: CGFloat = 64
    var amount: CGFloat = 0
}

/** The full screen sign that grows in the gap above the title while the page is pulled down. */
private struct PullHint: View {
    @Environment(\.theme) private var theme
    let pull: PullState

    var body: some View {
        let c = theme.colors
        let amount = pull.amount
        let progress = min(1, amount / PullState.threshold)
        let ready = amount >= PullState.threshold
        if amount > 4 {
            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(ready ? c.onAccent : c.ink2)
                .frame(width: 36, height: 36)
                .background(Circle().fill(ready ? c.accent : c.glassStrong))
                .scaleEffect(0.6 + 0.4 * progress)
                .opacity(Double(progress))
                // In the middle of the gap the pull opens.
                .offset(y: max(0, amount / 2 - 18))
                .animation(.easeOut(duration: 0.15), value: ready)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/**
 * Watches the drags of the scroll view it is put in. A drag that starts with
 * the page at its top (the title in view) and pulls it down past [threshold]
 * calls [onRelease] when the finger lets go; a tick says it's far enough.
 * Done in UIKit because SwiftUI doesn't say when a scroll's finger lifts (iOS 17).
 */
private struct PullWatcher: UIViewRepresentable {
    let threshold: CGFloat
    var onChange: (CGFloat) -> Void
    var onRelease: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> Finder {
        let view = Finder()
        view.coordinator = context.coordinator
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: Finder, context: Context) {
        context.coordinator.parent = self
    }

    static func dismantleUIView(_ view: Finder, coordinator: Coordinator) {
        coordinator.detach()
    }

    /** Finds the scroll view above it once it is on screen. */
    final class Finder: UIView {
        weak var coordinator: Coordinator?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else {
                coordinator?.detach()
                return
            }
            var view = superview
            while let current = view, !(current is UIScrollView) { view = current.superview }
            if let scroll = view as? UIScrollView { coordinator?.attach(scroll) }
        }
    }

    @MainActor
    final class Coordinator: NSObject {
        var parent: PullWatcher
        private weak var scroll: UIScrollView?
        private var fromTop = false
        private var ready = false

        init(_ parent: PullWatcher) {
            self.parent = parent
        }

        func attach(_ scroll: UIScrollView) {
            guard scroll !== self.scroll else { return }
            detach()
            self.scroll = scroll
            scroll.panGestureRecognizer.addTarget(self, action: #selector(pan(_:)))
        }

        func detach() {
            scroll?.panGestureRecognizer.removeTarget(self, action: #selector(pan(_:)))
            scroll = nil
        }

        @objc private func pan(_ recognizer: UIPanGestureRecognizer) {
            guard let scroll else { return }
            // How far the content sits below its top: the rubber band of a pull down.
            let pulled = -(scroll.contentOffset.y + scroll.adjustedContentInset.top)
            switch recognizer.state {
            case .began:
                // At the top, or nearly: the title is in view.
                fromTop = pulled >= -24
                ready = false
            case .changed:
                guard fromTop else { return }
                let amount = max(0, pulled)
                parent.onChange(amount)
                let past = amount >= parent.threshold
                if past != ready {
                    ready = past
                    if past { Haptics.tap() }
                }
            case .ended:
                let go = fromTop && max(0, pulled) >= parent.threshold
                finish()
                if go { parent.onRelease() }
            default:
                finish()
            }
        }

        private func finish() {
            if fromTop { parent.onChange(0) }
            fromTop = false
            ready = false
        }
    }
}
