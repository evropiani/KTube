import SwiftUI
import UIKit

/** The sheets the watch page opens: comments, description, download, clip, player settings. */
struct WatchSheets: ViewModifier {
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        let model = AppModel.shared
        let ui = model.ui
        let player = model.player
        content
            .sheet(isPresented: Binding(get: { ui.commentsOpen }, set: { ui.commentsOpen = $0 })) {
                CommentsSheet()
                    .environment(\.theme, theme)
                    .presentationDetents([.fraction(0.62), .large])
                    // Scrolling scrolls the comments; only pulling the top of the sheet makes it taller.
                    .presentationContentInteraction(.scrolls)
                    .presentationBackgroundInteraction(.enabled(upThrough: .fraction(0.62)))
            }
            .sheet(isPresented: Binding(get: { ui.descriptionOpen }, set: { ui.descriptionOpen = $0 })) {
                DescriptionSheet()
                    .environment(\.theme, theme)
                    .presentationDetents([.fraction(0.62), .large])
                    .presentationContentInteraction(.scrolls)
                    .presentationBackgroundInteraction(.enabled(upThrough: .fraction(0.62)))
            }
            .sheet(item: Binding(get: { player.presentation == .expanded ? ui.downloadVideo : nil }, set: { ui.downloadVideo = $0 })) { video in
                DownloadSheet(video: video)
                    .environment(\.theme, theme)
                    .presentationDetents([.medium, .large])
            }
            .sheet(isPresented: Binding(get: { ui.clipOpen }, set: { ui.clipOpen = $0 })) {
                ClipSheet()
                    .environment(\.theme, theme)
                    .presentationDetents([.medium, .large])
                    .presentationBackgroundInteraction(.enabled(upThrough: .medium))
            }
            .sheet(isPresented: Binding(get: { ui.playerSettingsOpen }, set: { ui.playerSettingsOpen = $0 })) {
                PlayerSettingsSheet()
                    .environment(\.theme, theme)
                    .presentationDetents([.medium, .large])
            }
            .sheet(isPresented: Binding(get: { ui.cardsOpen }, set: { ui.cardsOpen = $0 })) {
                CardsSheet()
                    .environment(\.theme, theme)
                    .presentationDetents([.medium, .large])
            }
            .sheet(isPresented: Binding(get: { ui.tvLinkOpen }, set: { ui.tvLinkOpen = $0 })) {
                TVLinkSheet()
                    .environment(\.theme, theme)
                    .presentationDetents([.medium, .large])
            }
    }
}

/** A sheet's title row, with a close button. */
struct SheetHeader: View {
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    let title: String
    var subtitle: String?

    var body: some View {
        let c = theme.colors
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(KFont.titleLarge).foregroundStyle(c.ink)
            if let subtitle { Text(subtitle).font(KFont.labelMedium).foregroundStyle(c.ink3) }
            Spacer()
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(c.ink2)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(c.glassStrong))
            }
            .accessibilityLabel("Close")
        }
        .padding(.horizontal, 16)
        .padding(.top, 18)
        .padding(.bottom, 8)
    }
}

// ------------------------------------------------------------ comments --

struct CommentsSheet: View {
    @Environment(\.theme) private var theme
    /** The comments to show; nil for the video in the player. */
    var token: String? = nil
    /** The video they're under; nil for the video in the player. */
    var videoId: String? = nil
    @State private var comments: [Comment] = []
    @State private var createParams: String?
    @State private var draft = ""
    @State private var replyingTo: Comment?
    @State private var posting = false
    @FocusState private var composing: Bool
    @State private var continuation: String?
    @State private var count: String?
    @State private var sorts: [(title: String, token: String)] = []
    @State private var sortTitle = "Top"
    /** Which load of the list is the last one asked for. */
    @State private var listing = UUID()
    @State private var loading = true
    @State private var failed: String?

