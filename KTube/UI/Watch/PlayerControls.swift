import SwiftUI
import UIKit

/** The controls over the video: close, captions and settings on top; previous, play, next in the middle; time and the seek bar below. */
struct PlayerControls: View {
    @Environment(\.theme) private var theme
    let fullscreen: Bool
    var edges = EdgeInsets()

    var body: some View {
        let player = AppModel.shared.player
        ZStack {
            Color.black.opacity(player.controlsVisible || player.ended || player.error != nil ? 0.42 : 0)
                .allowsHitTesting(false)

            if let error = player.error, !ScreenshotContent.isActive {
                ErrorPanel(message: error)
            } else if player.ended, let next = player.nextVideo, let countdown = player.upNextCountdown {
                UpNextPanel(video: next, countdown: countdown)
            } else {
                CenterButtons()
            }

            if player.controlsVisible || player.ended || player.error != nil {
                VStack(spacing: 0) {
                    TopBar(fullscreen: fullscreen)
                    Spacer(minLength: 0)
                    BottomBar(fullscreen: fullscreen)
                }
                .padding(.horizontal, fullscreen ? 20 : 6)
                .padding(.top, (fullscreen ? 10 : 2) + edges.top)
                .padding(.bottom, (fullscreen ? 14 : 0) + edges.bottom)
            }
        }
    }
}

private struct TopBar: View {
    let fullscreen: Bool

    var body: some View {
        let model = AppModel.shared
        let player = model.player
        HStack(spacing: 4) {
            ControlButton(icon: "chevron.down", label: fullscreen ? "Exit Full Screen" : "Minimize") {
                if fullscreen { player.exitFullscreen() } else { player.minimize() }
            }
            if fullscreen {
                VStack(alignment: .leading, spacing: 1) {
                    Text(player.video?.title ?? "")
                        .font(KFont.titleSmall)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if let channel = player.video?.channelName {
                        Text(channel).font(KFont.labelSmall).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 0)
            if player.playingOffline {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.8))
                    .padding(.horizontal, 6)
                    .accessibilityLabel("Playing the downloaded copy")
            }
            RoutePicker()
                .frame(width: 40, height: 40)
            if !player.captionTracks.isEmpty {
                ControlButton(icon: player.captionTrack == nil ? "captions.bubble" : "captions.bubble.fill", label: "Captions") {
                    if player.captionTrack != nil {
                        player.selectCaptions(nil)
                    } else {
                        let language = model.settings.settings.captionLanguage
                        let pick = player.captionTracks.first { $0.languageCode == language } ?? player.captionTracks.first
                        player.selectCaptions(pick)
                    }
                }
            }
            if player.canPiP {
                ControlButton(icon: "pip.enter", label: "Picture in Picture") { player.togglePiP() }
            }
            ControlButton(icon: "gearshape", label: "Settings") {
                model.ui.playerSettingsOpen = true
            }
        }
    }
}

private struct CenterButtons: View {
    var body: some View {
        let player = AppModel.shared.player
        let show = player.controlsVisible || player.ended
        HStack(spacing: 46) {
            ControlButton(icon: "backward.end.fill", size: 26, label: "Previous") { player.playPrevious() }
                .opacity(show ? 1 : 0)
            ZStack {
                if (player.buffering || player.loading) && !player.ended {
                    ProgressView()
                        .controlSize(.large)
                        .tint(.white)
                } else if show {
                    ControlButton(
                        icon: player.ended ? "arrow.counterclockwise" : (player.isPlaying ? "pause.fill" : "play.fill"),
                        size: 40,
                        label: player.isPlaying ? "Pause" : "Play"
                    ) {
                        player.togglePlay()
                        player.touchedControls()
                    }
                }
            }
            .frame(width: 64, height: 64)
            ControlButton(icon: "forward.end.fill", size: 26, label: "Next") { player.playNext() }
                .opacity(show && player.nextVideo != nil ? 1 : (show ? 0.4 : 0))
                .disabled(player.nextVideo == nil)
        }
    }
}

private struct BottomBar: View {
    @Environment(\.theme) private var theme
    let fullscreen: Bool
    @State private var scrubbing: Double?

