import SwiftUI

// ------------------------------------------------------------ end screen --

/**
 * A video's end screen: the tiles its creator put over the last seconds,
 * where they put them, as in YouTube. Tapping one opens it.
 */
struct EndscreenView: View {
    var body: some View {
        let player = AppModel.shared.player
        let tiles = player.activeEndscreen
        if !tiles.isEmpty {
            GeometryReader { geo in
                let rect = videoRect(in: geo.size, aspect: player.videoAspect)
                ForEach(tiles) { tile in
                    let width = rect.width * tile.width
                    let height = width / max(0.3, tile.aspectRatio)
                    EndscreenTile(tile: tile)
                        .frame(width: width, height: height)
                        .position(x: rect.minX + rect.width * tile.left + width / 2, y: rect.minY + rect.height * tile.top + height / 2)
                }
            }
            .transition(.opacity)
        }
    }

    /** Where the picture sits inside the player (shown whole, centred). */
    private func videoRect(in size: CGSize, aspect: CGFloat) -> CGRect {
        guard size.width > 0, size.height > 0, aspect > 0 else { return CGRect(origin: .zero, size: size) }
        if size.width / size.height > aspect {
            let width = size.height * aspect
            return CGRect(x: (size.width - width) / 2, y: 0, width: width, height: size.height)
        }
        let height = size.width / aspect
        return CGRect(x: 0, y: (size.height - height) / 2, width: size.width, height: height)
    }
}

private struct EndscreenTile: View {
    let tile: EndscreenElement

    var body: some View {
        Button {
            Haptics.tap()
            if tile.style == .subscribe, case .channel(let id) = tile.target {
                AppModel.shared.player.open(.channel(id))
            } else if let target = tile.target {
                AppModel.shared.player.open(target)
            }
        } label: {
            switch tile.style {
            case .channel, .subscribe:
                RemoteImage(url: tile.image, pixelSize: 160)
                    .background(Color.black)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(.white.opacity(0.8), lineWidth: 1.5))
            default:
                RemoteImage(url: tile.image, pixelSize: 480)
                    .background(Color.black)
                    .overlay(alignment: .bottomLeading) {
                        Text(tile.title)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                            .padding(4)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .top, endPoint: .bottom))
                    }
                    .overlay(alignment: .topTrailing) {
                        if tile.style == .playlist {
                            Image(systemName: "list.bullet")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(4)
                                .background(.black.opacity(0.6))
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).stroke(.white.opacity(0.7), lineWidth: 1))
            }
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel(tile.title)
    }
}

// -------------------------------------------------------------- info cards --

/** An info card coming up: its line at the top right; a tap shows the cards. */
struct CardTeaserView: View {
    let fullscreen: Bool

    var body: some View {
        let player = AppModel.shared.player
        if let card = player.cardTeaser {
            Button {
                player.dismissCardTeaser()
                AppModel.shared.ui.cardsOpen = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle.fill")
                    Text(card.teaser.isEmpty ? card.title : card.teaser).lineLimit(1)
                }
                .font(KFont.labelMedium)
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(Capsule().fill(.black.opacity(0.65)))
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .padding(.top, fullscreen ? 24 : 10)
            .padding(.trailing, 10)
            .transition(.move(edge: .trailing).combined(with: .opacity))
        }
    }
}

/** The video's info cards, from the teaser or the player's settings. */
struct CardsSheet: View {
    @Environment(\.theme) private var theme

    var body: some View {
        let c = theme.colors
        let player = AppModel.shared.player
        let cards = player.extras?.cards ?? []
        VStack(spacing: 0) {
            SheetHeader(title: "Cards", subtitle: cards.isEmpty ? nil : "\(cards.count)")
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(cards) { card in
                        Button {
                            AppModel.shared.ui.cardsOpen = false
                            player.open(card.target)
                        } label: {
                            HStack(spacing: 12) {
                                RemoteImage(url: card.image, pixelSize: 320)
                                    .frame(width: 112, height: 63)
                                    .background(c.glassStrong)
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(card.title).font(KFont.titleSmall).foregroundStyle(c.ink).lineLimit(2)
                                    if let subtitle = card.subtitle {
                                        Text(subtitle).font(KFont.labelSmall).foregroundStyle(c.ink3).lineLimit(1)
                                    }
                                    Text(Format.clock(card.start)).font(KFont.labelSmall).foregroundStyle(c.accent)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(c.elevated))
                        }
                        .buttonStyle(PressScaleStyle())
                    }
                    if cards.isEmpty {
                        Text("This video has no cards.").font(KFont.bodyMedium).foregroundStyle(c.ink3).padding(.top, 30)
                    }
                }
                .padding(16)
            }
        }
        .background(c.background)
    }
}