    var body: some View {
        let c = theme.colors
        VStack(spacing: 0) {
            HStack {
                SheetHeader(title: "Comments", subtitle: count)
            }
            if !sorts.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(sorts, id: \.title) { sort in
                            Button {
                                sortTitle = sort.title
                                Task { await load(sort.token) }
                            } label: {
                                Text(sort.title)
                                    .font(KFont.labelLarge)
                                    .foregroundStyle(sortTitle == sort.title ? (c.dark ? Color.black : Color.white) : c.ink)
                                    .padding(.horizontal, 14)
                                    .frame(height: 32)
                                    .background(Capsule().fill(sortTitle == sort.title ? c.ink : c.glassStrong))
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .padding(.bottom, 8)
            }
            Divider().overlay(c.line)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    if loading && comments.isEmpty {
                        ProgressView().frame(maxWidth: .infinity).padding(40)
                    } else if let failed, comments.isEmpty {
                        EmptyState(icon: "text.bubble", title: "Comments didn't load", message: failed)
                            .padding(.top, 40)
                    } else if comments.isEmpty {
                        EmptyState(icon: "text.bubble", title: "No comments", message: "Comments may be turned off for this video.")
                            .padding(.top, 40)
                    }
                    ForEach(comments) { comment in
                        CommentView(comment: comment) { target in
                            replyingTo = target
                            composing = true
                        }
                    }
                    if let continuation {
                        MoreRow(token: continuation) { await more() }
                    }
                }
                .padding(16)
            }
            composer
        }
        .background(c.background)
        .task { await load(token ?? AppModel.shared.player.details?.commentsToken) }
    }

    /** "Add a comment…" at the bottom, signed in; with a reply, who it's to. */
    @ViewBuilder
    private var composer: some View {
        let c = theme.colors
        let model = AppModel.shared
        if model.account.isSignedIn {
            VStack(alignment: .leading, spacing: 6) {
                if let replyingTo {
                    HStack(spacing: 6) {
                        Text("Replying to \(replyingTo.author)").font(KFont.labelMedium).foregroundStyle(c.ink3)
                        Button { self.replyingTo = nil } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(c.ink3)
                        }
                        .accessibilityLabel("Cancel the reply")
                    }
                }
                HStack(spacing: 10) {
                    TextField(replyingTo == nil ? "Add a comment…" : "Add a reply…", text: $draft, axis: .vertical)
                        .lineLimit(1...5)
                        .focused($composing)
                        .font(KFont.bodyMedium)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(c.glassStrong))
                    Button(action: post) {
                        if posting {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.up.circle.fill").font(.system(size: 30))
                                .foregroundStyle(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? c.ink3 : c.accent)
                        }
                    }
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || posting)
                    .accessibilityLabel("Post")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(c.background)
            .overlay(alignment: .top) { Divider().overlay(c.line) }
        }
    }

    private func post() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = AppModel.shared
        guard !text.isEmpty, let video = videoId ?? model.player.video?.id else { return }
        posting = true
        let target = replyingTo
        Task {
            do {
                if let target {
                    try await model.api.replyToComment(videoId: video, commentId: target.id, text: text, params: target.replyParams)
                    model.messages.show("Reply posted.")
                } else {
                    try await model.api.createComment(videoId: video, text: text, params: createParams)
                    let mine = Comment(id: "local-\(UUID().uuidString)", author: model.account.info?.name ?? "You", authorAvatar: model.account.info?.avatar, text: text, publishedText: "just now")
                    comments.insert(mine, at: 0)
                    model.messages.show("Comment posted.")
                }
                draft = ""
                replyingTo = nil
                composing = false
            } catch {
                model.messages.error(error.localizedDescription)
            }
            posting = false
        }
    }

    private func load(_ token: String?) async {
        guard let token else {
            loading = false
            return
        }
        // Another order picked before this one came: only the last pick counts.
        let mine = UUID()
        listing = mine
        loading = true
        failed = nil
        comments = []
        continuation = nil
        do {
            let page = try await AppModel.shared.api.comments(token)
            guard listing == mine else { return }
            comments = page.comments
            continuation = page.continuation
            if let params = page.createParams { createParams = params }
            if let text = page.countText { count = text.replacingOccurrences(of: " Comments", with: "") }
            if sorts.isEmpty { sorts = page.sortTokens }
            // The first page of a video's comments is only the header: fetch the comments themselves.
            if comments.isEmpty, let next = continuation {
                let more = try await AppModel.shared.api.comments(next)
                guard listing == mine else { return }
                comments = more.comments
                continuation = more.continuation
                if let params = more.createParams { createParams = params }
                if sorts.isEmpty { sorts = more.sortTokens }
                if count == nil, let text = more.countText { count = text.replacingOccurrences(of: " Comments", with: "") }
            }
        } catch {
            guard listing == mine else { return }
            failed = error.localizedDescription
        }
        loading = false
    }

    private func more() async -> Bool {
        guard let token = continuation else { return true }
        let page = try? await AppModel.shared.api.comments(token)
        guard token == continuation else { return true }
        guard let page else { return false }
        let seen = Set(comments.map(\.id))
        comments += page.comments.filter { !seen.contains($0.id) }
        continuation = page.continuation == token ? nil : page.continuation
        return true
    }
}

