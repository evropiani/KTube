import AVKit
import SwiftUI
import UIKit

/**
 * The player over the app, in its three shapes, as in YouTube: the watch
 * page (video on top, details below), the mini player above the tab bar,
 * and full screen. Drag the video down and it shrinks into the mini player;
 * drag the mini player up and it grows back; swipe the video up for full
 * screen and down again to leave it.
 */
struct WatchOverlay: View {
    @Environment(\.theme) private var theme
    let miniFrame: CGRect?

    /** Dragging the watch page down, toward the mini player. */
    @State private var dragDown: CGFloat = 0
    /** Pulling the video up, toward full screen. */
    @State private var pullUp: CGFloat = 0
    /** In full screen, pulling the video down to leave it. */
    @State private var pullDown: CGFloat = 0
    /** Dragging the mini player: up to open it, down to close it. */
    @State private var miniDrag: CGFloat = 0

    var body: some View {
        let player = AppModel.shared.player
        if player.presentation != .hidden {
            GeometryReader { outer in
                let insets = outer.safeAreaInsets
                GeometryReader { proxy in
                    stage(full: proxy.size, insets: insets)
                }
                .ignoresSafeArea()
            }
            .transition(.move(edge: .bottom))
            .modifier(WatchSheets())
        }
    }

    private func clamp(_ v: CGFloat) -> CGFloat { min(1, max(0, v)) }

    private func lerp(_ a: CGRect, _ b: CGRect, _ t: CGFloat) -> CGRect {
        CGRect(
            x: a.minX + (b.minX - a.minX) * t,
            y: a.minY + (b.minY - a.minY) * t,
            width: a.width + (b.width - a.width) * t,
            height: a.height + (b.height - a.height) * t
        )
    }

    private func miniRect(full: CGSize, insets: EdgeInsets) -> CGRect {
        if let miniFrame, miniFrame.width > 0 { return miniFrame }
        return CGRect(x: 14, y: full.height - insets.bottom - 72 - MiniPlayer.height - 10, width: full.width - 28, height: MiniPlayer.height)
    }

    /** The video on the watch page: across the top, as tall as its shape needs, up to half the screen. */
    static func pageVideoHeight(width: CGFloat, height: CGFloat, aspect: CGFloat) -> CGFloat {
        let natural = width / max(0.4, aspect)
        return min(max(natural, width * 9 / 16), height * 0.5)
    }

