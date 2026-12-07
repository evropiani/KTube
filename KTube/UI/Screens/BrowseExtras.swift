import AVFoundation
import Speech
import SwiftUI

// ---------------------------------------------------------------- hashtags --

/** youtube.com/hashtag/…: the hashtag, how many use it, and its videos. */
struct HashtagScreen: View {
    @Environment(\.theme) private var theme
    let tag: String
    @State private var feed: FeedModel?
    @State private var subtitle: String?

    var body: some View {
        let c = theme.colors
        Group {
            if let feed {
                FeedList(feed: feed, emptyTitle: "Nothing here", emptyMessage: "No videos with this hashtag.", emptyIcon: "number") {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("#\(tag)").font(KFont.headlineMedium).foregroundStyle(c.ink)
                        if let subtitle { Text(subtitle).font(KFont.labelMedium).foregroundStyle(c.ink3) }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(c.background)
        .navigationTitle("#\(tag)")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard feed == nil else { return }
            let tag = tag
            let model = FeedModel(first: {
                let page = try await AppModel.shared.api.hashtag(tag)
                return page.feed
            })
            feed = model
            await model.load()
            subtitle = try? await AppModel.shared.api.hashtag(tag).subtitle
        }
    }
}

// ------------------------------------------------------------------- posts --

/** A channel's Posts tab: text, pictures, polls and videos it posted. */
struct ChannelPostsView: View {
    @Environment(\.theme) private var theme
    let channelId: String
    @State private var posts: [ChannelPost] = []
    @State private var continuation: String?
    @State private var loading = true
    @State private var error: String?

    var body: some View {
        let c = theme.colors
        LazyVStack(alignment: .leading, spacing: 12) {
            if loading && posts.isEmpty {
                ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
            } else if let error, posts.isEmpty {
                ErrorState(message: error) { Task { await load() } }
            } else if posts.isEmpty {
                EmptyState(icon: "text.bubble", title: "No posts", message: "This channel hasn't posted anything.")
                    .padding(.top, 30)
            }
            ForEach(posts) { post in
                PostCard(post: post)
            }
            if continuation != nil {
                ProgressView().frame(maxWidth: .infinity).padding(20)
                    .task(id: posts.count) { await more() }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .background(c.background)
        .task(id: channelId) { if posts.isEmpty { await load() } }
    }

    private func load() async {
        loading = true
        error = nil
        do {
            let page = try await AppModel.shared.api.channelPosts(channelId)
            posts = page.posts
            continuation = page.continuation
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }

    private func more() async {
        guard let token = continuation else { return }
        guard let page = try? await AppModel.shared.api.postsContinuation(token) else {
            continuation = nil
            return
        }
        let seen = Set(posts.map(\.id))
        posts += page.posts.filter { !seen.contains($0.id) }
        continuation = page.continuation == token ? nil : page.continuation
    }
}

private struct PostCard: View {
    @Environment(\.theme) private var theme
    let post: ChannelPost

    var body: some View {
        let c = theme.colors
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Avatar(url: post.authorAvatar, name: post.author, size: 28)
                Text(post.author).font(KFont.labelLarge).foregroundStyle(c.ink)
                if let published = post.published {
                    Text(published).font(KFont.labelSmall).foregroundStyle(c.ink3)
                }
            }
            if !post.text.isEmpty {
                LinkedText(text: post.text)
                    .font(KFont.bodyMedium)
                    .foregroundStyle(c.ink)
                    .lineLimit(12)
            }
            if !post.images.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(post.images, id: \.self) { image in
                            RemoteImage(url: image, pixelSize: 800)
                                .frame(width: post.images.count == 1 ? 300 : 230, height: post.images.count == 1 ? 300 : 230)
                                .background(c.glassStrong)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }
                }
            }
            if let video = post.video {
                VideoRow(video: video)
            }
            if !post.pollChoices.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(post.pollChoices, id: \.self) { choice in
                        Text(choice)
                            .font(KFont.bodyMedium)
                            .foregroundStyle(c.ink)
                            .padding(.horizontal, 12)
                            .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(c.line))
                    }
                    if let votes = post.pollVotes {
                        Text(votes).font(KFont.labelSmall).foregroundStyle(c.ink3)
                    }
                }
            }
            if let likes = post.likes {
                Label(likes, systemImage: "hand.thumbsup").font(KFont.labelMedium).foregroundStyle(c.ink3)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(c.elevated))
    }
}