private struct CommentView: View {
    @Environment(\.theme) private var theme
    let comment: Comment
    var isReply = false
    /** Starts a reply to this comment (or, for a reply, to its thread). */
    var onReply: (Comment) -> Void = { _ in }
    @State private var liked: Bool?
    @State private var replies: [Comment] = []
    @State private var repliesToken: String?
    @State private var showingReplies = false
    @State private var loadingReplies = false

    var body: some View {
        let c = theme.colors
        HStack(alignment: .top, spacing: 10) {
            Avatar(url: comment.authorAvatar, name: comment.author, size: isReply ? 24 : 32)
                .onTapGesture {
                    let ui = AppModel.shared.ui
                    ui.commentsOpen = false
                    ui.shortsComments = nil
                    ui.shortsViewer = nil
                    AppModel.shared.openChannel(comment.authorChannelId)
                }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    if comment.isPinned { Image(systemName: "pin.fill").font(.system(size: 10)).foregroundStyle(c.ink3) }
                    Text(comment.author)
                        .font(KFont.labelMedium)
                        .foregroundStyle(comment.isCreator ? c.accent : c.ink2)
                    if let when = comment.publishedText {
                        Text("· \(when)").font(KFont.labelSmall).foregroundStyle(c.ink3)
                    }
                }
                LinkedText(text: comment.text)
                    .font(KFont.bodyMedium)
                    .foregroundStyle(c.ink)
                HStack(spacing: 16) {
                    let isLiked = liked ?? comment.isLiked
                    Button(action: toggleLike) {
                        Label(isLiked ? (comment.likesTextLiked ?? comment.likesText ?? "") : (comment.likesText ?? ""),
                              systemImage: isLiked ? "hand.thumbsup.fill" : "hand.thumbsup")
                            .labelStyle(.titleAndIcon)
                            .foregroundStyle(isLiked ? c.accent : c.ink3)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isLiked ? "Unlike" : "Like")
                    if comment.isHearted {
                        Image(systemName: "heart.fill").foregroundStyle(Color(argb: 0xE5322D))
                    }
                    if AppModel.shared.account.isSignedIn {
                        Button("Reply") { onReply(comment) }
                            .buttonStyle(.plain)
                            .foregroundStyle(c.ink3)
                    }
                }
                .font(KFont.labelSmall)
                .foregroundStyle(c.ink3)
                if !isReply, comment.replyCount > 0, comment.repliesToken != nil {
                    Button {
                        if showingReplies {
                            showingReplies = false
                        } else {
                            showingReplies = true
                            if replies.isEmpty { Task { await loadReplies(comment.repliesToken) } }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: showingReplies ? "chevron.up" : "chevron.down")
                            Text("\(comment.replyCount) \(comment.replyCount == 1 ? "reply" : "replies")")
                        }
                        .font(KFont.labelLarge)
                        .foregroundStyle(c.accent)
                    }
                    .padding(.top, 2)
                    if showingReplies {
                        VStack(alignment: .leading, spacing: 14) {
                            ForEach(replies) { reply in
                                // A reply to a reply goes into the same thread, as in YouTube.
                                CommentView(comment: reply, isReply: true) { _ in onReply(comment) }
                            }
                            if loadingReplies {
                                ProgressView()
                            } else if repliesToken != nil {
                                Button("Show more replies") { Task { await loadReplies(repliesToken) } }
                                    .font(KFont.labelLarge)
                                    .foregroundStyle(c.accent)
                            }
                        }
                        .padding(.top, 8)
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func toggleLike() {
        let model = AppModel.shared
        let isLiked = liked ?? comment.isLiked
        guard let action = isLiked ? comment.unlikeAction : comment.likeAction else {
            model.messages.show(model.account.isSignedIn ? "YouTube doesn't let this comment be liked." : "Sign in to YouTube (Settings → Account) to like comments.")
            return
        }
        Haptics.tap()
        liked = !isLiked
        Task {
            do {
                try await model.api.performCommentAction(action)
            } catch {
                liked = isLiked
                model.messages.error(error.localizedDescription)
            }
        }
    }

    private func loadReplies(_ token: String?) async {
        guard let token, !loadingReplies else { return }
        loadingReplies = true
        defer { loadingReplies = false }
        guard let page = try? await AppModel.shared.api.comments(token) else { return }
        replies += page.comments
        repliesToken = page.continuation
    }
}

/**
 * Text with its links and timestamps made tappable: a timestamp seeks the
 * video, a YouTube link opens in KTube, anything else in Safari.
 */
struct LinkedText: View {
    let text: String

    var body: some View {
        Text(Self.attributed(text))
            .tint(Color(argb: 0x3EA6FF))
            .environment(\.openURL, OpenURLAction { url in
                if url.scheme == "ktube-seek", let seconds = Double(url.host ?? "") {
                    // A time in a Short's comments means that Short: nothing to seek in the main player.
                    guard AppModel.shared.ui.shortsComments == nil, AppModel.shared.ui.shortsSheet == nil else { return .handled }
                    AppModel.shared.player.seek(to: seconds)
                    AppModel.shared.ui.descriptionOpen = false
                    AppModel.shared.ui.commentsOpen = false
                    return .handled
                }
                if let host = url.host?.lowercased(), host.hasSuffix("youtube.com") || host == "youtu.be",
                   AppModel.shared.handle(link: url.absoluteString) {
                    AppModel.shared.ui.descriptionOpen = false
                    AppModel.shared.ui.commentsOpen = false
                    AppModel.shared.ui.shortsComments = nil
                    AppModel.shared.ui.shortsSheet = nil
                    return .handled
                }
                return .systemAction
            })
    }

    static func attributed(_ text: String) -> AttributedString {
        var result = AttributedString(text)
        let ns = text as NSString
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
            for match in detector.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                guard let url = match.url, let range = Range(match.range, in: text), let attributed = Range(range, in: result) else { continue }
                result[attributed].link = Links.clean(url)
            }
        }
        // Hashtags open their page, as on YouTube.
        if let regex = try? NSRegularExpression(pattern: #"(?<![\w&])#([\p{L}\p{N}_]+)"#) {
            for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                let tag = ns.substring(with: match.range(at: 1))
                guard tag.contains(where: \.isLetter),
                      let encoded = tag.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
                      let range = Range(match.range, in: text), let attributed = Range(range, in: result),
                      result[attributed].link == nil else { continue }
                result[attributed].link = URL(string: "https://www.youtube.com/hashtag/\(encoded)")
            }
        }
        if let regex = try? NSRegularExpression(pattern: #"(?<![\d:])(\d{1,2}:)?\d{1,2}:\d{2}(?![\d:])"#) {
            for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                let stamp = ns.substring(with: match.range)
                guard let seconds = Format.parseTimestamp(stamp), let range = Range(match.range, in: text), let attributed = Range(range, in: result) else { continue }
                if result[attributed].link == nil {
                    result[attributed].link = URL(string: "ktube-seek://\(seconds)")
                }
            }
        }
        return result
    }
}