    var body: some View {
        let model = AppModel.shared
        let player = model.player
        let shownTime = scrubbing ?? player.time
        VStack(spacing: fullscreen ? 8 : 2) {
            HStack(spacing: 8) {
                if player.video?.isLive == true {
                    Text("LIVE")
                        .font(.system(size: 11, weight: .heavy))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 3).fill(Color(argb: 0xE5322D)))
                } else {
                    Text("\(Format.clock(shownTime)) / \(Format.clock(player.duration))")
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white)
                        .fixedSize()
                }
                if let chapter = player.currentChapter, player.video?.isLive != true {
                    ChapterSkipper(chapter: chapter, fullscreen: fullscreen)
                }
                Spacer(minLength: 0)
                if fullscreen {
                    ControlButton(icon: "scissors", size: 17, label: "Clip") { model.ui.clipOpen = true }
                    if let video = player.video, !model.downloads.isDownloaded(video.id) {
                        ControlButton(icon: "arrow.down.circle", size: 17, label: "Download") { model.ui.downloadVideo = video }
                    }
                    ControlButton(icon: player.zoomToFill ? "arrow.down.right.and.arrow.up.left.rectangle" : "arrow.up.left.and.arrow.down.right.rectangle", size: 17, label: "Zoom") {
                        player.zoomToFill.toggle()
                    }
                }
                ControlButton(icon: fullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", size: 17, label: fullscreen ? "Exit Full Screen" : "Full Screen") {
                    player.toggleFullscreen()
                }
            }
            .padding(.horizontal, fullscreen ? 0 : 8)
            SeekBar(scrubbing: $scrubbing, fullscreen: fullscreen)
        }
    }
}

/**
 * The chapter playing, between buttons to the previous and next chapter.
 * Back goes to the start of this chapter, or to the one before within its
 * first seconds; the title opens the description with every chapter.
 */
private struct ChapterSkipper: View {
    let chapter: Chapter
    let fullscreen: Bool

    var body: some View {
        let player = AppModel.shared.player
        let hasNext = player.nextChapter != nil
        HStack(spacing: 0) {
            skipButton(icon: "chevron.left", label: "Previous chapter") { player.skipToPreviousChapter() }
            Button {
                Haptics.tap()
                AppModel.shared.ui.descriptionOpen = true
            } label: {
                Text(chapter.title)
                    .font(KFont.labelMedium)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .frame(maxWidth: fullscreen ? 320 : 150, minHeight: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            .accessibilityLabel("Chapter: \(chapter.title)")
            .accessibilityHint("Shows every chapter")
            skipButton(icon: "chevron.right", label: "Next chapter") { player.skipToNextChapter() }
                .opacity(hasNext ? 1 : 0.35)
                .disabled(!hasNext)
        }
        .background(Capsule().fill(.black.opacity(0.32)))
    }

    private func skipButton(icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
            AppModel.shared.player.touchedControls()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel(label)
    }
}

/** A white icon button over the video. */
struct ControlButton: View {
    let icon: String
    var size: CGFloat = 19
    let label: String
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
            AppModel.shared.player.touchedControls()
        } label: {
            Image(systemName: icon)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.4), radius: 3)
                .frame(width: max(40, size + 22), height: max(40, size + 22))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel(label)
    }
}

// -------------------------------------------------------------- seeking --

/**
 * The seek bar: what's played, what's loaded, SponsorBlock's segments in
 * green, gaps between chapters. Drag along it to scrub, with a preview of
 * the picture at that point above your finger.
 */
struct SeekBar: View {
    @Environment(\.theme) private var theme
    @Binding var scrubbing: Double?
    let fullscreen: Bool

    var body: some View {
        let player = AppModel.shared.player
        let duration = max(player.duration, 1)
        let shown = scrubbing ?? player.time
        GeometryReader { proxy in
            let width = proxy.size.width
            let barHeight: CGFloat = scrubbing != nil ? 6 : 3
            ZStack(alignment: .leading) {
                if scrubbing != nil, let heat = player.details?.heatmap, !heat.isEmpty {
                    // "Most replayed", over the bar while scrubbing, as in YouTube.
                    HeatmapGraph(points: heat, duration: duration)
                        .frame(height: 30)
                        .offset(y: -22)
                }
                Capsule().fill(.white.opacity(0.28)).frame(height: barHeight)
                Capsule().fill(.white.opacity(0.45))
                    .frame(width: width * CGFloat(min(1, player.buffered / duration)), height: barHeight)
                ForEach(player.segments, id: \.uuid) { segment in
                    Rectangle()
                        .fill(Color(argb: 0x00D400).opacity(0.85))
                        .frame(width: max(2, width * CGFloat((segment.end - segment.start) / duration)), height: barHeight)
                        .offset(x: width * CGFloat(segment.start / duration))
                }
                Capsule().fill(theme.colors.accent)
                    .frame(width: width * CGFloat(min(1, shown / duration)), height: barHeight)
                ForEach(Array((player.details?.chapters ?? []).dropFirst().enumerated()), id: \.offset) { _, chapter in
                    Rectangle()
                        .fill(.black.opacity(0.7))
                        .frame(width: 2, height: barHeight)
                        .offset(x: width * CGFloat(chapter.start / duration) - 1)
                }
                Circle()
                    .fill(theme.colors.accent)
                    .frame(width: scrubbing != nil ? 18 : 12, height: scrubbing != nil ? 18 : 12)
                    .offset(x: width * CGFloat(min(1, shown / duration)) - (scrubbing != nil ? 9 : 6))
            }
            .frame(height: 30)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if scrubbing == nil { Haptics.select() }
                        scrubbing = Double(max(0, min(1, value.location.x / width))) * duration
                        player.touchedControls()
                    }
                    .onEnded { value in
                        let target = Double(max(0, min(1, value.location.x / width))) * duration
                        player.seek(to: target)
                        scrubbing = nil
                        player.touchedControls()
                    }
            )
            .overlay(alignment: .topLeading) {
                if let scrubbing {
                    ScrubPreview(time: scrubbing, fullscreen: fullscreen)
                        .position(x: min(max(width * CGFloat(scrubbing / duration), 90), width - 90), y: fullscreen ? -70 : -48)
                        .allowsHitTesting(false)
                }
            }
        }
        .frame(height: 30)
        .disabled(player.video?.isLive == true && player.duration <= 0)
        .accessibilityElement()
        .accessibilityLabel("Position")
        .accessibilityValue("\(Format.clock(shown)) of \(Format.clock(player.duration))")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: player.seek(by: 10)
            case .decrement: player.seek(by: -10)
            @unknown default: break
            }
        }
    }
}

