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
                ShortsPager(shorts: shorts, barTop: ui.barTop) { channelId in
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
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Search")
            .padding(.trailing, 8)
            .shortsChrome(hidden: shorts.chromeHidden)
        }
        .toolbar(.hidden, for: .navigationBar)
        // Shorts tapped again while on it: new Shorts, from the top.
        .onChange(of: ui.tabTaps[.shorts]) { _, _ in
            guard !shorts.loadingFeed else { return }
            Haptics.tap()
            Task { await shorts.refresh() }
        }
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
            ShortsPager(shorts: shorts, barTop: nil) { channelId in
                close()
                model.open(.channel(channelId))
            }
            Button { close() } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.5), radius: 4)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Close Shorts")
            .padding(.leading, 6)
            .shortsChrome(hidden: shorts.chromeHidden)
        }
        .gesture(
            // A swipe from the left edge closes, as in YouTube.
            DragGesture(minimumDistance: 24)
                .onEnded { value in
                    if value.startLocation.x < 30, value.translation.width > 90, abs(value.translation.height) < 80 { close() }
                }
        )
        .task {
            AppModel.shared.viewerShorts = shorts
            await shorts.start()
        }
        .onChange(of: active, initial: true) { _, on in shorts.setActive(on) }
        .onDisappear { shorts.shutdown() }
    }

    private func close() {
        shorts.setActive(false)
        AppModel.shared.ui.shortsViewer = nil
    }
}

// ------------------------------------------------------------- the pager --

/**
 * The Shorts, a screen each, paging vertically. It covers the whole screen
 * (behind the bars); the bars' room is kept inside each page, read from
 * where the pager is put.
 */
struct ShortsPager: View {
    let shorts: ShortsModel
    /**
     * In the tab, where the tab bar begins (in the screen's coordinates): the
     * video runs on behind it, the captions and buttons stay above it. The
     * viewer covers the bar and passes nil.
     */
    let barTop: CGFloat?
    let openChannel: (String) -> Void

    var body: some View {
        GeometryReader { geo in
            ShortsPagerRepresentable(shorts: shorts, insets: insets(geo), scrollRequest: shorts.scrollRequest, openChannel: openChannel)
                .ignoresSafeArea()
        }
    }

    private func insets(_ geo: GeometryProxy) -> EdgeInsets {
        var insets = geo.safeAreaInsets
        if let barTop {
            let screenBottom = geo.frame(in: .global).maxY + geo.safeAreaInsets.bottom
            insets.bottom = max(insets.bottom, (screenBottom - barTop).rounded())
        }
        return insets
    }
}

/**
 * The paging itself, in UIKit: a collection view that pages by exactly one
 * screen, with each page a SwiftUI ShortPage. SwiftUI's own paging scroll
 * view kept pages a little off the screen's height.
 */
private struct ShortsPagerRepresentable: UIViewControllerRepresentable {
    let shorts: ShortsModel
    let insets: EdgeInsets
    let scrollRequest: ShortsModel.ScrollRequest?
    let openChannel: (String) -> Void

    func makeUIViewController(context: Context) -> ShortsPagerController {
        ShortsPagerController(shorts: shorts)
    }

    func updateUIViewController(_ controller: ShortsPagerController, context: Context) {
        controller.openChannel = openChannel
        controller.update(insets: insets)
        controller.sync()
        if let scrollRequest { controller.handle(scrollRequest) }
    }
}

final class ShortsPagerController: UIViewController, UICollectionViewDataSource, UICollectionViewDelegate {
    private let shorts: ShortsModel
    var openChannel: (String) -> Void = { _ in }
    private var insets = EdgeInsets()
    private var ids: [String] = []
    private var lastSize: CGSize = .zero
    private var placed = false
    private let layout: UICollectionViewFlowLayout = {
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .vertical
        layout.minimumLineSpacing = 0
        layout.minimumInteritemSpacing = 0
        layout.sectionInset = .zero
        return layout
    }()
    private lazy var collection = UICollectionView(frame: .zero, collectionViewLayout: layout)

    init(shorts: ShortsModel) {
        self.shorts = shorts
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        collection.backgroundColor = .black
        collection.isPagingEnabled = true
        collection.contentInsetAdjustmentBehavior = .never
        collection.insetsLayoutMarginsFromSafeArea = false
        collection.showsVerticalScrollIndicator = false
        collection.scrollsToTop = false
        collection.decelerationRate = .fast
        collection.dataSource = self
        collection.delegate = self
        collection.register(UICollectionViewCell.self, forCellWithReuseIdentifier: "short")
        collection.frame = view.bounds
        collection.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(collection)
        ids = shorts.videos.map(\.id)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let size = view.bounds.size
        guard size.width > 0, size.height > 0 else { return }
        if size != lastSize {
            let index = currentIndex
            lastSize = size
            layout.itemSize = size
            layout.invalidateLayout()
            collection.layoutIfNeeded()
            if placed { scroll(to: index) }
        }
        if !placed, !ids.isEmpty {
            placed = true
            scroll(to: ids.firstIndex(of: shorts.currentId ?? "") ?? 0)
        }
    }

