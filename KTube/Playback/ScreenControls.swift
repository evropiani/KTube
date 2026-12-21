import AVFoundation
import MediaPlayer
import SwiftUI
import UIKit

/**
 * Brightness and volume, swiped up and down on the sides of the video in
 * landscape full screen, as in YouTube: the left side for brightness, the right
 * for volume.
 *
 * iOS keeps a brightness an app sets until the phone locks, in every other app
 * too, so the one the user had comes back when full screen ends, the player
 * closes or KTube leaves the screen.
 *
 * iOS gives apps no way to set the volume themselves: it goes through the
 * system's own volume slider (MPVolumeView), kept out of sight in landscape full
 * screen. While it is there, iOS also leaves out its own volume display, so the
 * volume buttons show KTube's instead.
 */
@MainActor
@Observable
final class ScreenControls {
    static let shared = ScreenControls()

    enum Kind: Equatable {
        case brightness
        case volume
    }

    /** What the level display shows, if anything. */
    private(set) var shown: Kind?
    /** The level it shows, from 0 to 1. */
    private(set) var level: Double = 0

    @ObservationIgnored private var usersBrightness: CGFloat?
    @ObservationIgnored private var startLevel: Double = 0
    @ObservationIgnored private var swiping = false
    @ObservationIgnored private var hideTask: Task<Void, Never>?
    @ObservationIgnored private weak var volumeView: MPVolumeView?
    @ObservationIgnored private var volumeWatch: NSKeyValueObservation?

    private init() {
        NotificationCenter.default.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.putBack() }
        }
    }

    // -------------------------------------------------------------- swipes --

    /** A swipe on one side began. */
    func begin(_ kind: Kind) {
        swiping = true
        hideTask?.cancel()
        switch kind {
        case .brightness:
            guard let screen else { return }
            if usersBrightness == nil { usersBrightness = screen.brightness }
            startLevel = Double(screen.brightness)
        case .volume:
            startLevel = Double(AVAudioSession.sharedInstance().outputVolume)
        }
        level = startLevel
        shown = kind
    }

    /** The finger moved: [change] is how far since the swipe began, as a share of the whole range, up is more. */
    func move(_ kind: Kind, by change: Double) {
        let value = min(1, max(0, startLevel + change))
        level = value
        shown = kind
        switch kind {
        case .brightness: screen?.brightness = CGFloat(value)
        case .volume: setVolume(Float(value))
        }
    }

    /** The finger let go. */
    func end() {
        swiping = false
        scheduleHide()
    }

    /**
     * The user's own brightness again: full screen ended, the player closed, or
     * KTube left the screen.
     */
    func putBack() {
        hideTask?.cancel()
        swiping = false
        shown = nil
        guard let users = usersBrightness else { return }
        usersBrightness = nil
        screen?.brightness = users
    }

    // -------------------------------------------------------------- volume --

    /** The system's volume slider is in place: swipes can set the volume, and the buttons show KTube's display. */
    func attach(_ view: MPVolumeView) {
        volumeView = view
        volumeWatch = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.new]) { [weak self] _, change in
            guard let value = change.newValue else { return }
            Task { @MainActor in self?.volumeChanged(Double(value)) }
        }
    }

    func detach(_ view: MPVolumeView) {
        guard volumeView === view else { return }
        volumeView = nil
        volumeWatch?.invalidate()
        volumeWatch = nil
        if shown == .volume { shown = nil }
    }

    /** The volume buttons: iOS leaves its display out while the slider is there, so KTube shows the level. */
    private func volumeChanged(_ value: Double) {
        guard volumeView != nil, !swiping else { return }
        level = min(1, max(0, value))
        shown = .volume
        scheduleHide()
    }

    private func setVolume(_ value: Float) {
        guard let volumeView, let slider = Self.findSlider(in: volumeView) else { return }
        slider.setValue(value, animated: false)
        slider.sendActions(for: .valueChanged)
    }

    private static func findSlider(in view: UIView) -> UISlider? {
        for sub in view.subviews {
            if let found = sub as? UISlider { return found }
            if let found = findSlider(in: sub) { return found }
        }
        return nil
    }

    // ---------------------------------------------------------------- else --

    private var screen: UIScreen? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return (scenes.first { $0.activationState == .foregroundActive } ?? scenes.first)?.screen
    }

    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard !Task.isCancelled, let self, !self.swiping else { return }
            self.shown = nil
        }
    }
}

/**
 * The system's volume slider, out of sight in landscape full screen: KTube sets
 * the volume through it, and iOS keeps its own volume display away meanwhile.
 */
struct SystemVolumeSlider: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: CGRect(x: 0, y: 0, width: 2, height: 2))
        // Nearly see-through rather than hidden: a hidden one brings iOS's display back.
        view.alpha = 0.01
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
        ScreenControls.shared.attach(view)
        return view
    }

    func updateUIView(_ view: MPVolumeView, context: Context) {}

    static func dismantleUIView(_ view: MPVolumeView, coordinator: ()) {
        ScreenControls.shared.detach(view)
    }
}

/** The level while a side swipe (or the volume buttons) change it: a sun or a speaker and a bar, at the top of the video. */
struct ScreenLevelView: View {
    var body: some View {
        let controls = ScreenControls.shared
        if let kind = controls.shown {
            let level = controls.level
            HStack(spacing: 10) {
                Image(systemName: icon(kind, level))
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 22)
                    .contentTransition(.symbolEffect(.replace))
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.25))
                    GeometryReader { proxy in
                        Capsule()
                            .fill(.white)
                            .frame(width: max(4, proxy.size.width * CGFloat(level)))
                    }
                }
                .frame(width: 150, height: 5)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(height: 38)
            .background(Capsule().fill(.black.opacity(0.62)))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(kind == .brightness ? "Brightness" : "Volume")
            .accessibilityValue("\(Int((level * 100).rounded())) percent")
            .transition(.opacity)
        }
    }

    private func icon(_ kind: Kind, _ level: Double) -> String {
        switch kind {
        case .brightness:
            return level < 0.5 ? "sun.min.fill" : "sun.max.fill"
        case .volume:
            if level <= 0.001 { return "speaker.slash.fill" }
            if level < 0.34 { return "speaker.wave.1.fill" }
            if level < 0.67 { return "speaker.wave.2.fill" }
            return "speaker.wave.3.fill"
        }
    }

    typealias Kind = ScreenControls.Kind
}