/** The picture at the point being scrubbed to, from the video's storyboard, with the time and chapter. */
private struct ScrubPreview: View {
    let time: Double
    let fullscreen: Bool

    var body: some View {
        let player = AppModel.shared.player
        let chapter = player.details?.chapters.last { $0.start <= time }
        VStack(spacing: 4) {
            if let board = player.stream?.storyboard, let frame = board.frame(at: time) {
                StoryboardFrame(url: frame.url, column: frame.column, row: frame.row, board: board, width: fullscreen ? 180 : 140)
            }
            Text(chapter.map { "\($0.title) · \(Format.clock(time))" } ?? Format.clock(time))
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(.black.opacity(0.7)))
        }
        .frame(width: 180)
    }
}

/** One picture cut out of a storyboard sheet. */
struct StoryboardFrame: View {
    let url: URL
    let column: Int
    let row: Int
    let board: Storyboard
    let width: CGFloat
    @State private var sheet: UIImage?
    @State private var loadedURL: URL?

    var body: some View {
        let height = width * CGFloat(board.height) / CGFloat(max(1, board.width))
        ZStack(alignment: .topLeading) {
            Color.black
            if let sheet, loadedURL == url {
                let scale = width / CGFloat(board.width)
                Image(uiImage: sheet)
                    .resizable()
                    .frame(width: CGFloat(board.width * board.columns) * scale, height: CGFloat(board.height * board.rows) * scale)
                    .offset(x: -CGFloat(column) * width, y: -CGFloat(row) * height)
            }
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(.white.opacity(0.8), lineWidth: 1.5))
        .task(id: url) {
            let image = await ImageLoader.shared.image(url, pixelSize: board.width * max(board.columns, board.rows))
            sheet = image
            loadedURL = url
        }
    }
}

// --------------------------------------------------------------- panels --

private struct ErrorPanel: View {
    let message: String

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 28))
                .foregroundStyle(.white)
            Text(message)
                .font(KFont.bodyMedium)
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .lineLimit(4)
            Button("Try Again") { AppModel.shared.player.retry() }
                .font(KFont.labelLarge)
                .foregroundStyle(.black)
                .padding(.horizontal, 16)
                .frame(height: 34)
                .background(Capsule().fill(.white))
        }
        .padding(24)
    }
}

/** Autoplay: the next video, counting down, with a way to stop it. */
private struct UpNextPanel: View {
    let video: VideoItem
    let countdown: Int

    var body: some View {
        let player = AppModel.shared.player
        VStack(spacing: 10) {
            Text("Up next in \(countdown)")
                .font(KFont.labelLarge)
                .foregroundStyle(.white.opacity(0.85))
            HStack(spacing: 10) {
                RemoteImage(url: video.thumbnailURL, pixelSize: 320)
                    .frame(width: 96, height: 54)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                Text(video.title)
                    .font(KFont.labelLarge)
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .frame(maxWidth: 200, alignment: .leading)
            }
            HStack(spacing: 10) {
                Button("Cancel") { player.cancelCountdown() }
                    .font(KFont.labelLarge)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .frame(height: 34)
                    .background(Capsule().fill(.white.opacity(0.2)))
                Button("Play Now") { player.playNext() }
                    .font(KFont.labelLarge)
                    .foregroundStyle(.black)
                    .padding(.horizontal, 16)
                    .frame(height: 34)
                    .background(Capsule().fill(.white))
            }
        }
        .padding(16)
    }
}