// ----------------------------------------------------------- most replayed --

/** "Most replayed": how often each stretch is watched again, as a curve over the seek bar. */
struct HeatmapGraph: View {
    let points: [HeatPoint]
    let duration: Double

    var body: some View {
        GeometryReader { geo in
            Path { path in
                guard duration > 0, !points.isEmpty else { return }
                let w = geo.size.width
                let h = geo.size.height
                path.move(to: CGPoint(x: 0, y: h))
                for point in points {
                    let x = w * CGFloat((point.start + point.duration / 2) / duration)
                    let y = h - h * CGFloat(max(0.08, min(1, point.intensity)))
                    path.addLine(to: CGPoint(x: x, y: y))
                }
                path.addLine(to: CGPoint(x: w, y: h))
                path.closeSubpath()
            }
            .fill(LinearGradient(colors: [.white.opacity(0.45), .white.opacity(0.15)], startPoint: .top, endPoint: .bottom))
        }
        .allowsHitTesting(false)
    }
}

// ------------------------------------------------------------ ambient mode --

/** The glow of the picture's colours behind the player (dark theme, ambient mode on). */
struct AmbientGlow: View {
    var body: some View {
        let player = AppModel.shared.player
        if AppModel.shared.settings.settings.ambientMode, player.ambient.count == 2 {
            LinearGradient(colors: [player.ambient[0], player.ambient[1]], startPoint: .top, endPoint: .bottom)
                .opacity(0.55)
                .blur(radius: 60)
                .scaleEffect(1.25)
                .allowsHitTesting(false)
                .transition(.opacity)
        }
    }
}

// ------------------------------------------------------------------ queue --

/** The videos picked with "Play next" and "Add to queue", on the watch page. */
struct QueueSection: View {
    @Environment(\.theme) private var theme

    var body: some View {
        let c = theme.colors
        let player = AppModel.shared.player
        if !player.userQueue.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Queue").font(KFont.titleSmall).foregroundStyle(c.ink)
                    Text("\(player.userQueue.count)").font(KFont.labelMedium).foregroundStyle(c.ink3)
                    Spacer()
                    Button("Clear") { player.clearQueue() }
                        .font(KFont.labelLarge)
                        .foregroundStyle(c.accent)
                }
                ForEach(Array(player.userQueue.enumerated()), id: \.element.id) { index, video in
                    HStack(spacing: 10) {
                        Text("\(index + 1)").font(KFont.labelMedium).foregroundStyle(c.ink3).frame(width: 18)
                        Button { player.play(video) } label: {
                            HStack(spacing: 10) {
                                RemoteImage(url: video.thumbnail ?? Thumbnails.video(video.id), pixelSize: 240)
                                    .frame(width: 80, height: 45)
                                    .background(c.glassStrong)
                                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(video.title.isEmpty ? video.id : video.title).font(KFont.labelLarge).foregroundStyle(c.ink).lineLimit(2)
                                    if let channel = video.channelName {
                                        Text(channel).font(KFont.labelSmall).foregroundStyle(c.ink3).lineLimit(1)
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                        }
                        .buttonStyle(.plain)
                        Button { player.removeFromQueue(video.id) } label: {
                            Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(c.ink3).frame(width: 30, height: 30)
                        }
                        .accessibilityLabel("Remove from the queue")
                    }
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(c.elevated))
        }
    }
}

// -------------------------------------------------------------- live chat --

/** A live stream's chat (or a past stream's replay), fetched while it's shown. */
@MainActor
@Observable
final class LiveChatModel {
    private(set) var messages: [ChatMessage] = []
    private(set) var error: String?
    /** "Top chat" and "Live chat", once the first batch has said what they are. */
    private(set) var modes: [ChatMode] = []
    private(set) var mode: String?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var videoId: String?
    @ObservationIgnored private var replay = false
    /** The mode picked for a video, kept when the chat scrolls away and back. */
    @ObservationIgnored private var picked: (videoId: String, mode: ChatMode)?

    func start(videoId: String, token: String, replay: Bool) {
        guard self.videoId != videoId || task == nil else { return }
        stop()
        self.videoId = videoId
        self.replay = replay
        modes = []
        if let picked, picked.videoId == videoId {
            mode = picked.mode.title
            run(from: picked.mode.token)
        } else {
            picked = nil
            mode = nil
            run(from: token)
        }
    }

    /** Reads the chat in another mode, from its start. */
    func select(_ chosen: ChatMode) {
        guard chosen.title != mode, let videoId else { return }
        task?.cancel()
        picked = (videoId, chosen)
        mode = chosen.title
        run(from: chosen.token)
    }