    func update(insets new: EdgeInsets) {
        guard new != insets else { return }
        insets = new
        collection.reloadData()
    }

    /** Takes in Shorts added to the feed (more loaded, or a fresh start). */
    func sync() {
        let new = shorts.videos.map(\.id)
        guard new != ids else { return }
        let old = ids
        // Asked before the list grows: a pager not laid out yet counts now, and would take the new ones for old.
        let counted = collection.numberOfItems(inSection: 0)
        ids = new
        if !old.isEmpty, counted == old.count, new.count > old.count, Array(new.prefix(old.count)) == old {
            collection.insertItems(at: (old.count..<new.count).map { IndexPath(item: $0, section: 0) })
        } else {
            collection.reloadData()
            placed = false
            view.setNeedsLayout()
        }
    }

    private var currentIndex: Int {
        guard lastSize.height > 0 else { return 0 }
        return max(0, min(ids.count - 1, Int((collection.contentOffset.y / lastSize.height).rounded())))
    }

    private func scroll(to index: Int) {
        guard index >= 0, index < ids.count, lastSize.height > 0 else { return }
        collection.setContentOffset(CGPoint(x: 0, y: CGFloat(index) * lastSize.height), animated: false)
        // Not during the layout pass: the model's change redraws SwiftUI.
        DispatchQueue.main.async { [weak self] in self?.settle() }
    }

    /** The pager came to rest: that Short plays; near the end, more are fetched. */
    private func settle() {
        let index = currentIndex
        guard let id = ids[safe: index] else { return }
        shorts.show(id)
        if index >= ids.count - 3 { Task { await shorts.loadMore() } }
    }

    /** The finger lifts: the page it will come to rest on starts at once, while it slides in. */
    func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint, targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        guard lastSize.height > 0 else { return }
        let index = Int((targetContentOffset.pointee.y / lastSize.height).rounded())
        guard let id = ids[safe: max(0, min(ids.count - 1, index))] else { return }
        shorts.show(id)
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { settle() }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) { settle() }

    private var handledScroll = 0

    /** The model asks to go to a Short (auto-scroll, not interested): slide there. */
    func handle(_ request: ShortsModel.ScrollRequest) {
        guard request.serial > handledScroll else { return }
        handledScroll = request.serial
        guard let index = ids.firstIndex(of: request.id), lastSize.height > 0 else { return }
        shorts.show(request.id)
        collection.setContentOffset(CGPoint(x: 0, y: CGFloat(index) * lastSize.height), animated: true)
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { settle() }
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { ids.count }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "short", for: indexPath)
        let id = ids[indexPath.item]
        let video = shorts.videos.first { $0.id == id } ?? VideoItem(id: id, title: "", isShort: true)
        let shorts = shorts
        let insets = insets
        let openChannel = openChannel
        cell.contentConfiguration = UIHostingConfiguration {
            ShortPage(video: video, shorts: shorts, topInset: insets.top, bottomInset: insets.bottom, openChannel: openChannel)
                .ignoresSafeArea()
        }
        .margins(.all, 0)
        .background(Color.black)
        return cell
    }
}

// --------------------------------------------------------------- a Short --

private struct ShortPage: View {
    let video: VideoItem
    let shorts: ShortsModel
    let topInset: CGFloat
    let bottomInset: CGFloat
    let openChannel: (String) -> Void
    @Environment(\.theme) private var theme
    @State private var pressTask: Task<Void, Never>?
    /** A single tap waits this long for a second one before it pauses. */
    private static let doubleTapWindow: TimeInterval = 0.28
    /** The first tap's pause, until a second tap makes it a double tap. */
    @State private var pendingPause: Task<Void, Never>?
    @State private var lastTap = Date.distantPast
    /** A double tap is going on: quick taps that follow belong to it, never pause. */
    @State private var inDoubleTap = false
    /** Its animation (nil when it couldn't like: signed out). */
    @State private var tapRun: LikeAnimation?
    @State private var bursts: [LikeBurst] = []

