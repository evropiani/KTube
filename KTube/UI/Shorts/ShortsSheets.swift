import SwiftUI
import WebKit

/** A sheet opened from a Short: its menu, description, sound or report page. */
struct ShortsSheet: Identifiable, Equatable {
    enum Kind { case menu, description, sound, report }

    let id = UUID()
    let kind: Kind
    let videoId: String
    let shorts: ShortsModel

    static func == (a: ShortsSheet, b: ShortsSheet) -> Bool { a.id == b.id }
}

struct ShortsSheetView: View {
    let sheet: ShortsSheet

    var body: some View {
        switch sheet.kind {
        case .menu: ShortsMenuSheet(videoId: sheet.videoId, shorts: sheet.shorts)
        case .description: ShortsDescriptionSheet(videoId: sheet.videoId, shorts: sheet.shorts)
        case .sound: SoundSheet(videoId: sheet.videoId, shorts: sheet.shorts)
        case .report: YouTubePageSheet(title: "Report", url: URL(string: "https://m.youtube.com/shorts/\(sheet.videoId)")!,
                                       note: "YouTube's own report form: tap ⋮ on the Short, then Report.")
        }
    }
}

// --------------------------------------------------------------- the menu --

/** The ⋯ of a Short: what YouTube's Shorts menu has, and the player's settings. */
private struct ShortsMenuSheet: View {
    @Environment(\.theme) private var theme
    let videoId: String
    let shorts: ShortsModel
    @State private var sending = false

    private static let speeds: [Double] = [0.25, 0.5, 0.75, 1, 1.25, 1.5, 1.75, 2]
    private static let qualities: [VideoQuality] = [.p1080, .p720, .p480, .p360, .p240]