    /**
     * Polls the chat from [token]. When a batch fails it waits and starts
     * over from [token], which YouTube always answers, rather than retrying
     * a continuation that may have gone stale.
     */
    private func run(from token: String) {
        messages = []
        error = nil
        let replay = self.replay
        task = Task { [weak self] in
            var next: String? = token
            var seen = Set<String>()
            while let current = next, !Task.isCancelled {
                do {
                    let api = AppModel.shared.api
                    let page = replay
                        ? try await api.liveChatReplay(current, offset: AppModel.shared.player.time)
                        : try await api.liveChat(current)
                    guard let self, !Task.isCancelled else { return }
                    self.error = nil
                    if !page.modes.isEmpty, self.modes.isEmpty {
                        self.modes = page.modes
                        if self.mode == nil { self.mode = page.modes.first { $0.selected }?.title }
                    }
                    let fresh = page.messages.filter { seen.insert($0.id).inserted }
                    if !fresh.isEmpty {
                        self.messages = Array((self.messages + fresh).suffix(200))
                    }
                    next = page.continuation
                    try await Task.sleep(nanoseconds: UInt64(min(10, max(replay ? 2 : 1.5, page.wait)) * 1_000_000_000))
                } catch is CancellationError {
                    return
                } catch {
                    guard !Task.isCancelled else { return }
                    self?.error = "The chat didn't load: \(error.localizedDescription)"
                    try? await Task.sleep(nanoseconds: 8_000_000_000)
                    next = token
                }
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        videoId = nil
    }
}

struct LiveChatPanel: View {
    @Environment(\.theme) private var theme
    let chat: LiveChatModel
    let replay: Bool
    @State private var open = true

    var body: some View {
        let c = theme.colors
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button { withAnimation(theme.ease) { open.toggle() } } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "bubble.left.and.bubble.right.fill").foregroundStyle(c.accent)
                        if chat.modes.count < 2 {
                            Text(replay ? "Chat replay" : "Live chat").font(KFont.titleSmall).foregroundStyle(c.ink)
                        }
                    }
                }
                .buttonStyle(.plain)
                if chat.modes.count > 1 {
                    // As in YouTube: Top chat (spam left out) or Live chat (everything).
                    Menu {
                        ForEach(chat.modes) { mode in
                            Button { chat.select(mode) } label: {
                                if mode.title == chat.mode {
                                    Label(mode.title, systemImage: "checkmark")
                                } else {
                                    Text(mode.title)
                                }
                                if let subtitle = mode.subtitle { Text(subtitle) }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(chat.mode ?? (replay ? "Chat replay" : "Live chat")).font(KFont.titleSmall).foregroundStyle(c.ink)
                            Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold)).foregroundStyle(c.ink3)
                        }
                        .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Chat mode: \(chat.mode ?? "")")
                }
                Button { withAnimation(theme.ease) { open.toggle() } } label: {
                    HStack {
                        Spacer(minLength: 0)
                        Image(systemName: open ? "chevron.up" : "chevron.down").foregroundStyle(c.ink3)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(open ? "Hide the chat" : "Show the chat")
            }
            if open {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            ForEach(chat.messages) { message in
                                ChatRow(message: message).id(message.id)
                            }
                            if chat.messages.isEmpty {
                                Text(chat.error ?? "Waiting for messages…")
                                    .font(KFont.labelMedium).foregroundStyle(c.ink3)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 260)
                    .onChange(of: chat.messages.last?.id) { _, last in
                        guard let last else { return }
                        withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(last, anchor: .bottom) }
                    }
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(c.elevated))
    }
}

/** A live stream without a chat: YouTube's reason, where the chat would be. */
struct LiveChatNotice: View {
    @Environment(\.theme) private var theme
    let text: String

    var body: some View {
        let c = theme.colors
        HStack(spacing: 8) {
            Image(systemName: "bubble.left.and.bubble.right").foregroundStyle(c.ink3)
            Text(text).font(KFont.labelMedium).foregroundStyle(c.ink3)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(c.elevated))
    }
}

private struct ChatRow: View {
    @Environment(\.theme) private var theme
    let message: ChatMessage

    var body: some View {
        let c = theme.colors
        HStack(alignment: .top, spacing: 8) {
            Avatar(url: message.avatar, name: message.author, size: 22)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(message.author).font(KFont.labelMedium).foregroundStyle(message.badge != nil ? c.accent : c.ink3).lineLimit(1)
                    if let amount = message.amount {
                        Text(amount).font(KFont.labelSmall.weight(.bold)).foregroundStyle(.black)
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(Capsule().fill(Color(argb: 0xFFCA28)))
                    }
                }
                if !message.text.isEmpty {
                    Text(message.text).font(KFont.bodySmall).foregroundStyle(c.ink)
                }
            }
        }
    }
}