    @ViewBuilder
    private func stage(full: CGSize, insets: EdgeInsets) -> some View {
        let player = AppModel.shared.player
        let expanded = player.presentation == .expanded
        let fullscreen = player.fullscreen && expanded
        let mini = miniRect(full: full, insets: insets)
        let travel = max(220, mini.minY - insets.top)
        let t: CGFloat = expanded ? clamp(dragDown / travel) : clamp(1 - max(0, -miniDrag) / travel)
        let videoHeight = Self.pageVideoHeight(width: full.width, height: full.height, aspect: player.videoAspect)
        let page = CGRect(x: 0, y: insets.top, width: full.width, height: videoHeight)
        let miniVideoHeight = mini.height - 12
        let miniVideo = CGRect(x: mini.minX + 6, y: mini.minY + 6, width: miniVideoHeight * 16 / 9, height: miniVideoHeight)
        let videoRect = fullscreen ? CGRect(origin: .zero, size: full) : lerp(page, miniVideo, t)
        let pull: CGFloat = fullscreen ? 1 - min(0.12, pullDown / 1600) : 1 + min(0.06, pullUp / 1400)
        let closing = expanded ? 0 : max(0, miniDrag)

        ZStack(alignment: .topLeading) {
            if fullscreen {
                Color.black
                    .frame(width: full.width, height: full.height)
            } else {
                // The watch page, sliding down and fading as it goes into the mini player.
                WatchPage(videoHeight: videoHeight, topInset: insets.top, bottomInset: insets.bottom)
                    .frame(width: full.width, height: full.height)
                    .offset(y: t * travel)
                    .opacity(Double(clamp(1 - t * 1.4)))
                    .allowsHitTesting(expanded && dragDown == 0)

                if t > 0.02 {
                    MiniPlayer(closing: closing)
                        .frame(width: mini.width, height: mini.height)
                        .offset(x: mini.minX, y: mini.minY + closing)
                        .opacity(Double(clamp((t - 0.55) / 0.45)) * Double(clamp(1 - closing / 90)))
                        .gesture(miniGesture(travel: travel))
                        .allowsHitTesting(!expanded)
                }
            }

            ZStack {
                PlayerLayerView(model: player)
                // CI's screenshots: YouTube turns the build machines away, so show the poster.
                if ScreenshotContent.isActive, player.error != nil, let video = player.video {
                    RemoteImage(url: video.thumbnailURL, pixelSize: 1280)
                }
            }
                .frame(width: videoRect.width, height: videoRect.height)
                .clipShape(RoundedRectangle(cornerRadius: 10 * t, style: .continuous))
                .scaleEffect(pull)
                .offset(x: videoRect.minX, y: videoRect.minY + closing)
                .opacity(Double(clamp(1 - closing / 90)))
                .allowsHitTesting(false)
                .accessibilityHidden(true)

            if expanded {
                // Full screen with the phone upright: the controls keep clear of the
                // Dynamic Island and the home bar.
                let upright = fullscreen && full.height > full.width
                // In landscape full screen the sides of the video set brightness and volume.
                let sides = fullscreen && full.width > full.height
                PlayerSurface(fullscreen: fullscreen, compact: !fullscreen, edges: upright ? EdgeInsets(top: insets.top, leading: 0, bottom: insets.bottom, trailing: 0) : EdgeInsets(), sides: sides, onPan: { phase in
                    handlePan(phase, fullscreen: fullscreen, travel: travel)
                })
                .frame(width: videoRect.width, height: videoRect.height)
                .scaleEffect(pull)
                .offset(x: videoRect.minX, y: videoRect.minY)
                .opacity(Double(clamp(1 - t * 3)))
            } else {
                // The picture in the mini player opens the page too.
                Color.clear
                    .contentShape(Rectangle())
                    .frame(width: videoRect.width, height: videoRect.height)
                    .offset(x: videoRect.minX, y: videoRect.minY)
                    .onTapGesture { AppModel.shared.player.expand() }
                    .gesture(miniGesture(travel: travel))
                    .accessibilityLabel("Open the player")
                    .accessibilityAddTraits(.isButton)
            }
        }
        .frame(width: full.width, height: full.height, alignment: .topLeading)
    }

    // --------------------------------------------------------------- drags --

    enum PanPhase {
        case changed(CGFloat)
        case ended(CGFloat, CGFloat)
    }

    private func handlePan(_ phase: PanPhase, fullscreen: Bool, travel: CGFloat) {
        let player = AppModel.shared.player
        let spring: Animation? = theme.reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.86)
        switch phase {
        case .changed(let dy):
            if fullscreen {
                pullDown = max(0, dy)
            } else if dy >= 0 {
                pullUp = 0
                dragDown = dy
            } else {
                dragDown = 0
                pullUp = -dy
            }
        case .ended(let dy, let velocity):
            if fullscreen {
                if dy > 70 || velocity > 700 {
                    withAnimation(spring) {
                        player.exitFullscreen()
                        pullDown = 0
                    }
                } else {
                    withAnimation(spring) { pullDown = 0 }
                }
            } else if dy >= 0 {
                if dy > min(140, travel * 0.3) || velocity > 900 {
                    Haptics.tap()
                    withAnimation(spring) {
                        player.minimize()
                        dragDown = 0
                    }
                } else {
                    withAnimation(spring) { dragDown = 0 }
                }
            } else {
                if -dy > 50 || velocity < -600 {
                    Haptics.tap()
                    withAnimation(spring) {
                        player.enterFullscreen()
                        pullUp = 0
                    }
                } else {
                    withAnimation(spring) { pullUp = 0 }
                }
            }
        }
    }

    private func miniGesture(travel: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .onChanged { value in
                miniDrag = value.translation.height
            }
            .onEnded { value in
                let player = AppModel.shared.player
                let spring: Animation? = theme.reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.86)
                let dy = value.translation.height
                let predicted = value.predictedEndTranslation.height
                if dy < -50 || predicted < -160 {
                    withAnimation(spring) {
                        player.expand()
                        miniDrag = 0
                    }
                } else if dy > 36 || predicted > 120 {
                    withAnimation(theme.ease) { miniDrag = 120 }
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 220_000_000)
                        player.close()
                        miniDrag = 0
                    }
                } else {
                    withAnimation(spring) { miniDrag = 0 }
                }
            }
    }
}