// --------------------------------------------------------- description --

struct DescriptionSheet: View {
    @Environment(\.theme) private var theme

    var body: some View {
        let c = theme.colors
        let player = AppModel.shared.player
        let details = player.details
        VStack(spacing: 0) {
            SheetHeader(title: "Description")
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(details?.title ?? player.video?.title ?? "")
                        .font(KFont.titleMedium)
                        .foregroundStyle(c.ink)
                    HStack(spacing: 0) {
                        Stat(value: details?.likesText ?? "–", label: "Likes")
                        Stat(value: details?.shortViewsText?.replacingOccurrences(of: " views", with: "") ?? "–", label: "Views")
                        Stat(value: details?.dateText ?? "–", label: details?.relativeDateText ?? "")
                    }
                    if let full = details?.viewsText {
                        Text(full).font(KFont.labelMedium).foregroundStyle(c.ink3)
                    }
                    if let chapters = details?.chapters, !chapters.isEmpty {
                        Text("Chapters").font(KFont.titleSmall).foregroundStyle(c.ink)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(Array(chapters.enumerated()), id: \.offset) { _, chapter in
                                    Button {
                                        player.seek(to: chapter.start)
                                        AppModel.shared.ui.descriptionOpen = false
                                    } label: {
                                        VStack(alignment: .leading, spacing: 4) {
                                            RemoteImage(url: chapter.thumbnail, pixelSize: 320)
                                                .frame(width: 140, height: 79)
                                                .background(c.glassStrong)
                                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                            Text(chapter.title).font(KFont.labelMedium).foregroundStyle(c.ink).lineLimit(2)
                                            Text(Format.clock(chapter.start)).font(KFont.labelSmall).foregroundStyle(c.accent)
                                        }
                                        .frame(width: 140, alignment: .leading)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    LinkedText(text: details?.description ?? player.stream?.shortDescription ?? "")
                        .font(KFont.bodyMedium)
                        .foregroundStyle(c.ink)
                        .textSelection(.enabled)
                }
                .padding(16)
            }
        }
        .background(c.background)
    }
}

private struct Stat: View {
    @Environment(\.theme) private var theme
    let value: String
    let label: String