// ------------------------------------------------------------ voice search --

/**
 * Speaking a search: the iPhone's own speech recognition (on the phone when
 * it can be), with what's heard shown as it's heard.
 */
@MainActor
@Observable
final class VoiceSearch {
    private(set) var listening = false
    private(set) var heard = ""
    private(set) var error: String?
    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private var request: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored private var task: SFSpeechRecognitionTask?
    @ObservationIgnored private var silence: Task<Void, Never>?
    @ObservationIgnored var onFinish: (String) -> Void = { _ in }

    func start() {
        error = nil
        heard = ""
        SFSpeechRecognizer.requestAuthorization { status in
            Task { @MainActor in
                guard status == .authorized else {
                    self.error = "Speech recognition is off for KTube. Turn it on in the Settings app."
                    return
                }
                AVAudioApplication.requestRecordPermission { granted in
                    Task { @MainActor in
                        guard granted else {
                            self.error = "KTube may not use the microphone. Turn it on in the Settings app."
                            return
                        }
                        self.begin()
                    }
                }
            }
        }
    }

    private func begin() {
        let recognizer = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer()
        guard let recognizer, recognizer.isAvailable else {
            error = "Speech recognition isn't available right now."
            return
        }
        AppModel.shared.player.pause()
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            self.error = error.localizedDescription
            return
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
        self.request = request
        let input = engine.inputNode
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { buffer, _ in
            request.append(buffer)
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            self.error = error.localizedDescription
            stop(submit: false)
            return
        }
        listening = true
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let final = result?.isFinal ?? false
            Task { @MainActor in
                guard let self else { return }
                if let text { self.heard = text }
                if final || error != nil {
                    self.stop(submit: !self.heard.isEmpty)
                } else {
                    self.waitForSilence()
                }
            }
        }
    }

    /** A pause of a second and a half ends it, as in YouTube. */
    private func waitForSilence() {
        silence?.cancel()
        silence = Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled, listening else { return }
            stop(submit: !heard.isEmpty)
        }
    }

    func stop(submit: Bool) {
        silence?.cancel()
        guard listening || task != nil else { return }
        listening = false
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.cancel()
        task = nil
        request = nil
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, policy: .longFormVideo)
        if submit { onFinish(heard) }
    }
}

/** The sheet while a search is spoken. */
struct VoiceSearchSheet: View {
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var voice = VoiceSearch()

    var body: some View {
        let c = theme.colors
        VStack(spacing: 22) {
            Spacer()
            Text(voice.heard.isEmpty ? (voice.listening ? "Listening…" : " ") : voice.heard)
                .font(KFont.headlineSmall)
                .foregroundStyle(voice.heard.isEmpty ? c.ink3 : c.ink)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            if let error = voice.error {
                Text(error).font(KFont.bodyMedium).foregroundStyle(c.ink3).multilineTextAlignment(.center).padding(.horizontal, 24)
            }
            Button {
                if voice.listening { voice.stop(submit: !voice.heard.isEmpty) } else { voice.start() }
            } label: {
                Image(systemName: "mic.fill")
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 84, height: 84)
                    .background(Circle().fill(voice.listening ? Color(argb: 0xE5322D) : c.accent))
                    .scaleEffect(voice.listening ? 1.08 : 1)
                    .animation(voice.listening ? .easeInOut(duration: 0.7).repeatForever(autoreverses: true) : .default, value: voice.listening)
            }
            .accessibilityLabel(voice.listening ? "Stop listening" : "Speak")
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .background(c.background)
        .onAppear {
            voice.onFinish = { text in
                let ui = AppModel.shared.ui
                ui.searchQuery = text
                dismiss()
                AppModel.shared.submitSearch()
            }
            voice.start()
        }
        .onDisappear { voice.stop(submit: false) }
    }
}