// ---------------------------------------------------------------- mini --

/** The mini player above the tab bar: the video (drawn by the overlay), title, play and close. */
struct MiniPlayer: View {
    static let height: CGFloat = 64
    @Environment(\.theme) private var theme
    var closing: CGFloat = 0

    var body: some View {
        let player = AppModel.shared.player
        let c = theme.colors
        let videoWidth = (Self.height - 12) * 16 / 9
        HStack(spacing: 10) {
            Color.clear.frame(width: videoWidth + 6)
            VStack(alignment: .leading, spacing: 2) {
                Text(player.video?.title ?? "")
                    .font(KFont.labelLarge)
                    .foregroundStyle(c.ink)
                    .lineLimit(1)
                Text(player.video?.channelName ?? "")
                    .font(KFont.labelSmall)
                    .foregroundStyle(c.ink3)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Button {
                Haptics.tap()
                player.togglePlay()
            } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : (player.ended ? "arrow.counterclockwise" : "play.fill"))
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(c.ink)
                    .frame(width: 40, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
            Button {
                Haptics.tap()
                withAnimation(theme.ease) { player.close() }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(c.ink)
                    .frame(width: 40, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            .accessibilityLabel("Close")
        }
        .padding(.trailing, 6)
        .frame(height: Self.height)
        .overlay(alignment: .bottom) {
            if player.duration > 0 {
                GeometryReader { proxy in
                    Rectangle()
                        .fill(c.accent)
                        .frame(width: proxy.size.width * CGFloat(min(1, player.time / player.duration)), height: 2)
                }
                .frame(height: 2)
                .padding(.horizontal, 14)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onTapGesture { AppModel.shared.player.expand() }
        .kGlass(RoundedRectangle(cornerRadius: 16, style: .continuous), interactive: true)
        .accessibilityElement(children: .contain)
    }
}

// ------------------------------------------------------------- surface --

/** The video's own layer of touch: taps, double taps, holds, swipes and pinches, and the controls. */
struct PlayerSurface: View {
    @Environment(\.theme) private var theme
    let fullscreen: Bool
    var compact = true
    /** Room kept free at the screen's edges, in full screen with the phone upright. */
    var edges = EdgeInsets()
    /** Landscape full screen: swipes on the left set the brightness, on the right the volume. */
    var sides = false
    let onPan: (WatchOverlay.PanPhase) -> Void
    @State private var feedback: SeekFeedback?

    struct SeekFeedback: Equatable {
        var side: Int
        var seconds: Int
        var token = UUID()
    }

    var body: some View {
        let player = AppModel.shared.player
        ZStack {
            GestureSurface(
                onTap: {
                    withAnimation(theme.ease) { player.toggleControls() }
                },
                onSeekTap: { side in seekTap(side) },
                onLongPress: { began in
                    if began { player.beginBoost() } else { player.endBoost() }
                },
                onPan: { state, dy, vy in
                    switch state {
                    case .changed: onPan(.changed(dy))
                    case .ended, .cancelled, .failed: onPan(.ended(dy, vy))
                    default: break
                    }
                },
                sides: sides,
                onSide: { kind, state, change in
                    let controls = ScreenControls.shared
                    switch state {
                    case .began:
                        controls.begin(kind)
                        if player.controlsVisible {
                            withAnimation(theme.ease) { player.toggleControls() }
                        }
                    case .changed:
                        controls.move(kind, by: Double(change))
                    case .ended, .cancelled, .failed:
                        controls.end()
                    default:
                        break
                    }
                },
                onPinch: { scale in
                    guard fullscreen else { return }
                    withAnimation(theme.ease) {
                        if scale > 1.08 { player.zoomToFill = true } else if scale < 0.93 { player.zoomToFill = false }
                    }
                }
            )

            CaptionsView(fullscreen: fullscreen)
                .padding(.bottom, edges.bottom)
                .allowsHitTesting(false)

            // The creator's end screen, under the controls while they show.
            if !player.controlsVisible || player.ended {
                EndscreenView()
            }
            CardTeaserView(fullscreen: fullscreen)
                .padding(.top, edges.top)

            if let feedback {
                SeekRipple(feedback: feedback)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }

            if sides {
                // The system's volume slider, out of sight, and the level while it changes.
                SystemVolumeSlider()
                    .frame(width: 2, height: 2)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                ScreenLevelView()
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, 22)
                    .allowsHitTesting(false)
            }

            if player.boosted {
                Label("2×", systemImage: "forward.fill")
                    .font(KFont.labelLarge)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background(Capsule().fill(.black.opacity(0.6)))
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, (fullscreen ? 24 : 10) + edges.top)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }

            if player.error != nil || player.ended || player.loading || player.controlsVisible {
                PlayerControls(fullscreen: fullscreen, edges: edges)
                    .transition(.opacity)
            } else if !fullscreen, player.duration > 0 {
                // Controls hidden: a thin line along the bottom still shows how far it is.
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(.white.opacity(0.25))
                        Rectangle().fill(theme.colors.accent).frame(width: proxy.size.width * CGFloat(min(1, player.time / max(1, player.duration))))
                    }
                    .frame(height: 2)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                }
                .allowsHitTesting(false)
            }
        }
        .animation(theme.ease, value: player.boosted)
        .animation(.easeOut(duration: 0.25), value: ScreenControls.shared.shown)
        // Out of landscape full screen: the user's own brightness again.
        .onChange(of: sides) { _, on in
            if !on { ScreenControls.shared.putBack() }
        }
        .clipped()
    }

    private func seekTap(_ side: Int) {
        let player = AppModel.shared.player
        let step = theme.settings.doubleTapSeconds
        guard player.duration > 0 else { return }
        player.seek(by: Double(side * step))
        Haptics.tap()
        let total = (feedback?.side == side ? feedback!.seconds : 0) + step
        let token = UUID()
        withAnimation(.easeOut(duration: 0.15)) {
            feedback = SeekFeedback(side: side, seconds: total, token: token)
            player.controlsVisible = false
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 750_000_000)
            if feedback?.token == token {
                withAnimation(.easeOut(duration: 0.3)) { feedback = nil }
            }
        }
    }
}

