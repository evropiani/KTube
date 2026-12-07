import SwiftUI
import UIKit

// The floating glass tab bar, as in Kinema: the tabs in one piece of glass
// with a lens that follows your finger, and the round search button beside it.

/** The tab bar folded into a single round button while searching: back to the tab you were on. */
struct CollapsedTabs: View {
    @Environment(\.theme) private var theme
    let tab: MainTab

    var body: some View {
        Button {
            Haptics.select()
            withAnimation(theme.spring) { AppModel.shared.ui.select(tab) }
        } label: {
            Image(systemName: tab.icon)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(theme.colors.ink)
                .frame(width: 62, height: 62)
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle())
        .kGlass(Circle())
        .accessibilityLabel("Back to \(tab.label)")
    }
}

/** The search field the search button becomes: in the bar, within reach of your thumb. */
struct SearchBar: View {
    @Environment(\.theme) private var theme
    @FocusState private var focused: Bool

    var body: some View {
        @Bindable var ui = AppModel.shared.ui
        let c = theme.colors
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(c.ink2)
            TextField("", text: $ui.searchQuery, prompt: Text("Search YouTube").foregroundStyle(c.ink3))
                .focused($focused)
                .foregroundStyle(c.ink)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .onSubmit {
                    focused = false
                    AppModel.shared.submitSearch()
                }
            if !ui.searchQuery.isEmpty {
                Button {
                    ui.searchQuery = ""
                    focused = true
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(c.ink3)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear")
                .transition(.scale.combined(with: .opacity))
            } else {
                Button {
                    focused = false
                    ui.voiceSearchOpen = true
                } label: {
                    Image(systemName: "mic.fill").foregroundStyle(c.ink2)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Search by voice")
                .transition(.scale.combined(with: .opacity))
            }
        }
        .padding(.horizontal, 18)
        .frame(height: 62)
        .frame(maxWidth: .infinity)
        .contentShape(Capsule())
        .onTapGesture { focused = true }
        .kGlass(Capsule())
        .animation(theme.ease, value: ui.searchQuery.isEmpty)
        .task {
            // Choosing Search goes straight to typing, unless there is a search to come back to.
            guard ui.searchQuery.isEmpty else { return }
            try? await Task.sleep(nanoseconds: 300_000_000)
            focused = true
        }
    }
}

/**
 * The tabs as one piece of glass, like the iOS 26 bar. The tab you are on
 * sits in a soft glass pill. Touch the bar and the pill lifts into a clear
 * lens, bigger than the bar, that follows your finger and magnifies the tabs
 * underneath it; let go and it shrinks back onto the tab below. A plain tap
 * works as usual.
 */
struct LensTabBar: View {
    @Environment(\.theme) private var theme
    @State private var fingerX: CGFloat? = LensTabBar.initialFinger
    @State private var lastSlot: Int?

    private static let initialFinger: CGFloat? = nil

    private static let height: CGFloat = 62

