import SwiftUI
import UIKit

extension SettingsPage {
    var title: String {
        switch self {
        case .account: return "Account"
        case .appearance: return "Appearance"
        case .playback: return "Playback"
        case .sponsorBlock: return "SponsorBlock"
        case .content: return "Feeds"
        case .downloads: return "Downloads & Clips"
        case .privacy: return "Privacy"
        case .about: return "About KTube"
        }
    }

    var icon: String {
        switch self {
        case .account: return "person.crop.circle"
        case .appearance: return "paintpalette"
        case .playback: return "play.rectangle"
        case .sponsorBlock: return "forward.frame"
        case .content: return "rectangle.stack"
        case .downloads: return "arrow.down.circle"
        case .privacy: return "hand.raised"
        case .about: return "info.circle"
        }
    }
}

struct SettingsScreen: View {
    @Environment(\.theme) private var theme

    var body: some View {
        let c = theme.colors
        let model = AppModel.shared
        List {
            Section {
                HStack(spacing: 14) {
                    Image("KTubeLogo").resizable().scaledToFit().frame(width: 52, height: 52)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("KTube").font(KFont.titleLarge).foregroundStyle(c.ink)
                        Text("No ads. No tracking. Native playback.").font(KFont.labelMedium).foregroundStyle(c.ink3)
                    }
                }
                .padding(.vertical, 4)
            }
            Section {
                ForEach(SettingsPage.allCases, id: \.self) { page in
                    NavigationLink(value: Route.settingsPage(page)) {
                        HStack {
                            Label(page.title, systemImage: page.icon)
                            Spacer()
                            if page == .account {
                                Text(model.account.isSignedIn ? (model.account.info?.name ?? "Signed in") : "Not signed in")
                                    .foregroundStyle(c.ink3)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
            }
        }
        .tint(c.accent)
        .scrollContentBackground(.hidden)
        .background(c.background)
        .navigationTitle("Settings")
    }
}

struct SettingsPageView: View {
    @Environment(\.theme) private var theme
    let page: SettingsPage

    var body: some View {
        let c = theme.colors
        Form {
            switch page {
            case .account: AccountSettings()
            case .appearance: AppearanceSettings()
            case .playback: PlaybackSettings()
            case .sponsorBlock: SponsorSettings()
            case .content: ContentSettings()
            case .downloads: DownloadSettings()
            case .privacy: PrivacySettings()
            case .about: AboutSettings()
            }
        }
        .tint(c.accent)
        .scrollContentBackground(.hidden)
        .background(c.background)
        .navigationTitle(page.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/** A binding to one setting. */
@MainActor
private func setting<T>(_ keyPath: WritableKeyPath<Settings, T>) -> Binding<T> {
    let store = AppModel.shared.settings
    return Binding(get: { store.settings[keyPath: keyPath] }, set: { value in store.update { $0[keyPath: keyPath] = value } })
}

private struct Footnote: View {
    @Environment(\.theme) private var theme
    let text: String
    var body: some View { Text(text).font(KFont.labelSmall).foregroundStyle(theme.colors.ink3) }
}

// --------------------------------------------------------------- account --

private struct AccountSettings: View {
    @Environment(\.theme) private var theme
    @State private var confirmSignOut = false

    var body: some View {
        let c = theme.colors
        let model = AppModel.shared
        let account = model.account
        Section {
            if account.isSignedIn {
                HStack(spacing: 12) {
                    Avatar(url: account.info?.avatar, name: account.info?.name ?? "Y", size: 44)
                    VStack(alignment: .leading) {
                        Text(account.info?.name ?? "Signed in").font(KFont.titleSmall)
                        if let handle = account.info?.handle { Text(handle).font(KFont.labelMedium).foregroundStyle(c.ink3) }
                    }
                }
                Button {
                    model.ui.switchChannelOpen = true
                } label: {
                    Label("Switch channel", systemImage: "person.2.crop.square.stack")
                }
                Button("Sign Out", role: .destructive) { confirmSignOut = true }
            } else {
                Button {
                    model.ui.showLogin = true
                } label: {
                    Label("Sign in to YouTube", systemImage: "person.crop.circle.badge.plus")
                }
            }
        } footer: {
            Footnote(text: "Signing in is optional. You sign in on Google's own page, which KTube shows exactly as Safari would; your password goes to Google only. KTube keeps the session in the iPhone's keychain and uses it the way youtube.com does: for your feed, subscriptions, playlists, likes and Watch Later. What you watch is played without your account.")
        }
        if account.isSignedIn {
            Section {
                Toggle("Add what I watch to YouTube history", isOn: setting(\.youtubeHistory))
            } footer: {
                Footnote(text: "Off, nothing you watch in KTube reaches your YouTube history, and YouTube's recommendations on Home change only every day or so. On, a video you watch for a few seconds goes into your history as on youtube.com, with how far you got, so Home follows what you watch. Videos still play without your account.")
            }
        }
        Section {
            NavigationLink("Channels you follow", value: Route.localSubscriptions)
        } footer: {
            Footnote(text: account.isSignedIn ? "Subscribing in KTube subscribes your YouTube account." : "Without an account, subscriptions are kept on this phone and new videos come from each channel's public feed.")
        }
        .confirmationDialog("Sign out of YouTube?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Sign Out", role: .destructive) { Task { await account.signOut() } }
        } message: {
            Text("KTube forgets the session and Google's cookies on this phone. Your history, downloads and Watch Later stay.")
        }
    }
}

// ------------------------------------------------------------ appearance --

private struct AppearanceSettings: View {
    @Environment(\.theme) private var theme
    @State private var icon: String? = UIApplication.shared.alternateIconName

    private static let icons: [(name: String?, label: String, preview: String)] = [
        (nil, "Cream", "IconPreviewCream"),
        ("AppIcon-Ember", "Ember", "IconPreviewEmber"),
        ("AppIcon-Night", "Night", "IconPreviewNight"),
        ("AppIcon-Classic", "Classic", "IconPreviewClassic"),
    ]

    var body: some View {
        let c = theme.colors
        Section("Theme") {
            Picker("Theme", selection: setting(\.theme)) {
                ForEach(ThemeMode.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            Toggle("Night mode (true black)", isOn: setting(\.nightMode))
            Toggle("Reduce motion", isOn: setting(\.reduceMotion))
        }
        Section {
            HStack(spacing: 14) {
                ForEach(Self.icons, id: \.label) { option in
                    Button {
                        Haptics.select()
                        UIApplication.shared.setAlternateIconName(option.name) { _ in
                            Task { @MainActor in icon = UIApplication.shared.alternateIconName }
                        }
                    } label: {
                        VStack(spacing: 6) {
                            Image(option.preview)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 60, height: 60)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .stroke(icon == option.name ? c.accent : .clear, lineWidth: 3)
                                )
                            Text(option.label).font(KFont.labelSmall).foregroundStyle(c.ink2)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 6)
        } header: {
            Text("App icon")
        }
    }
}

// -------------------------------------------------------------- playback --

private struct PlaybackSettings: View {
    var body: some View {
        let model = AppModel.shared
        Section {
            Picker("On Wi-Fi", selection: setting(\.quality)) {
                ForEach(VideoQuality.allCases) { Text($0.label).tag($0) }
            }
            Picker("On mobile data", selection: setting(\.cellularQuality)) {
                ForEach(VideoQuality.allCases) { Text($0.label).tag($0) }
            }
        } header: {
            Text("Quality")
        } footer: {
            Footnote(text: "Videos play natively in Apple's player, which picks the best quality the connection allows, up to the limit here.")
        }
        Section {
            Toggle("Autoplay next video", isOn: setting(\.autoplay))
            Toggle("Continue where you left off", isOn: setting(\.resumePlayback))
            Toggle("Keep playing in the background", isOn: setting(\.backgroundPlay))
            Toggle("Picture in Picture when leaving the app", isOn: Binding(
                get: { model.settings.settings.autoPiP },
                set: { value in
                    model.settings.update { $0.autoPiP = value }
                    model.player.updatePiPSetting()
                }
            ))
            Toggle("Open on the video", isOn: setting(\.playerOnReturn))
            Toggle("Turn sideways for full screen", isOn: setting(\.rotateToFullscreen))
            Toggle("Even out loudness", isOn: setting(\.normalizeVolume))
        } footer: {
            Footnote(text: "Open on the video: coming back to KTube while a video plays shows its page, from the Lock Screen, the Dynamic Island or the Home Screen. Off, KTube opens where you left it.")
        }
        Section {
            Picker("Double-tap to seek", selection: setting(\.doubleTapSeconds)) {
                ForEach([5, 10, 15, 20, 30], id: \.self) { Text("\($0) seconds").tag($0) }
            }
        } header: {
            Text("Gestures")
        } footer: {
            Footnote(text: "On the video: tap for the controls, double-tap a side to skip back or forward, press and hold for 2× speed, swipe up for full screen, swipe down to shrink the player (or leave full screen), pinch in full screen to fill the screen. Drag the mini player up to open it, down to close it.")
        }
        Section {
            Picker("Audio language", selection: setting(\.audioLanguage)) {
                Text("Original").tag("original")
                ForEach(Languages.common, id: \.code) { Text($0.name).tag($0.code) }
            }
        } header: {
            Text("Dubbed videos")
        } footer: {
            Footnote(text: "Some videos and Shorts come dubbed into other languages, some by YouTube's AI. They play in their original language unless you pick one here. The player's menu switches the language of a single video.")
        }
        Section("Captions") {
            Toggle("Show captions when there are any", isOn: setting(\.captionsOn))
            Picker("Language", selection: setting(\.captionLanguage)) {
                ForEach(Languages.common, id: \.code) { Text($0.name).tag($0.code) }
            }
            Picker("Size", selection: setting(\.captionSize)) {
                ForEach(CaptionSize.allCases) { Text($0.label).tag($0) }
            }
            Toggle("Dark box behind the text", isOn: setting(\.captionBackground))
        }
        Section {
            Toggle("Ambient mode", isOn: setting(\.ambientMode))
        } footer: {
            Footnote(text: "In the dark theme, the colours of the picture glow softly around the player.")
        }
        Section {
            Toggle("Go on to the next Short", isOn: setting(\.shortsAutoScroll))
        } header: {
            Text("Shorts")
        } footer: {
            Footnote(text: "When a Short ends, KTube scrolls to the next one instead of playing it again.")
        }
    }

}

// ---------------------------------------------------------- sponsorblock --

private struct SponsorSettings: View {
    var body: some View {
        let store = AppModel.shared.settings
        Section {
            Toggle("Skip segments", isOn: setting(\.sponsorBlock))
            Toggle("Tell me when something's skipped", isOn: setting(\.sponsorNotify))
        } footer: {
            Footnote(text: "SponsorBlock is a shared list of the parts of videos that are ads read by the creator, reminders to subscribe and the like. KTube asks for it privately: it sends only the first characters of a hash of the video's id, so the list's server can't tell which video you're watching.")
        }
        Section("Skip") {
            ForEach(SponsorCategory.allCases, id: \.self) { category in
                Toggle(isOn: Binding(
                    get: { store.settings.sponsorCategories.contains(category.rawValue) },
                    set: { on in
                        store.update { settings in
                            settings.sponsorCategories.removeAll { $0 == category.rawValue }
                            if on { settings.sponsorCategories.append(category.rawValue) }
                        }
                    }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(category.label)
                        Footnote(text: category.detail)
                    }
                }
            }
        }
        .disabled(!store.settings.sponsorBlock)
    }
}

// --------------------------------------------------------------- content --

private struct ContentSettings: View {
    private static let regions = ["US", "GB", "DE", "AT", "CH", "FR", "IT", "ES", "NL", "BA", "HR", "RS", "TR", "PL", "SE", "CA", "AU", "IN", "JP", "BR", "MX"]

    var body: some View {
        let model = AppModel.shared
        Section {
            Picker("Region", selection: Binding(get: { model.settings.settings.region }, set: { model.setRegion($0) })) {
                ForEach(Self.regions, id: \.self) { code in
                    Text((Locale.current.localizedString(forRegionCode: code) ?? code)).tag(code)
                }
            }
        } footer: {
            Footnote(text: "Which country's YouTube to show: what's popular and what's available.")
        }
        Section {
            Toggle("Hide Shorts", isOn: setting(\.hideShorts))
            Toggle("Hide videos you've watched", isOn: setting(\.hideWatched))
        } footer: {
            Footnote(text: "Ads are never shown: KTube leaves them out of every feed and never plays them.")
        }
        Section {
            Toggle("Restricted Mode", isOn: Binding(get: { model.settings.settings.restrictedMode }, set: { model.setRestrictedMode($0) }))
        } footer: {
            Footnote(text: "YouTube leaves out videos that may be mature, in feeds, search and comments. It's YouTube's own filter, so it isn't perfect.")
        }
    }
}

// ------------------------------------------------------------- downloads --

private struct DownloadSettings: View {
    @Environment(\.theme) private var theme
    @State private var confirm = false
    @State private var cacheSize = ImageLoader.shared.diskUsage

    var body: some View {
        let model = AppModel.shared
        Section {
            Picker("Download quality", selection: setting(\.downloadQuality)) {
                ForEach([VideoQuality.p1080, .p720, .p480, .p360, .p240]) { Text($0.label).tag($0) }
            }
            Toggle("Also save downloads to Photos", isOn: setting(\.downloadsToPhotos))
        } footer: {
            Footnote(text: "Downloads are MP4 (H.264 and AAC) up to 1080p, so they play everywhere. They're in the Files app too, under On My iPhone → KTube → Downloads.")
        }
        Section {
            Picker("Clip quality", selection: setting(\.clipQuality)) {
                ForEach([VideoQuality.p1080, .p720, .p480, .p360]) { Text($0.label).tag($0) }
            }
            Toggle("Save clips to Photos", isOn: setting(\.clipsToPhotos))
        } header: {
            Text("Clips")
        } footer: {
            Footnote(text: "A clip is a part of a video, up to three minutes, saved as a video of its own.")
        }
        Section("Storage") {
            LabeledContent("Downloads", value: Format.bytes(model.downloads.totalBytes))
            LabeledContent("Pictures cache", value: Format.bytes(Int64(cacheSize)))
            Button("Clear Pictures Cache") {
                ImageLoader.shared.clearDisk()
                cacheSize = ImageLoader.shared.diskUsage
            }
            Button("Delete All Downloads", role: .destructive) { confirm = true }
                .disabled(model.downloads.records.isEmpty)
        }
        .confirmationDialog("Delete all downloads?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Delete All", role: .destructive) { model.downloads.deleteAll() }
        }
    }
}

// --------------------------------------------------------------- privacy --

private struct PrivacySettings: View {
    @State private var confirm = false

    var body: some View {
        let model = AppModel.shared
        Section {
            Toggle("Keep watch history", isOn: setting(\.keepHistory))
            Toggle("Keep search history", isOn: setting(\.keepSearchHistory))
        } footer: {
            Footnote(text: "History, searches, Watch Later and followed channels are kept on this phone only.")
        }
        Section {
            Button("Clear Watch History") { model.library.clearHistory() }
            Button("Clear Search History") { model.library.clearSearches() }
            Button("Erase Everything KTube Keeps", role: .destructive) { confirm = true }
        }
        Section {
            VStack(alignment: .leading, spacing: 10) {
                PrivacyPoint(icon: "eye.slash", text: "No analytics, no crash reporting, no ad or tracking SDKs. KTube talks only to YouTube, SponsorBlock and evropiani.com (for its announcements), and to Google's sign-in page if you use it. If you search by voice, Apple may turn what you say into text.")
                PrivacyPoint(icon: "rectangle.slash", text: "Ads are left out of every feed and never played. YouTube's ad pings are never sent, and its watch-time pings only if you ask for your YouTube history (Account).")
                PrivacyPoint(icon: "person.crop.circle.badge.questionmark", text: "Videos are played anonymously, without your account, so nothing you watch in KTube goes into your YouTube history unless you turn that on under Account.")
                PrivacyPoint(icon: "link", text: "Shared links are clean: the tracking parameters YouTube adds (si=, feature=, pp=) are taken off.")
            }
            .padding(.vertical, 6)
        } header: {
            Text("How KTube keeps you private")
        }
        .confirmationDialog("Erase everything?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Erase", role: .destructive) {
                model.player.close()
                model.library.eraseAll()
                model.downloads.cancelAll()
                model.downloads.deleteAll()
                HomeSeen.shared.clear()
                TVStore.shared.forgetAll()
                PlaybackLog.shared.clear()
                ImageLoader.shared.clearDisk()
                Task { await model.account.signOut(quietly: true) }
                model.messages.show("Everything's erased")
            }
        } message: {
            Text("History, searches, Watch Later, subscribed channels and groups, saved playlists, downloads and clips, linked TVs, the playback log and the YouTube sign-in are removed from this phone. Settings stay.")
        }
    }
}

private struct PrivacyPoint: View {
    @Environment(\.theme) private var theme
    let icon: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).foregroundStyle(theme.colors.accent).frame(width: 24)
            Text(text).font(KFont.bodySmall).foregroundStyle(theme.colors.ink2)
        }
    }
}

// ----------------------------------------------------------------- about --

private struct AboutSettings: View {
    @Environment(\.theme) private var theme
    @State private var logOpen = false

    var body: some View {
        let c = theme.colors
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        Section {
            VStack(spacing: 10) {
                Image("KTubeLogo").resizable().scaledToFit().frame(width: 96, height: 96)
                Text("KTube").font(KFont.headlineMedium).foregroundStyle(c.ink)
                Text("Version \(version) (\(build))").font(KFont.labelMedium).foregroundStyle(c.ink3)
                Text("A YouTube app for iPhone and iPad, in the family of Kinema and Kultr: native playback, no ads, no tracking, downloads and clips.")
                    .font(KFont.bodySmall)
                    .foregroundStyle(c.ink2)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
        }
        Section {
            Button {
                AppModel.shared.ui.whatsNewOpen = true
            } label: {
                HStack {
                    Label("What's new", systemImage: "sparkles")
                    Spacer()
                    Text(version).foregroundStyle(c.ink3)
                }
            }
        }
        Section {
            Button {
                logOpen = true
            } label: {
                HStack {
                    Label("Playback log", systemImage: "list.bullet.rectangle")
                    Spacer()
                    Text("\(PlaybackLog.shared.lines.count)").foregroundStyle(c.ink3)
                }
            }
            .sheet(isPresented: $logOpen) { PlaybackLogSheet() }
        } footer: {
            Footnote(text: "What playback did lately: how videos started, jumps, and what failed. Copy it and send it when something doesn't play. It holds no addresses and nothing about your account.")
        }
        Section {
            Link(destination: URL(string: "https://sponsor.ajay.app")!) { Label("SponsorBlock", systemImage: "forward.frame") }
        } footer: {
            Footnote(text: "KTube isn't made by or connected with YouTube or Google. YouTube is a trademark of Google LLC.")
        }
    }
}

/** The playback log, to read, copy or clear. */
struct PlaybackLogSheet: View {
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        let c = theme.colors
        let log = PlaybackLog.shared
        NavigationStack {
            ScrollView {
                Text(log.lines.isEmpty ? "Nothing yet. Play a video or a Short, then come back." : log.report)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(log.lines.isEmpty ? c.ink3 : c.ink)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
            }
            .defaultScrollAnchor(.bottom)
            .background(c.background)
            .navigationTitle("Playback log")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button(role: .destructive) {
                        log.clear()
                    } label: {
                        Label("Clear", systemImage: "trash")
                    }
                    .disabled(log.lines.isEmpty)
                    Spacer()
                    Button {
                        UIPasteboard.general.string = log.report
                        withAnimation(.easeOut(duration: 0.25)) { copied = true }
                        Task {
                            try? await Task.sleep(nanoseconds: 2_000_000_000)
                            withAnimation(.easeOut(duration: 0.25)) { copied = false }
                        }
                    } label: {
                        Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                            .labelStyle(.titleAndIcon)
                    }
                    .disabled(log.lines.isEmpty)
                }
            }
        }
        .tint(c.accent)
    }
}