/** The half circle on the side that was double-tapped, with how far it went. */
private struct SeekRipple: View {
    let feedback: PlayerSurface.SeekFeedback

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width * 0.42
            let forward = feedback.side > 0
            ZStack {
                Ellipse()
                    .fill(.white.opacity(0.16))
                    .frame(width: width * 2, height: proxy.size.height * 1.6)
                    .offset(x: forward ? width : -width)
                VStack(spacing: 4) {
                    Image(systemName: forward ? "forward.fill" : "backward.fill")
                        .font(.system(size: 22, weight: .bold))
                    Text("\(feedback.seconds) seconds")
                        .font(KFont.labelMedium)
                }
                .foregroundStyle(.white)
                .offset(x: forward ? width * 0.45 : -width * 0.45)
            }
            .frame(width: width, height: proxy.size.height)
            .clipped()
            .frame(maxWidth: .infinity, alignment: forward ? .trailing : .leading)
        }
    }
}

/** The words of the captions, over the bottom of the picture. */
private struct CaptionsView: View {
    let fullscreen: Bool

    var body: some View {
        let player = AppModel.shared.player
        let settings = AppModel.shared.settings.settings
        if let cue = player.cue, !cue.text.isEmpty {
            Text(cue.text)
                .font(.system(size: settings.captionSize.points * (fullscreen ? 1.3 : 1), weight: .medium))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .shadow(color: .black.opacity(settings.captionBackground ? 0 : 0.9), radius: 2, x: 0, y: 1)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 4).fill(.black.opacity(settings.captionBackground ? 0.72 : 0)))
                .frame(maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, player.controlsVisible ? (fullscreen ? 96 : 44) : (fullscreen ? 30 : 12))
                .padding(.horizontal, 16)
                .animation(.easeOut(duration: 0.2), value: player.controlsVisible)
        }
    }
}

/**
 * The touches on the video, handled by UIKit so they don't fight each other:
 * a tap shows or hides the controls; double taps on the sides seek (more taps
 * go further); pressing and holding plays at 2×; vertical swipes go to the
 * mini player or full screen; pinching fills the screen. In landscape full
 * screen ([sides]), swipes that start on the left third set the brightness and
 * on the right third the volume; the middle still swipes full screen away.
 */