    var body: some View {
        let ui = AppModel.shared.ui
        let tabs = MainTab.bar
        let c = theme.colors
        GeometryReader { proxy in
            let width = proxy.size.width
            let slot = width / CGFloat(tabs.count)
            let selected = tabs.firstIndex(of: ui.tab)
            let lifted = fingerX != nil
            let grow = lifted && !theme.reduceMotion
            let pillWidth = grow ? slot + 14 : slot - 8
            let pillHeight = grow ? Self.height + 16 : Self.height - 8
            let center: CGFloat? = fingerX.map { min(max($0, slot / 2), width - slot / 2) }
                ?? selected.map { slot * (CGFloat($0) + 0.5) }
            let lens = Capsule()
            ZStack(alignment: .topLeading) {
                if let center {
                    let frameX = center - pillWidth / 2
                    let frameY = (Self.height - pillHeight) / 2
                    // The pill behind the tab you are on; it goes clear while lifted.
                    lens
                        .fill(.white.opacity(lifted ? 0 : (c.dark ? 0.13 : 0.55)))
                        .overlay(lens.strokeBorder(.white.opacity(lifted ? 0 : (c.dark ? 0.12 : 0.6)), lineWidth: 0.5))
                        .frame(width: pillWidth, height: pillHeight)
                        .offset(x: frameX, y: frameY)
                }
                row(tabs, slot: slot, current: ui.tab, lensed: false)
                    .mask {
                        // Under the lens only the magnified copy shows.
                        Rectangle()
                            .overlay(alignment: .topLeading) {
                                if let center, lifted {
                                    lens
                                        .frame(width: pillWidth, height: pillHeight)
                                        .offset(x: center - pillWidth / 2, y: (Self.height - pillHeight) / 2)
                                        .blendMode(.destinationOut)
                                }
                            }
                            .compositingGroup()
                    }
                if let center {
                    let frameX = center - pillWidth / 2
                    let frameY = (Self.height - pillHeight) / 2
                    // Lifted: a clear lens over the tabs, magnifying what is under it.
                    ZStack(alignment: .topLeading) {
                        row(tabs, slot: slot, current: ui.tab, lensed: true)
                            .frame(width: width, height: Self.height)
                            .scaleEffect(grow ? 1.2 : 1, anchor: UnitPoint(x: center / width, y: 0.5))
                            .offset(x: -frameX, y: -frameY)
                    }
                    .frame(width: pillWidth, height: pillHeight, alignment: .topLeading)
                    .background(.white.opacity(c.dark ? 0.06 : 0.25))
                    .clipShape(lens)
                    .overlay(
                        lens.strokeBorder(
                            LinearGradient(
                                colors: [.white.opacity(0.9), .white.opacity(0.15), .white.opacity(0.5)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1.2
                        )
                    )
                    .overlay(lens.stroke(c.accent.opacity(0.25), lineWidth: 3).blur(radius: 3).clipShape(lens))
                    .shadow(color: .black.opacity(0.3), radius: 12, y: 6)
                    .offset(x: frameX, y: frameY)
                    .opacity(lifted ? 1 : 0)
                    .allowsHitTesting(false)
                }
            }
            .frame(width: width, height: Self.height, alignment: .topLeading)
            .contentShape(Capsule())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let index = min(tabs.count - 1, max(0, Int(value.location.x / slot)))
                        if lastSlot != index {
                            if lastSlot != nil { Haptics.select() }
                            lastSlot = index
                        }
                        withAnimation(theme.reduceMotion ? nil : .interactiveSpring(response: 0.3, dampingFraction: 0.72)) {
                            fingerX = value.location.x
                        }
                    }
                    .onEnded { value in
                        let index = min(tabs.count - 1, max(0, Int(value.location.x / slot)))
                        lastSlot = nil
                        if tabs[index] != ui.tab { Haptics.select() }
                        // Sliding the lens back to the tab you're on isn't a tap: only a tap refreshes it.
                        let tapped = abs(value.translation.width) < 14 && abs(value.translation.height) < 14
                        withAnimation(theme.reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.7)) {
                            fingerX = nil
                            if tabs[index] != ui.tab || tapped { AppModel.shared.ui.select(tabs[index]) }
                        }
                    }
            )
        }
        .frame(height: Self.height)
        .kGlass(Capsule())
    }

    /** The tab icons and names; under the lens they all light up in the accent. */
    private func row(_ tabs: [MainTab], slot: CGFloat, current: MainTab, lensed: Bool) -> some View {
        let c = theme.colors
        return HStack(spacing: 0) {
            ForEach(tabs, id: \.self) { tab in
                VStack(spacing: 3) {
                    Image(systemName: tab.icon)
                        .font(.system(size: 20, weight: .semibold))
                        .frame(height: 24)
                    Text(tab.label)
                        .font(.system(size: 10, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                .foregroundStyle(lensed || tab == current ? c.accent : c.ink)
                .frame(width: slot, height: Self.height)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(tab == current ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction { AppModel.shared.ui.select(tab) }
            }
        }
        .accessibilityHidden(lensed)
    }
}

struct SearchOrb: View {
    @Environment(\.theme) private var theme

    var body: some View {
        let ui = AppModel.shared.ui
        let on = ui.tab == .search
        Button {
            Haptics.select()
            withAnimation(theme.spring) { AppModel.shared.ui.select(.search) }
        } label: {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(on ? theme.colors.accent : theme.colors.ink)
                .frame(width: 62, height: 62)
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle())
        .kGlass(Circle(), tint: on ? theme.colors.accent.opacity(0.35) : nil)
        .accessibilityLabel("Search")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

