import SwiftUI
import UIKit

/** The root: the theme, the tabs, the player over them, the toasts over everything. */
struct RootView: View {
    @Environment(\.colorScheme) private var systemScheme

    var body: some View {
        let settings = AppModel.shared.settings.settings
        // Shorts are on black, so everything around them goes dark too, as in YouTube.
        let onShorts = AppModel.shared.ui.onShorts
        let dark: Bool = {
            if onShorts { return true }
            switch settings.theme {
            case .dark: return true
            case .light: return false
            case .system: return systemScheme == .dark
            }
        }()
        let theme = KTheme(colors: .make(dark: dark, night: settings.nightMode), radii: .soft, settings: settings)
        MainUI()
            .announcements(app: "KTube", style: AnnouncementStyle(
                card: theme.colors.elevated, ink: theme.colors.ink, ink2: theme.colors.ink2,
                accent: theme.colors.accent, onAccent: theme.colors.onAccent, radius: theme.radii.lg
            ))
            .environment(\.theme, theme)
            .preferredColorScheme(onShorts ? .dark : (settings.theme == .system ? nil : (dark ? .dark : .light)))
            .tint(theme.colors.accent)
    }
}

/** Where the mini player sits: reported by the space kept for it above the tab bar. */
struct MiniFrameKey: PreferenceKey {
    static let defaultValue: CGRect? = nil
    static func reduce(value: inout CGRect?, nextValue: () -> CGRect?) {
        value = nextValue() ?? value
    }
}

/** How tall the bottom chrome is: every page keeps that much room at its end. */
struct BarHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct BottomChromeHeightKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    /** The room the tab bar (and the mini player over it) takes at the bottom. */
    var bottomChromeHeight: CGFloat {
        get { self[BottomChromeHeightKey.self] }
        set { self[BottomChromeHeightKey.self] = newValue }
    }
}

/** Where the bottom chrome begins: the Shorts tab keeps its captions above it. */
struct BarTopKey: PreferenceKey {
    static let defaultValue: CGFloat? = nil
    static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) {
        value = nextValue() ?? value
    }
}