struct GestureSurface: UIViewRepresentable {
    var onTap: () -> Void
    var onSeekTap: (Int) -> Void
    var onLongPress: (Bool) -> Void
    var onPan: (UIGestureRecognizer.State, CGFloat, CGFloat) -> Void
    var sides = false
    /** A side swipe: what it sets, its state, and how far it went as a share of the range (up is more). */
    var onSide: (ScreenControls.Kind, UIGestureRecognizer.State, CGFloat) -> Void = { _, _, _ in }
    var onPinch: (CGFloat) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        let coordinator = context.coordinator
        let tap = UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.tap(_:)))
        let hold = UILongPressGestureRecognizer(target: coordinator, action: #selector(Coordinator.hold(_:)))
        hold.minimumPressDuration = 0.45
        hold.allowableMovement = 14
        let pan = UIPanGestureRecognizer(target: coordinator, action: #selector(Coordinator.pan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = coordinator
        let pinch = UIPinchGestureRecognizer(target: coordinator, action: #selector(Coordinator.pinch(_:)))
        for recognizer in [tap, hold, pan, pinch] as [UIGestureRecognizer] { view.addGestureRecognizer(recognizer) }
        view.isAccessibilityElement = true
        view.accessibilityLabel = "Video"
        view.accessibilityHint = "Double-tap to show the controls."
        view.accessibilityTraits = .allowsDirectInteraction
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.parent = self
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: GestureSurface
        private var lastTap: (time: CFTimeInterval, side: Int)?
        private var seekingUntil: CFTimeInterval = 0
        private var pending: DispatchWorkItem?
        /** What the swipe under way sets, when it began on a side. */
        private var side: ScreenControls.Kind?

        init(_ parent: GestureSurface) {
            self.parent = parent
        }

        @objc func tap(_ recognizer: UITapGestureRecognizer) {
            guard let view = recognizer.view, view.bounds.width > 0 else { return }
            let x = recognizer.location(in: view).x / view.bounds.width
            let side = x < 0.38 ? -1 : (x > 0.62 ? 1 : 0)
            let now = CACurrentMediaTime()
            // Already seeking: every tap on a side goes further.
            if side != 0, now < seekingUntil {
                pending?.cancel()
                seekingUntil = now + 0.75
                parent.onSeekTap(side)
                return
            }
            if side != 0, let last = lastTap, last.side == side, now - last.time < 0.3 {
                pending?.cancel()
                lastTap = nil
                seekingUntil = now + 0.75
                parent.onSeekTap(side)
                return
            }
            lastTap = (now, side)
            pending?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.parent.onTap() }
            pending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + (side == 0 ? 0 : 0.27), execute: work)
        }

        @objc func hold(_ recognizer: UILongPressGestureRecognizer) {
            switch recognizer.state {
            case .began: parent.onLongPress(true)
            case .ended, .cancelled, .failed: parent.onLongPress(false)
            default: break
            }
        }

        @objc func pan(_ recognizer: UIPanGestureRecognizer) {
            if recognizer.state == .began {
                side = nil
                if parent.sides, let view = recognizer.view, view.bounds.width > 0 {
                    // Where the finger first touched: the swipe is only recognized a little later.
                    let x = (recognizer.location(in: view).x - recognizer.translation(in: view).x) / view.bounds.width
                    if x < 1.0 / 3 { side = .brightness } else if x > 2.0 / 3 { side = .volume }
                }
            }
            if let side, let view = recognizer.view {
                // The whole range in about four fifths of the screen's height.
                let range = max(160, view.bounds.height * 0.8)
                parent.onSide(side, recognizer.state, -recognizer.translation(in: view).y / range)
                if recognizer.state == .ended || recognizer.state == .cancelled || recognizer.state == .failed {
                    self.side = nil
                }
                return
            }
            // Measured on the screen: the video itself moves under the finger.
            let dy = recognizer.translation(in: nil).y
            let vy = recognizer.velocity(in: nil).y
            parent.onPan(recognizer.state, dy, vy)
        }

        @objc func pinch(_ recognizer: UIPinchGestureRecognizer) {
            if recognizer.state == .ended { parent.onPinch(recognizer.scale) }
        }

        /** Only vertical swipes: sideways ones are left alone. */
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let v = pan.velocity(in: pan.view)
            return abs(v.y) > abs(v.x) * 1.2
        }
    }
}

/** The AirPlay button. */
struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .white
        view.activeTintColor = UIColor(red: 1, green: 0.48, blue: 0.24, alpha: 1)
        view.prioritizesVideoDevices = true
        return view
    }

    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}