    var body: some View {
        let c = theme.colors
        let model = AppModel.shared
        let isCurrent = shorts.currentId == videoId
        let reel = shorts.reels[videoId]
        let video = shorts.video(videoId)
        VStack(spacing: 0) {
            SheetHeader(title: "Short", subtitle: video?.channelName)
            List {
                Section {
                    if shorts.clearScreen {
                        row("Show buttons", icon: "eye", detail: "Leave clear screen") {
                            model.ui.shortsSheet = nil
                            shorts.setClearScreen(false)
                        }
                    } else {
                        row("Clear screen", icon: "eye.slash", detail: "Only the video, until you pause") {
                            model.ui.shortsSheet = nil
                            // Once the menu is down, so the fade is seen; a paused Short plays on.
                            Task { @MainActor in
                                try? await Task.sleep(nanoseconds: 300_000_000)
                                if shorts.paused { shorts.togglePause() }
                                shorts.setClearScreen(true)
                            }
                        }
                    }
                    row("Description", icon: "text.alignleft") { open(.description) }
                    if reel?.soundToken != nil {
                        row(reel?.soundTitle ?? "Sound", icon: "music.note", detail: "Shorts with this sound") { open(.sound) }
                    }
                    row("Save to playlist", icon: "text.badge.plus") {
                        guard let video else { return }
                        model.ui.shortsSheet = nil
                        model.ui.saveToPlaylist = video
                    }
                }
                if isCurrent, shorts.audioChoices.count > 1 {
                    Section("Audio language") {
                        // Dropdowns: some videos come in dozens of languages.
                        Picker("Language", selection: Binding(
                            get: { shorts.audioChoice ?? "" },
                            set: { id in
                                guard !id.isEmpty, id != shorts.audioChoice else { return }
                                Haptics.select()
                                shorts.selectAudio(id)
                            }
                        )) {
                            if shorts.audioChoice == nil { Text("–").tag("") }
                            ForEach(shorts.audioChoices) { audio in
                                Text(audio.detail.map { "\(audio.title) (\($0))" } ?? audio.title).tag(audio.id)
                            }
                        }
                        .pickerStyle(.menu)
                    }
                }
                if isCurrent, !shorts.captionTracks.isEmpty {
                    Section("Captions") {
                        Picker("Language", selection: Binding(
                            get: { shorts.captionTrack?.id ?? "" },
                            set: { id in
                                guard id != (shorts.captionTrack?.id ?? "") else { return }
                                Haptics.select()
                                shorts.selectCaptions(shorts.captionTracks.first { $0.id == id })
                            }
                        )) {
                            Text("Off").tag("")
                            ForEach(shorts.captionTracks) { track in
                                Text(track.isAutoGenerated ? "\(track.name) (Made automatically)" : track.name).tag(track.id)
                            }
                        }
                        .pickerStyle(.menu)
                    }
                }
                Section("Playback speed") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Self.speeds, id: \.self) { speed in
                                Button {
                                    Haptics.select()
                                    shorts.setSpeed(speed)
                                } label: {
                                    Text(speed == 1 ? "Normal" : "\(speed.formatted())×")
                                        .font(KFont.labelLarge)
                                        .foregroundStyle(shorts.speed == speed ? c.onAccent : c.ink)
                                        .padding(.horizontal, 12)
                                        .frame(height: 34)
                                        .background(Capsule().fill(shorts.speed == speed ? c.accent : c.glassStrong))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
                Section("Quality") {
                    choice("Auto", detail: model.metered ? "Mobile data: your setting" : "Up to 1080p", selected: shorts.qualityOverride == nil) {
                        shorts.setQuality(nil)
                    }
                    ForEach(Self.qualities) { q in
                        choice(q.label + (q.rawValue >= 720 ? " HD" : ""), selected: shorts.qualityOverride == q) { shorts.setQuality(q) }
                    }
                }
                Section {
                    Toggle("Go on to the next Short", isOn: Binding(
                        get: { model.settings.settings.shortsAutoScroll },
                        set: { value in model.settings.update { $0.shortsAutoScroll = value } }
                    ))
                } footer: {
                    Text("When a Short ends, the next one comes instead of the same one again.")
                }
                Section {
                    if let token = reel?.notInterestedToken {
                        row("Not interested", icon: "hand.thumbsdown") { feedback(token, done: "You'll see fewer Shorts like this.") }
                    }
                    if let token = reel?.dontRecommendToken {
                        row("Don't recommend this channel", icon: "nosign") { feedback(token, done: "YouTube won't recommend this channel.") }
                    }
                    if reel?.notInterestedToken == nil && !model.account.isSignedIn {
                        Text("Sign in to YouTube to tell it what you're not interested in.")
                            .font(KFont.labelMedium).foregroundStyle(c.ink3)
                    }
                    row("Report", icon: "flag") { open(.report) }
                }
            }
            .tint(c.accent)
            .scrollContentBackground(.hidden)
            .disabled(sending)
        }
        .background(c.background)
    }

    private func open(_ kind: ShortsSheet.Kind) {
        AppModel.shared.ui.shortsSheet = ShortsSheet(kind: kind, videoId: videoId, shorts: shorts)
    }

    private func feedback(_ token: String, done: String) {
        sending = true
        Task {
            let ok = await shorts.sendFeedback(token, for: videoId)
            sending = false
            if ok {
                AppModel.shared.ui.shortsSheet = nil
                AppModel.shared.messages.show(done)
            } else {
                AppModel.shared.messages.error("YouTube didn't take that. Try again in a moment.")
            }
        }
    }

    private func row(_ title: String, icon: String, detail: String? = nil, action: @escaping () -> Void) -> some View {
        let c = theme.colors
        return Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(c.accent)
                    .frame(width: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(KFont.bodyMedium).foregroundStyle(c.ink).lineLimit(1)
                    if let detail { Text(detail).font(KFont.labelSmall).foregroundStyle(c.ink3) }
                }
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func choice(_ title: String, detail: String? = nil, selected: Bool, action: @escaping () -> Void) -> some View {
        let c = theme.colors
        return Button {
            Haptics.select()
            action()
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(KFont.bodyMedium).foregroundStyle(c.ink)
                    if let detail { Text(detail).font(KFont.labelSmall).foregroundStyle(c.ink3) }
                }
                Spacer()
                if selected {
                    Image(systemName: "checkmark").font(.system(size: 14, weight: .bold)).foregroundStyle(c.accent)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// ------------------------------------------------------------ description --

/** The whole description of a Short, as YouTube shows it when its title is tapped. */
private struct ShortsDescriptionSheet: View {
    @Environment(\.theme) private var theme
    let videoId: String
    let shorts: ShortsModel

    var body: some View {
        let c = theme.colors
        let details = shorts.details[videoId]
        let video = shorts.video(videoId)
        let reel = shorts.reels[videoId]
        VStack(spacing: 0) {
            SheetHeader(title: "Description")
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(details?.title ?? video?.title ?? "")
                        .font(KFont.titleMedium)
                        .foregroundStyle(c.ink)
                    HStack(spacing: 0) {
                        stat(details?.likesText ?? "–", "Likes")
                        stat(details?.shortViewsText?.replacingOccurrences(of: " views", with: "") ?? "–", "Views")
                        stat(details?.dateText ?? "–", details?.relativeDateText ?? "")
                    }
                    if let full = details?.viewsText {
                        Text(full).font(KFont.labelMedium).foregroundStyle(c.ink3)
                    }
                    if let sound = reel?.soundTitle, reel?.soundToken != nil {
                        Button {
                            AppModel.shared.ui.shortsSheet = ShortsSheet(kind: .sound, videoId: videoId, shorts: shorts)
                        } label: {
                            HStack(spacing: 10) {
                                RemoteImage(url: reel?.soundThumbnail, pixelSize: 96)
                                    .frame(width: 40, height: 40)
                                    .background(c.glassStrong)
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(sound).font(KFont.titleSmall).foregroundStyle(c.ink).lineLimit(1)
                                    Text("Shorts with this sound").font(KFont.labelSmall).foregroundStyle(c.ink3)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(c.ink3)
                            }
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(c.elevated))
                        }
                        .buttonStyle(.plain)
                    }
                    if let text = details?.description, !text.isEmpty {
                        LinkedText(text: text)
                            .font(KFont.bodyMedium)
                            .foregroundStyle(c.ink)
                            .textSelection(.enabled)
                    } else if details == nil {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                }
                .padding(16)
            }
        }
        .background(c.background)
    }

    private func stat(_ value: String, _ label: String) -> some View {
        let c = theme.colors
        return VStack(spacing: 2) {
            Text(value).font(KFont.titleSmall).foregroundStyle(c.ink).lineLimit(1).minimumScaleFactor(0.7)
            Text(label).font(KFont.labelSmall).foregroundStyle(c.ink3).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }
}

// ------------------------------------------------------------------ sound --

/** The Shorts that use a Short's sound; one tapped plays in the Shorts player with the others. */
private struct SoundSheet: View {
    @Environment(\.theme) private var theme
    let videoId: String
    let shorts: ShortsModel
    @State private var page: SoundPage?
    @State private var error: String?
    @State private var loadingMore = false

    var body: some View {
        let c = theme.colors
        let reel = shorts.reels[videoId]
        VStack(spacing: 0) {
            SheetHeader(title: reel?.soundTitle ?? "Sound", subtitle: page?.subtitle)
            if let page {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 3), GridItem(.flexible(), spacing: 3), GridItem(.flexible(), spacing: 3)], spacing: 3) {
                        ForEach(Array(page.videos.enumerated()), id: \.element.id) { index, video in
                            Button { play(page.videos, from: index) } label: {
                                Color.black
                                    .aspectRatio(9 / 16, contentMode: .fit)
                                    .overlay {
                                        RemoteImage(url: video.thumbnail ?? ShortsParser.frame(video.id), pixelSize: 360)
                                    }
                                    .overlay(alignment: .bottomLeading) {
                                        if let views = video.viewsText {
                                            Text(views)
                                                .font(KFont.labelSmall)
                                                .foregroundStyle(.white)
                                                .shadow(radius: 2)
                                                .padding(6)
                                        }
                                    }
                                    .clipped()
                            }
                            .buttonStyle(.plain)
                            .onAppear {
                                if index == page.videos.count - 1 { Task { await more() } }
                            }
                        }
                    }
                    if loadingMore { ProgressView().padding() }
                }
            } else if let error {
                ErrorState(message: error) { Task { await load() } }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(c.background)
        .task { await load() }
    }

    private func load() async {
        error = nil
        guard let token = shorts.reels[videoId]?.soundToken else {
            error = "YouTube doesn't list other Shorts for this sound."
            return
        }
        do {
            page = try await AppModel.shared.api.soundShorts(token)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func more() async {
        guard let token = page?.continuation, !loadingMore else { return }
        loadingMore = true
        defer { loadingMore = false }
        guard let next = try? await AppModel.shared.api.soundShorts(token) else { return }
        let seen = Set(page?.videos.map(\.id) ?? [])
        page?.videos += next.videos.filter { !seen.contains($0.id) }
        page?.continuation = next.continuation == token ? nil : next.continuation
    }

    private func play(_ videos: [VideoItem], from index: Int) {
        let model = AppModel.shared
        model.ui.shortsSheet = nil
        // A new viewer, over the Shorts tab or the viewer that was open.
        model.ui.shortsViewer = nil
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 350_000_000)
            model.openShorts(videos, start: index)
        }
    }
}

// ---------------------------------------------------------- youtube pages --

/**
 * A page of youtube.com, signed in as the account, for the few things YouTube
 * only offers there (its report form).
 */
struct YouTubePageSheet: View {
    @Environment(\.theme) private var theme
    let title: String
    let url: URL
    var note: String?

    var body: some View {
        let c = theme.colors
        VStack(spacing: 0) {
            SheetHeader(title: title)
            if let note {
                Text(note)
                    .font(KFont.labelMedium)
                    .foregroundStyle(c.ink3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }
            YouTubeWebView(url: url)
        }
        .background(c.background)
    }
}

private struct YouTubeWebView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        // The sign-in page's cookies, so it's the account that reports.
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = .all
        let view = WKWebView(frame: .zero, configuration: config)
        view.customUserAgent = BrowserIdentity.userAgent
        view.load(URLRequest(url: url))
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}
}