    var body: some View {
        VStack(spacing: 2) {
            Text(value).font(KFont.titleSmall).foregroundStyle(theme.colors.ink).lineLimit(1).minimumScaleFactor(0.7)
            Text(label).font(KFont.labelSmall).foregroundStyle(theme.colors.ink3).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }
}

// ------------------------------------------------------------ download --

/** Choosing what to download: a size of the video, or just its sound. */
struct DownloadSheet: View {
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    let video: VideoItem
    @State private var stream: StreamInfo?
    @State private var failed: String?
    /** The size picked in the dropdown; nil: the one the setting asks for. */
    @State private var chosenHeight: Int?

    var body: some View {
        let c = theme.colors
        let model = AppModel.shared
        VStack(spacing: 0) {
            SheetHeader(title: "Download", subtitle: nil)
            Text(video.title.isEmpty ? (stream?.title ?? "") : video.title)
                .font(KFont.bodyMedium)
                .foregroundStyle(c.ink2)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
            ScrollView {
                VStack(spacing: 8) {
                    if let stream {
                        if !stream.downloadHeights.isEmpty {
                            // One dropdown for the size, rather than a row per size.
                            let height = chosenHeight ?? preferredHeight(stream)
                            VStack(spacing: 12) {
                                HStack(spacing: 14) {
                                    Image(systemName: "film")
                                        .font(.system(size: 17, weight: .semibold))
                                        .foregroundStyle(c.accent)
                                        .frame(width: 28)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Video").font(KFont.titleSmall).foregroundStyle(c.ink)
                                        Text(sizeText(height, stream: stream)).font(KFont.labelMedium).foregroundStyle(c.ink3)
                                    }
                                    Spacer(minLength: 8)
                                    Picker("Quality", selection: Binding(
                                        get: { height },
                                        set: { value in
                                            Haptics.select()
                                            chosenHeight = value
                                        }
                                    )) {
                                        ForEach(stream.downloadHeights, id: \.self) { h in
                                            Text("\(h)p" + (h >= 720 ? " HD" : "")).tag(h)
                                        }
                                    }
                                    .pickerStyle(.menu)
                                    .tint(c.accent)
                                }
                                Button {
                                    Haptics.tap()
                                    model.downloads.download(merged(stream), kind: .video, height: height)
                                    dismiss()
                                } label: {
                                    Label("Download \(height)p", systemImage: "arrow.down")
                                        .font(KFont.labelLarge)
                                        .foregroundStyle(c.onAccent)
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 44)
                                        .background(Capsule().fill(c.accent))
                                }
                                .buttonStyle(PressScaleStyle())
                            }
                            .padding(14)
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(c.elevated))
                        }
                        if let audio = stream.appleAudioFormats.first {
                            OptionRow(icon: "music.note", title: "Sound only", detail: "M4A · About \(Format.bytes(audio.estimatedSize(duration: stream.duration)))") {
                                model.downloads.download(merged(stream), kind: .audio, height: nil)
                                dismiss()
                            }
                        }
                        if stream.downloadHeights.isEmpty && stream.appleAudioFormats.isEmpty {
                            EmptyState(icon: "arrow.down.circle", title: "Can't download this one", message: stream.isLive ? "Live streams can't be downloaded while they're live." : "YouTube didn't offer a file KTube can save.")
                                .padding(.top, 20)
                        }
                        Toggle("Also save videos to Photos", isOn: Binding(
                            get: { model.settings.settings.downloadsToPhotos },
                            set: { value in model.settings.update { $0.downloadsToPhotos = value } }
                        ))
                        .font(KFont.bodyMedium)
                        .tint(c.accent)
                        .padding(.horizontal, 4)
                        .padding(.top, 10)
                    } else if let failed {
                        ErrorState(message: failed) { Task { await load() } }
                            .padding(.top, 20)
                    } else {
                        ProgressView().padding(40)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 20)
            }
        }
        .background(c.background)
        .task { await load() }
    }