struct MainUI: View {
    @Environment(\.theme) private var theme
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.verticalSizeClass) private var heightClass
    @State private var miniFrame: CGRect?
    @State private var barTop: CGFloat?
    @State private var barHeight: CGFloat = 0
    @State private var keyboardOpen = false
    /** The pages' size with the phone upright, kept for landscape full screen. */
    @State private var uprightSize: CGSize?

    /** iPhones turn sideways only for full screen, so their pages always keep the upright layout. */
    private var keepsUpright: Bool {
        #if DEBUG
        if ScreenshotDriver.keepOff { return false }
        #endif
        return UIDevice.current.userInterfaceIdiom == .phone
    }

    var body: some View {
        let model = AppModel.shared
        let ui = model.ui
        let player = model.player
        let phone = keepsUpright
        ZStack(alignment: .top) {
            // Landscape full screen turns the whole window, and the pages under the
            // player were laid out again for the wide screen: back upright, Home
            // showed its top. On iPhone they keep their upright size and look
            // meanwhile, out of sight under the video.
            GeometryReader { geo in
                let kept = phone && geo.size.width > geo.size.height ? uprightSize : nil
                ZStack {
                    ForEach(MainTab.allCases, id: \.self) { tab in
                        let shown = ui.tab == tab
                        TabStack(tab: tab)
                            .opacity(shown ? 1 : 0)
                            .allowsHitTesting(shown)
                            .accessibilityHidden(!shown)
                    }
                }
                .frame(width: kept?.width, height: kept?.height)
                .onChange(of: geo.size, initial: true) { old, size in
                    guard size.height > size.width else { return }
                    if !keyboardOpen { uprightSize = size }
                    // Upright again after landscape full screen: the lists go back to their places.
                    if old.width > old.height { PlaceKeeper.restoreAll() }
                }
            }
            .environment(\.horizontalSizeClass, phone ? .compact : widthClass)
            .environment(\.verticalSizeClass, phone ? .regular : heightClass)
            // Pages end where the bar (or the mini player over it) begins, and start
            // below the status bar: nothing scrolls on behind either. Shorts keep
            // their video full screen.
            .mask {
                GeometryReader { outer in
                    let top = ui.onShorts ? 0 : outer.safeAreaInsets.top
                    GeometryReader { geo in
                        let cut = ui.onShorts ? 0 : barTop.map { max(0, geo.frame(in: .global).maxY - $0) } ?? 0
                        VStack(spacing: 0) {
                            Color.clear.frame(height: top)
                            Color.black
                            Color.clear.frame(height: cut)
                        }
                    }
                    .ignoresSafeArea()
                }
            }
            .modifier(NoScrollEdgeFade())
            // Each page keeps room for the bar at its own end (see PageChrome): a
            // safe area inset out here didn't reach the lists of pushed pages, so
            // their last rows stayed under the bar.
            .environment(\.bottomChromeHeight, barHeight)
            .background(theme.colors.background.ignoresSafeArea())
            .overlay(alignment: .bottom) {
                if !keyboardOpen || ui.tab == .search {
                    BottomChrome(typing: keyboardOpen, miniShown: player.presentation != .hidden && !keyboardOpen && !ui.onShorts)
                        // Clear screen on the Shorts tab: the bar fades out with the
                        // Short's buttons. It stays in place, so the Shorts keep their room.
                        .shortsChrome(hidden: ui.onShorts && ui.shortsViewer == nil && model.shorts.chromeHidden)
                }
            }
            .accessibilityHidden(player.presentation == .expanded)

            // On Shorts the mini player steps aside (paused) until you leave them.
            let miniHidden = ui.onShorts && player.presentation == .mini
            WatchOverlay(miniFrame: keyboardOpen ? nil : miniFrame)
                .opacity(miniHidden ? 0 : 1)
                .allowsHitTesting(!miniHidden)
                .zIndex(2)
                .animation(theme.reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.86), value: player.presentation)
                .animation(theme.reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.9), value: player.fullscreen)

            if let launch = ui.shortsViewer {
                ShortsViewer(launch: launch)
                    .id(launch.id)
                    .transition(.move(edge: .bottom))
                    .zIndex(3)
            }

            if let message = model.messages.current, !(player.fullscreen && message.kind == .info) {
                ToastView(message: message)
                    .padding(.top, 6)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(5)
                    .id(message.id)
            }
        }
        .onPreferenceChange(MiniFrameKey.self) { frame in miniFrame = frame }
        .onPreferenceChange(BarTopKey.self) { top in barTop = top }
        .onPreferenceChange(BarHeightKey.self) { height in barHeight = height }
        .onChange(of: barTop, initial: true) { _, top in ui.barTop = top }
        .statusBarHidden(player.fullscreen)
        .persistentSystemOverlays(player.fullscreen ? .hidden : .automatic)
        .animation(theme.ease, value: model.messages.current)
        .animation(theme.reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.9), value: ui.shortsViewer)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardOpen = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardOpen = false }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            model.account.refreshCookiesIfDue()
            Task { await model.account.refreshNotifications() }
        }
        .sheet(isPresented: Binding(get: { ui.showLogin }, set: { ui.showLogin = $0 })) {
            LoginView()
                .environment(\.theme, theme)
        }
        .task {
            // A moment after opening, so it slides up over the app rather than with it.
            try? await Task.sleep(nanoseconds: 600_000_000)
            WhatsNew.check()
        }
        .sheet(isPresented: Binding(get: { ui.whatsNewOpen }, set: { ui.whatsNewOpen = $0 }), onDismiss: { WhatsNew.markSeen() }) {
            WhatsNewScreen {
                WhatsNew.markSeen()
                ui.whatsNewOpen = false
            }
            .environment(\.theme, theme)
        }
        .sheet(item: Binding(get: { ui.shortsComments }, set: { ui.shortsComments = $0 })) { target in
            CommentsSheet(token: target.token, videoId: target.videoId)
                .environment(\.theme, theme)
                .presentationDetents([.fraction(0.62), .large])
                .presentationContentInteraction(.scrolls)
        }
        .sheet(item: Binding(get: { ui.shortsSheet }, set: { ui.shortsSheet = $0 })) { sheet in
            ShortsSheetView(sheet: sheet)
                .environment(\.theme, theme)
                .presentationDetents(sheet.kind == .menu ? Set<PresentationDetent>([.medium, .large]) : Set<PresentationDetent>([.large]))
        }
        .sheet(isPresented: Binding(get: { ui.voiceSearchOpen }, set: { ui.voiceSearchOpen = $0 })) {
            VoiceSearchSheet()
                .environment(\.theme, theme)
                .presentationDetents([.fraction(0.4)])
        }
        .sheet(isPresented: Binding(get: { ui.switchChannelOpen }, set: { ui.switchChannelOpen = $0 })) {
            SwitchChannelSheet()
                .environment(\.theme, theme)
                .presentationDetents([.medium, .large])
        }
        .sheet(item: Binding(get: { ui.saveToPlaylist }, set: { ui.saveToPlaylist = $0 })) { video in
            SaveToPlaylistSheet(video: video)
                .environment(\.theme, theme)
                .presentationDetents([.medium, .large])
        }
        .sheet(item: Binding(get: { ui.shareItem }, set: { ui.shareItem = $0 })) { item in
            ShareSheet(items: item.items)
                .presentationDetents([.medium, .large])
        }
        .sheet(item: Binding(get: { player.presentation == .expanded ? nil : ui.downloadVideo }, set: { ui.downloadVideo = $0 })) { video in
            DownloadSheet(video: video)
                .environment(\.theme, theme)
                .presentationDetents([.medium, .large])
        }
    }
}