    var body: some View {
        let id = video.id
        let isCurrent = shorts.currentId == id
        let shown = shorts.video(id) ?? video
        let error = shorts.errors[id]
        let framed = shorts.frames.contains(id)
        let hidden = shorts.chromeHidden
        ZStack {
            // The picture: the thumbnail until the video's first frame is there.
            // In an overlay, so its own size never stretches the page.
            Color.black
                .overlay {
                    RemoteImage(url: video.thumbnail ?? ShortsParser.frame(id), pixelSize: 720)
                        .opacity(framed ? 0 : 1)
                }
                .clipped()
            // Shorts loaded ahead show their first frame already while they're swiped in.
            if let player = shorts.player(for: id) {
                ShortsLayerView(player: player, fill: shorts.isUpright(id)) { ready in
                    shorts.setFrame(id, ready)
                }
                .opacity(framed ? 1 : 0)
            }
            // A tap pauses, a double tap likes, a press and hold plays at 2×.
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(coordinateSpace: .local) { point in tapped(at: point) }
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
                    .opacity(framed ? 0 : 1)
            }
            if let error {
                ShortError(message: error) { shorts.retry(id) }
                    .padding(.horizontal, 36)
            }
            // The shadow behind the title and the buttons, so they read on any
            // picture. It's darkest at the progress line and runs on down under the
            // tab bar, so it has no edge of its own.
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 274)
                Color.black.opacity(0.55)
                    .frame(height: bottomInset)
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
            .allowsHitTesting(false)
            .shortsChrome(hidden: hidden)
            if isCurrent, let cue = shorts.cue, !cue.text.isEmpty {
                // Captions, above the channel and title, as in YouTube.
                Text(cue.text)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.black.opacity(0.6)))
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(.horizontal, 70)
                    .padding(.bottom, bottomInset + 170)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
            ShortOverlay(video: shown, details: shorts.details[id], reel: shorts.reels[id], shorts: shorts, openChannel: openChannel)
                .padding(.bottom, bottomInset + 14)
                .shortsChrome(hidden: hidden)
            if shorts.hidden.contains(id) {
                // "Not interested": the Short is gone, with a word on why.
                Color.black
                    .overlay {
                        VStack(spacing: 10) {
                            Image(systemName: "hand.thumbsdown.fill").font(.system(size: 34))
                            Text("You won't see this Short again.")
                                .font(KFont.titleSmall)
                            Text("YouTube will use that to choose what it shows you.")
                                .font(KFont.labelMedium)
                                .foregroundStyle(.white.opacity(0.7))
                        }
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .padding(30)
                    }
            }
            if isCurrent, shorts.duration > 0 {
                ShortProgress(shorts: shorts)
                    .padding(.bottom, bottomInset)
                    .shortsChrome(hidden: hidden)
            }
            if !bursts.isEmpty {
                LikeBurstLayer(bursts: bursts)
            }
        }
        .animation(.easeOut(duration: 0.18), value: shorts.paused)
        .animation(.easeOut(duration: 0.15), value: framed)
        .onChange(of: isCurrent) { _, current in
            if !current { endTaps() }
        }
    }

    /**
     * A tap pauses or plays, but only once it's sure no second tap follows; a
     * second tap likes the Short instead, with an animation where it landed.
     * Taps that keep coming quickly add more of the same animation.
     */
    private func tapped(at point: CGPoint) {
        guard shorts.currentId == video.id else { return }
        let now = Date()
        let quick = now.timeIntervalSince(lastTap) < Self.doubleTapWindow
        lastTap = now
        if let pendingPause {
            // The second tap: a like, and no pause.
            pendingPause.cancel()
            self.pendingPause = nil
            inDoubleTap = true
            tapRun = shorts.doubleTapLike(video.id) ? LikeAnimation.pick() : nil
            burst(at: point)
        } else if quick, inDoubleTap {
            if tapRun != nil {
                Haptics.tap()
                burst(at: point)
            }
        } else {
            inDoubleTap = false
            tapRun = nil
            pendingPause = Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(Self.doubleTapWindow * 1_000_000_000))
                guard !Task.isCancelled else { return }
                pendingPause = nil
                if shorts.currentId == video.id { shorts.togglePause() }
            }
        }
    }

    private func burst(at point: CGPoint) {
        guard let style = tapRun else { return }
        let added = LikeBurst(style: style, point: point, reduced: theme.reduceMotion)
        // A handful at most, however fast the taps come.
        if bursts.count >= 8 { bursts.removeFirst() }
        bursts.append(added)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64((added.duration + 0.05) * 1_000_000_000))
            bursts.removeAll { $0.id == added.id }
        }
    }

    /** Swiped away: a pause still waiting is dropped. */
    private func endTaps() {
        pendingPause?.cancel()
        pendingPause = nil
        inDoubleTap = false
        tapRun = nil
    }

    private func pressing(_ down: Bool) {
        pressTask?.cancel()
        guard shorts.currentId == video.id else { return }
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
    let reel: ReelInfo?
    let shorts: ShortsModel
    let openChannel: (String) -> Void

    private func open(_ kind: ShortsSheet.Kind) {
        AppModel.shared.ui.shortsSheet = ShortsSheet(kind: kind, videoId: video.id, shorts: shorts)
    }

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
                                .padding(.vertical, 4)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            SubscribeButton(channel: channel, accountState: details?.isSubscribed, compact: true)
                        }
                    }
                    if !video.title.isEmpty {
                        Button { open(.description) } label: {
                            Text(video.title)
                                .font(KFont.bodyMedium)
                                .foregroundStyle(.white)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                                .padding(.vertical, 4)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    if let sound = reel?.soundTitle {
                        Button { open(reel?.soundToken != nil ? .sound : .description) } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "music.note")
                                Text(sound).lineLimit(1)
                            }
                            .font(KFont.labelMedium)
                            .foregroundStyle(.white)
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                ShortActions(video: video, details: details, shorts: shorts) { open(.menu) }
                    // Taps anywhere in the column stay in it, never reaching the pause underneath.
                    .background(Color.clear.contentShape(Rectangle()).onTapGesture {})
            }
            .padding(.horizontal, 14)
            .shadow(color: .black.opacity(0.35), radius: 3)
        }
    }
}