    /** "MP4 · About 85 MB": what the size picked comes to. */
    private func sizeText(_ height: Int, stream: StreamInfo) -> String {
        let pair = stream.downloadPair(maxHeight: height)
        let size = (pair.video?.estimatedSize(duration: stream.duration) ?? 0) + (pair.audio?.estimatedSize(duration: stream.duration) ?? 0)
        return size > 0 ? "MP4 · About \(Format.bytes(size))" : "MP4"
    }

    private func preferredHeight(_ stream: StreamInfo) -> Int {
        let wanted = AppModel.shared.settings.settings.downloadQuality.rawValue
        return stream.downloadHeights.first { $0 <= (wanted > 0 ? wanted : 1080) } ?? stream.downloadHeights.last ?? 0
    }

    private func merged(_ stream: StreamInfo) -> VideoItem {
        var v = video
        if v.title.isEmpty { v.title = stream.title }
        if v.channelName == nil { v.channelName = stream.author }
        if v.channelId == nil { v.channelId = stream.channelId }
        return v
    }

    private func load() async {
        failed = nil
        let player = AppModel.shared.player
        if let current = player.stream, current.videoId == video.id {
            stream = current
            return
        }
        do {
            stream = try await AppModel.shared.api.player(video.id)
        } catch {
            failed = error.localizedDescription
        }
    }
}

struct OptionRow: View {
    @Environment(\.theme) private var theme
    let icon: String
    let title: String
    let detail: String
    var recommended = false
    var selected = false
    let action: () -> Void