/** At the bottom: running downloads, the space for the mini player, the tab bar. */
private struct BottomChrome: View {
    @Environment(\.theme) private var theme
    var typing = false
    var miniShown = false
    @Namespace private var glass

    var body: some View {
        let ui = AppModel.shared.ui
        let searching = ui.tab == .search
        VStack(spacing: 8) {
            if !typing { DownloadIndicator() }
            if miniShown {
                Color.clear
                    .frame(height: MiniPlayer.height)
                    .background {
                        GeometryReader { proxy in
                            Color.clear.preference(key: MiniFrameKey.self, value: proxy.frame(in: .global))
                        }
                    }
            }
            HStack(spacing: 10) {
                if searching {
                    CollapsedTabs(tab: ui.previousTab)
                        .matchedGeometryEffect(id: "tabs", in: glass)
                        .transition(.opacity)
                    SearchBar()
                        .matchedGeometryEffect(id: "search", in: glass)
                        .transition(.opacity)
                } else {
                    LensTabBar()
                        .matchedGeometryEffect(id: "tabs", in: glass)
                        .transition(.opacity)
                    SearchOrb()
                        .matchedGeometryEffect(id: "search", in: glass)
                        .transition(.opacity)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, typing ? 8 : 2)
        .background {
            GeometryReader { proxy in
                Color.clear
                    .preference(key: BarTopKey.self, value: proxy.frame(in: .global).minY)
                    .preference(key: BarHeightKey.self, value: proxy.size.height.rounded(.up))
            }
        }
        // The gaps between the pills belong to the bar too, not to the hidden page under it.
        .contentShape(Rectangle())
        .animation(theme.spring, value: searching)
        .animation(theme.spring, value: typing)
        .animation(theme.spring, value: miniShown)
    }
}

/**
 * Every page: room at its end for the tab bar and the mini player, so the
 * last row scrolls up above them, and a title bar in the page's own colour,
 * so the list ends below it instead of scrolling on behind the title.
 */
private struct PageChrome: ViewModifier {
    @Environment(\.theme) private var theme
    @Environment(\.bottomChromeHeight) private var bottom

    func body(content: Content) -> some View {
        let inset = content.safeAreaInset(edge: .bottom, spacing: 0) {
            Color.clear.frame(height: bottom).allowsHitTesting(false)
        }
        if #available(iOS 18.0, *) {
            inset
                .toolbarBackground(theme.colors.background, for: .navigationBar)
                .toolbarBackgroundVisibility(.visible, for: .navigationBar)
        } else {
            inset
                .toolbarBackground(theme.colors.background, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
        }
    }
}

/** No soft fade at the ends of the lists: they stop at the bars instead. */
private struct NoScrollEdgeFade: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.scrollEdgeEffectHidden(true, for: .all)
        } else {
            content
        }
    }
}