private struct ShortActions: View {
    let video: VideoItem
    let details: VideoDetails?
    let shorts: ShortsModel
    let openMenu: () -> Void

    var body: some View {
        let model = AppModel.shared
        let status = shorts.likeStatus(video.id)
        let downloading = model.downloads.activeDownload(video.id)
        VStack(spacing: 0) {
            ShortButton(icon: status == .like ? "hand.thumbsup.fill" : "hand.thumbsup", title: details?.likesText ?? "Like") {
                shorts.rate(video.id, status == .like ? .indifferent : .like)
            }
            ShortButton(icon: status == .dislike ? "hand.thumbsdown.fill" : "hand.thumbsdown", title: "Dislike") {
                shorts.rate(video.id, status == .dislike ? .indifferent : .dislike)
            }
            ShortButton(icon: "text.bubble.fill", title: details?.commentsCountText ?? "Comments") {
                if let token = details?.commentsToken {
                    model.ui.shortsComments = CommentsTarget(token: token, videoId: video.id)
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
            ShortButton(icon: "ellipsis", title: "More", action: openMenu)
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
            .frame(width: 64)
            // The whole box takes the tap, the see-through parts and the space
            // up to the next button included, so a near miss never pauses the Short.
            .padding(.vertical, 9)
            .contentShape(Rectangle())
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
    /** Whether the layer has a frame to show. */
    let onReady: (Bool) -> Void

    final class LayerView: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
        var observation: NSKeyValueObservation?
        var onReady: ((Bool) -> Void)?

        func watch() {
            observation = playerLayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] layer, _ in
                let ready = layer.isReadyForDisplay
                DispatchQueue.main.async { self?.onReady?(ready) }
            }
        }
    }

    func makeUIView(context: Context) -> LayerView {
        let view = LayerView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        view.onReady = onReady
        view.playerLayer.player = player
        view.playerLayer.videoGravity = fill ? .resizeAspectFill : .resizeAspect
        view.watch()
        return view
    }

    func updateUIView(_ view: LayerView, context: Context) {
        view.onReady = onReady
        if view.playerLayer.player !== player {
            view.playerLayer.player = player
            view.watch()
        }
        view.playerLayer.videoGravity = fill ? .resizeAspectFill : .resizeAspect
    }

    static func dismantleUIView(_ view: LayerView, coordinator: ()) {
        view.observation = nil
        view.playerLayer.player = nil
    }
}

/**
 * What clear screen takes away (the buttons, the title, the shadow, the
 * progress line, the tab bar): fades out quickly while it's hidden and lets
 * taps through to the video, and fades back in on a pause.
 */
struct ShortsChromeFade: ViewModifier {
    let hidden: Bool

    func body(content: Content) -> some View {
        content
            .opacity(hidden ? 0 : 1)
            .animation(.easeInOut(duration: 0.25), value: hidden)
            .allowsHitTesting(!hidden)
            .accessibilityHidden(hidden)
    }
}

extension View {
    func shortsChrome(hidden: Bool) -> some View {
        modifier(ShortsChromeFade(hidden: hidden))
    }
}

/** The comments of a Short, opened from its button. */
struct CommentsTarget: Identifiable, Equatable {
    let token: String
    var videoId: String?
    var id: String { token }
}
