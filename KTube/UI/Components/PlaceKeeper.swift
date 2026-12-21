import SwiftUI
import UIKit

/**
 * Keeps a list's place through landscape full screen. The whole window turns
 * with the video, the lists under the player are laid out again (SwiftUI
 * re-guesses the heights of the rows above), and coming back upright Home
 * showed its top. Each list remembers where it was and which video was at its
 * top when full screen began, and goes back there once the phone is upright
 * again: to the same spot if that still shows the same video, else to that
 * video.
 */
@MainActor
final class PlaceKeeper {
    /** The list's UIKit scroll view, found by ScrollFinder. */
    weak var scroll: UIScrollView?
    /** Scrolls the list to a row. */
    var proxy: ScrollViewProxy?
    /** The row at the top of the list, kept by SwiftUI's scroll position. */
    var topId: String?

    private var held: (id: String?, offset: CGFloat)?

    private final class Entry {
        weak var keeper: PlaceKeeper?
        init(_ keeper: PlaceKeeper) { self.keeper = keeper }
    }

    private static var entries: [Entry] = []

    static func register(_ keeper: PlaceKeeper) {
        entries.removeAll { $0.keeper == nil }
        if !entries.contains(where: { $0.keeper === keeper }) { entries.append(Entry(keeper)) }
    }

    /** Landscape full screen is about to begin: every list remembers its place. */
    static func holdAll() {
        #if DEBUG
        if ScreenshotDriver.keepOff { return }
        #endif
        // Only from upright: turning from one side to the other keeps the first place.
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        guard let window = scene?.windows.first(where: \.isKeyWindow) ?? scene?.windows.first,
              window.bounds.height > window.bounds.width else { return }
        for entry in entries { entry.keeper?.hold() }
    }

    /** Upright again: every list goes back to its place, once the turn has settled. */
    static func restoreAll() {
        let keepers = entries.compactMap(\.keeper).filter { $0.held != nil }
        guard !keepers.isEmpty else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 450_000_000)
            for keeper in keepers { keeper.restore() }
        }
    }

    private func hold() {
        guard let scroll, scroll.window != nil else {
            held = nil
            return
        }
        held = (topId, scroll.contentOffset.y)
    }

    private func restore() {
        guard let held else { return }
        self.held = nil
        guard let scroll, !scroll.isTracking else { return }
        let top = -scroll.adjustedContentInset.top
        let bottom = max(top, scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height)
        let target = min(max(held.offset, top), bottom)
        if abs(scroll.contentOffset.y - target) > 1 {
            scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: target), animated: false)
        }
        // The same spot shows the same video only if the rows above still add up; if not, go to the video.
        guard let id = held.id else { return }
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard let self, self.topId != id else { return }
            self.proxy?.scrollTo(id, anchor: .top)
        }
    }
}

/** Finds the UIKit scroll view a list is in, once it is on screen. */
struct ScrollFinder: UIViewRepresentable {
    let found: (UIScrollView) -> Void

    func makeUIView(context: Context) -> Finder {
        let view = Finder()
        view.found = found
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: Finder, context: Context) {
        view.found = found
    }

    final class Finder: UIView {
        var found: ((UIScrollView) -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            var view = superview
            while let current = view, !(current is UIScrollView) { view = current.superview }
            if let scroll = view as? UIScrollView { found?(scroll) }
        }
    }
}