    var body: some View {
        let c = theme.colors
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(c.accent)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(title).font(KFont.titleSmall).foregroundStyle(c.ink)
                        if recommended {
                            Text("Your setting").font(KFont.labelSmall).foregroundStyle(c.accent)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Capsule().fill(c.accentSoft))
                        }
                    }
                    Text(detail).font(KFont.labelMedium).foregroundStyle(c.ink3)
                }
                Spacer()
                Image(systemName: selected ? "checkmark" : "arrow.down")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(selected ? c.accent : c.ink3)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 60)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(c.elevated))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
    }
}

// ------------------------------------------------------------ settings --

/** Quality, speed, captions and more, for the video playing. */
struct PlayerSettingsSheet: View {
    @Environment(\.theme) private var theme

    private static let speeds: [Double] = [0.25, 0.5, 0.75, 1, 1.25, 1.5, 1.75, 2, 2.5, 3]

    var body: some View {
        let c = theme.colors
        let model = AppModel.shared
        let player = model.player
        let heights: [Int] = {
            guard let stream = player.stream else { return [1080, 720, 480, 360] }
            if stream.hlsURL != nil {
                // HLS carries every size up to the largest the video has.
                let top = stream.formats.compactMap(\.height).max() ?? 1080
                return VideoQuality.fixed.map(\.rawValue).filter { $0 <= top }
            }
            return stream.downloadHeights.isEmpty ? [720, 480, 360] : stream.downloadHeights
        }()
        VStack(spacing: 0) {
            SheetHeader(title: "Playback")
            List {
                Section {
                    // A dropdown rather than a row per size.
                    Picker("Quality", selection: Binding(
                        get: { player.quality },
                        set: { value in
                            guard value != player.quality else { return }
                            Haptics.select()
                            player.setQuality(value)
                        }
                    )) {
                        Text("Auto").tag(VideoQuality.auto)
                        ForEach(VideoQuality.fixed.filter { heights.contains($0.rawValue) || $0 == player.quality }) { q in
                            Text(Self.qualityTitle(q)).tag(q)
                        }
                    }
                    .pickerStyle(.menu)
                } footer: {
                    if player.quality == .auto {
                        Text(model.metered ? "Auto on mobile data: up to \(model.settings.settings.cellularQuality.label)" : "Auto: the best your connection allows")
                    }
                }
                Section("Speed") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Self.speeds, id: \.self) { speed in
                                Button {
                                    Haptics.select()
                                    player.setSpeed(speed)
                                } label: {
                                    Text(speed == 1 ? "Normal" : "\(speed.formatted())×")
                                        .font(KFont.labelLarge)
                                        .foregroundStyle(player.speed == speed ? c.onAccent : c.ink)
                                        .padding(.horizontal, 12)
                                        .frame(height: 34)
                                        .background(Capsule().fill(player.speed == speed ? c.accent : c.glassStrong))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
                if player.audioChoices.count > 1 {
                    Section("Audio language") {
                        // A dropdown: some videos come in dozens of languages.
                        Picker("Language", selection: Binding(
                            get: { player.audioChoice ?? "" },
                            set: { id in
                                guard !id.isEmpty, id != player.audioChoice else { return }
                                Haptics.select()
                                player.selectAudio(id)
                            }
                        )) {
                            if player.audioChoice == nil { Text("–").tag("") }
                            ForEach(player.audioChoices) { audio in
                                Text(Self.menuTitle(audio.title, audio.detail)).tag(audio.id)
                            }
                        }
                        .pickerStyle(.menu)
                    }
                }
                if !player.captionTracks.isEmpty {
                    Section("Captions") {
                        Picker("Language", selection: Binding(
                            get: { player.captionTrack?.id ?? "" },
                            set: { id in
                                guard id != (player.captionTrack?.id ?? "") else { return }
                                Haptics.select()
                                player.selectCaptions(player.captionTracks.first { $0.id == id })
                            }
                        )) {
                            Text("Off").tag("")
                            ForEach(player.captionTracks) { track in
                                Text(Self.menuTitle(track.name, track.isAutoGenerated ? "Made automatically" : nil)).tag(track.id)
                            }
                        }
                        .pickerStyle(.menu)
                        if let track = player.captionTrack {
                            Menu {
                                ForEach(Languages.common.filter { !track.languageCode.hasPrefix($0.code) }, id: \.code) { language in
                                    Button(language.name) { player.selectCaptions(track, translateTo: language.code) }
                                }
                            } label: {
                                HStack {
                                    Label("Translate", systemImage: "character.bubble")
                                    Spacer()
                                    if let to = player.captionTranslation {
                                        Text(Languages.name(to)).foregroundStyle(c.ink3)
                                    }
                                }
                            }
                        }
                    }
                }
                Section("Sleep timer") {
                    Picker("Stop playing", selection: Binding(
                        get: { sleepChoice(player.sleepTimer) },
                        set: { player.setSleepTimer(minutes: $0 < 0 ? nil : $0) }
                    )) {
                        Text("Off").tag(-1)
                        ForEach([5, 10, 15, 30, 45, 60, 90], id: \.self) { Text("In \($0) minutes").tag($0) }
                        Text("At the end of this video").tag(0)
                    }
                    if case .at(let end) = player.sleepTimer {
                        Text("Stops at \(end.formatted(date: .omitted, time: .shortened))").font(KFont.labelMedium).foregroundStyle(c.ink3)
                    }
                }
                Section {
                    if let cards = player.extras?.cards, !cards.isEmpty {
                        Button {
                            AppModel.shared.ui.playerSettingsOpen = false
                            AppModel.shared.ui.cardsOpen = true
                        } label: {
                            Label("Cards (\(cards.count))", systemImage: "info.circle")
                        }
                    }
                    Button {
                        AppModel.shared.ui.playerSettingsOpen = false
                        AppModel.shared.ui.tvLinkOpen = true
                    } label: {
                        Label("Watch on TV", systemImage: "tv")
                    }
                }
                Section {
                    Toggle("Loop this video", isOn: Binding(get: { player.loop }, set: { player.loop = $0 }))
                    Toggle("Autoplay next video", isOn: Binding(
                        get: { model.settings.settings.autoplay },
                        set: { value in model.settings.update { $0.autoplay = value } }
                    ))
                    Toggle("Skip sponsors (SponsorBlock)", isOn: Binding(
                        get: { model.settings.settings.sponsorBlock },
                        set: { value in model.settings.update { $0.sponsorBlock = value } }
                    ))
                }
                if let stream = player.stream {
                    Section("About this stream") {
                        LabeledContent("Played as", value: player.playingOffline ? "Downloaded file" : (stream.hlsURL != nil ? "HLS (native)" : "MP4 (native)"))
                        LabeledContent("Picture", value: player.videoAspect > 0 ? String(format: "%.2f : 1", Double(player.videoAspect)) : "–")
                        if !player.segments.isEmpty {
                            LabeledContent("Sponsor segments", value: "\(player.segments.count)")
                        }
                    }
                }
            }
            .tint(c.accent)
            .scrollContentBackground(.hidden)
        }
        .background(c.background)
    }

    /** "1080p HD", "480p". */
    static func qualityTitle(_ quality: VideoQuality) -> String {
        quality.label + (quality.rawValue >= 720 ? " HD" : "")
    }

    /** One line in a dropdown: "German (dubbed)". */
    private static func menuTitle(_ title: String, _ detail: String?) -> String {
        guard let detail, !detail.isEmpty else { return title }
        return "\(title) (\(detail))"
    }

    private func sleepChoice(_ timer: PlayerModel.SleepTimer?) -> Int {
        switch timer {
        case .none: return -1
        case .endOfVideo: return 0
        case .at(let end):
            // The choice it was set with, near enough.
            let left = Int((end.timeIntervalSinceNow / 60).rounded(.up))
            return [5, 10, 15, 30, 45, 60, 90].first { $0 >= left } ?? 90
        }
    }
}