/** One tab: its start page and the pages opened from it. */
private struct TabStack: View {
    let tab: MainTab

    var body: some View {
        let ui = AppModel.shared.ui
        NavigationStack(path: Binding(get: { ui.path(for: tab) }, set: { ui.setPath($0, for: tab) })) {
            TabRoot(tab: tab)
                .modifier(PageChrome())
                .navigationDestination(for: Route.self) { RouteView(route: $0).modifier(PageChrome()) }
        }
    }
}

private struct TabRoot: View {
    let tab: MainTab

    var body: some View {
        switch tab {
        case .home: HomeScreen()
        case .shorts: ShortsScreen()
        case .library: LibraryScreen()
        case .downloads: DownloadsScreen()
        case .search: SearchScreen()
        }
    }
}

struct RouteView: View {
    let route: Route

    var body: some View {
        switch route {
        case .channel(let id): ChannelScreen(channelId: id)
        case .playlist(let id): PlaylistScreen(playlistId: id)
        case .history: HistoryScreen()
        case .watchLater: WatchLaterScreen()
        case .accountPlaylist(let id, _): PlaylistScreen(playlistId: id, owned: true)
        case .accountPlaylists: AccountPlaylistsScreen()
        case .notifications: NotificationsScreen()
        case .hashtag(let tag): HashtagScreen(tag: tag)
        case .accountHistory: AccountHistoryScreen()
        case .localSubscriptions: LocalSubscriptionsScreen()
        case .subscriptions: SubscriptionsScreen(asPage: true)
        case .channelGroup(let id): SubscriptionsScreen(asPage: true, group: id)
        case .settings: SettingsScreen()
        case .settingsPage(let page): SettingsPageView(page: page)
        }
    }
}

/** A strip over the tab bar while downloads run: how many, how far. Tap it for Downloads. */
struct DownloadIndicator: View {
    @Environment(\.theme) private var theme

    var body: some View {
        let model = AppModel.shared
        let running = model.downloads.active.filter {
            if case .failed = $0.state { return false }
            return true
        }
        if !running.isEmpty, model.ui.tab != .downloads {
            let progress = running.reduce(0) { $0 + $1.progress } / Double(running.count)
            Button { model.ui.select(.downloads) } label: {
                HStack(spacing: 10) {
                    ZStack {
                        Circle().stroke(theme.colors.ink4, lineWidth: 3)
                        Circle().trim(from: 0, to: progress).stroke(theme.colors.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90))
                    }
                    .frame(width: 20, height: 20)
                    Text("Downloading \(running.count == 1 ? "“\(running[0].video.title)”" : "\(running.count) videos") · \(Int(progress * 100))%")
                        .font(KFont.labelLarge)
                        .foregroundStyle(theme.colors.ink)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(theme.colors.ink3)
                }
                .padding(.horizontal, 16)
                .frame(height: 44)
                .contentShape(Capsule())
            }
            .buttonStyle(PressScaleStyle())
            .kGlass(Capsule(), interactive: true)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

/** The title bar of a tab's start page: the logo, then the buttons on the right. */
struct BrandBar<Trailing: View>: View {
    @Environment(\.theme) private var theme
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 8) {
            Image("KTubeLogo")
                .resizable()
                .scaledToFit()
                .frame(height: 28)
            Text("KTube")
                .font(.system(size: 22, weight: .heavy, design: .rounded))
                .foregroundStyle(theme.colors.ink)
            Spacer()
            trailing
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 6)
    }
}

/** The account picture (or a person) that opens Settings, at the top right. */
struct AccountButton: View {
    @Environment(\.theme) private var theme

    var body: some View {
        let account = AppModel.shared.account
        Button { AppModel.shared.ui.push(.settings) } label: {
            if let info = account.info {
                Avatar(url: info.avatar, name: info.name, size: 30)
            } else {
                Image(systemName: "gearshape")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(theme.colors.ink)
                    .frame(width: 34, height: 34)
            }
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel("Settings")
    }
}
