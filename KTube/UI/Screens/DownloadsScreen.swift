import AVKit
import SwiftUI
import UIKit

/** Downloads: what's coming, what's saved, and clips. Everything here plays without a connection. */
struct DownloadsScreen: View {
    @Environment(\.theme) private var theme
    @State private var confirmDeleteAll = false
    @State private var showClips = false
    @State private var playing: DownloadRecord?

    var body: some View {
        let c = theme.colors
        let model = AppModel.shared
        let downloads = model.downloads
        let records = showClips ? downloads.clips : downloads.saved
        List {
            Section {
                BrandBar {
                    if !downloads.records.isEmpty {
                        Menu {
                            Button(role: .destructive) { confirmDeleteAll = true } label: { Label("Delete All Downloads", systemImage: "trash") }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(c.ink)
                        }
                    }
                    AccountButton()
                }
                .listRowInsets(EdgeInsets())
                Picker("Show", selection: $showClips) {
                    Text("Videos").tag(false)
                    Text("Clips").tag(true)
                }
                .pickerStyle(.segmented)
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 8, trailing: 16))
                if !downloads.records.isEmpty {
                    Text("\(downloads.records.count) saved · \(Format.bytes(downloads.totalBytes)) · also in the Files app under KTube")
                        .font(KFont.labelSmall)
                        .foregroundStyle(c.ink3)
                        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 8, trailing: 16))
                }
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)

            if !downloads.active.isEmpty && !showClips {
                Section {
                    ForEach(downloads.active) { job in
                        ActiveRow(job: job)
                            .listRowBackground(Color.clear)
                    }
                } header: {
                    Text("Downloading").font(KFont.titleSmall).foregroundStyle(c.ink)
                }
            }

            Section {
                if records.isEmpty && (showClips || downloads.active.isEmpty) {
                    EmptyState(
                        icon: showClips ? "scissors" : "arrow.down.circle",
                        title: showClips ? "No clips yet" : "No downloads yet",
                        message: showClips ? "Tap Clip under a video to save a part of it." : "Tap Download under a video to keep it on this phone and watch it anywhere, without ads."
                    )
                    .padding(.top, 50)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
                ForEach(records) { record in
                    RecordRow(record: record) { playing = record }
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 12))
                        .swipeActions {
                            Button(role: .destructive) { downloads.delete(record) } label: { Label("Delete", systemImage: "trash") }
                        }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(c.background)
        .toolbar(.hidden, for: .navigationBar)
        .confirmationDialog("Delete all downloads?", isPresented: $confirmDeleteAll, titleVisibility: .visible) {
            Button("Delete All", role: .destructive) { downloads.deleteAll() }
        } message: {
            Text("This frees \(Format.bytes(downloads.totalBytes)) on this phone.")
        }
        .fullScreenCover(item: $playing) { ClipPlayer(url: downloads.fileURL($0)) }
    }
}

/** A clip, played in iOS's own player: it's a few minutes at most, and has nothing else to it. */
private struct ClipPlayer: View {
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer

    init(url: URL) {
        _player = State(initialValue: AVPlayer(url: url))
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()
            VideoPlayer(player: player).ignoresSafeArea(edges: .bottom)
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(.black.opacity(0.6)))
            }
            .padding(12)
            .accessibilityLabel("Close")
        }
        .onAppear {
            AppModel.shared.player.pause()
            try? AVAudioSession.sharedInstance().setActive(true)
            player.play()
        }
        .onDisappear { player.pause() }
    }
}

private struct ActiveRow: View {
    @Environment(\.theme) private var theme
    let job: ActiveDownload

    var body: some View {
        let c = theme.colors
        let downloads = AppModel.shared.downloads
        HStack(spacing: 12) {
            Thumbnail(video: job.video, corner: 8).frame(width: 110)
            VStack(alignment: .leading, spacing: 6) {
                Text(job.video.title).font(KFont.labelLarge).foregroundStyle(c.ink).lineLimit(2)
                switch job.state {
                case .failed(let why):
                    Text(why).font(KFont.labelSmall).foregroundStyle(c.danger).lineLimit(2)
                case .merging:
                    Text("Putting it together…").font(KFont.labelSmall).foregroundStyle(c.ink3)
                case .queued:
                    Text("Waiting…").font(KFont.labelSmall).foregroundStyle(c.ink3)
                case .downloading:
                    ProgressView(value: job.progress).tint(c.accent)
                    Text("\(Int(job.progress * 100))% · \(job.kind == .audio ? "Sound" : job.height.map { "\($0)p" } ?? "Video")")
                        .font(KFont.labelSmall)
                        .foregroundStyle(c.ink3)
                }
            }
            Spacer(minLength: 0)
            if case .failed = job.state {
                Button { downloads.retry(job.id) } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless)
            }
            Button { downloads.cancel(job.id) } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(c.ink3) }
                .buttonStyle(.borderless)
                .accessibilityLabel("Cancel")
        }
        .padding(.vertical, 4)
    }
}

private struct RecordRow: View {
    @Environment(\.theme) private var theme
    let record: DownloadRecord
    let playClip: () -> Void

    var body: some View {
        let c = theme.colors
        let model = AppModel.shared
        let url = model.downloads.fileURL(record)
        Button {
            if record.kind == .clip {
                playClip()
            } else {
                model.play(record.video)
            }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                ZStack(alignment: .bottomTrailing) {
                    c.glassStrong
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .overlay { RemoteImage(url: record.video.thumbnailURL, pixelSize: 480) }
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    Badge(text: Format.clock(record.duration), color: .black.opacity(0.75))
                }
                .frame(width: 140)
                VStack(alignment: .leading, spacing: 4) {
                    Text(record.video.title).font(KFont.labelLarge).foregroundStyle(c.ink).lineLimit(2).multilineTextAlignment(.leading)
                    Text(record.video.channelName ?? "").font(KFont.labelSmall).foregroundStyle(c.ink3).lineLimit(1)
                    Text("\(record.label) · \(Format.bytes(record.bytes))\(record.clipStart.map { " · from \(Format.clock($0))" } ?? "")")
                        .font(KFont.labelSmall)
                        .foregroundStyle(c.ink3)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button { if record.kind == .clip { playClip() } else { model.play(record.video) } } label: { Label("Play", systemImage: "play.fill") }
            if record.kind != .audio {
                Button { Task { if await PhotoSaver.saveVideo(url) { model.messages.success("Saved to Photos") } } } label: {
                    Label("Save to Photos", systemImage: "photo.on.rectangle")
                }
            }
            Button { model.ui.shareItem = ShareItem(items: [url]) } label: { Label("Share File", systemImage: "square.and.arrow.up") }
            if let channel = record.video.channelId {
                Button { model.openChannel(channel) } label: { Label("Go to Channel", systemImage: "person.crop.square") }
            }
            Button(role: .destructive) { model.downloads.delete(record) } label: { Label("Delete", systemImage: "trash") }
        }
    }
}

// --------------------------------------------------------------- search --

/** Search: suggestions and past searches while typing, results with filters once searched. */
struct SearchScreen: View {
    @Environment(\.theme) private var theme
    @State private var results = FeedModel(first: { FeedPage() })
    @State private var suggestions: [String] = []
    @State private var filter = SearchFilter()
    @State private var showFilters = false
    @State private var searchedFor = ""

    var body: some View {
        let c = theme.colors
        let model = AppModel.shared
        let ui = model.ui
        let showingResults = !ui.submittedQuery.isEmpty && ui.searchQuery == ui.submittedQuery
        Group {
            if showingResults {
                FeedList(feed: results, emptyTitle: "No results", emptyMessage: "Try other words or fewer filters.", emptyIcon: "magnifyingglass") {
                    HStack(spacing: 8) {
                        Text(ui.submittedQuery).font(KFont.titleLarge).foregroundStyle(c.ink).lineLimit(1)
                        Spacer()
                        Button { showFilters = true } label: {
                            Label("Filters", systemImage: filter.isDefault ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                                .font(KFont.labelLarge)
                                .foregroundStyle(filter.isDefault ? c.ink : c.accent)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 12)
                }
            } else {
                SuggestionList(suggestions: suggestions)
            }
        }
        .background(c.background)
        .toolbar(.hidden, for: .navigationBar)
        .task(id: ui.submittedQuery + "\(filter.hashValue)") {
            let query = ui.submittedQuery
            guard !query.isEmpty, query + "\(filter.hashValue)" != searchedFor else { return }
            searchedFor = query + "\(filter.hashValue)"
            let f = filter
            results.reset { try await AppModel.shared.api.search(query, filter: f) }
            results.more = { try await AppModel.shared.api.searchContinuation($0) }
            await results.load()
        }
        .task(id: ui.searchQuery) {
            let query = ui.searchQuery
            guard !query.trimmingCharacters(in: .whitespaces).isEmpty else {
                suggestions = []
                return
            }
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard !Task.isCancelled, let list = try? await model.api.suggestions(query), !Task.isCancelled else { return }
            suggestions = list
        }
        .sheet(isPresented: $showFilters) {
            SearchFilters(filter: $filter)
                .environment(\.theme, theme)
                .presentationDetents([.medium, .large])
        }
    }
}

private struct SuggestionList: View {
    @Environment(\.theme) private var theme
    let suggestions: [String]

    var body: some View {
        let c = theme.colors
        let model = AppModel.shared
        let typed = model.ui.searchQuery.trimmingCharacters(in: .whitespaces)
        let past = model.library.searches.filter { typed.isEmpty || $0.localizedCaseInsensitiveContains(typed) }.prefix(typed.isEmpty ? 20 : 4)
        List {
            if typed.isEmpty && past.isEmpty {
                EmptyState(icon: "magnifyingglass", title: "Search YouTube", message: "Videos, channels and playlists. You can paste a YouTube link here too.")
                    .padding(.top, 80)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            ForEach(Array(past), id: \.self) { query in
                row(icon: "clock.arrow.circlepath", text: query)
                    .swipeActions {
                        Button(role: .destructive) { model.library.removeSearch(query) } label: { Label("Remove", systemImage: "trash") }
                    }
            }
            ForEach(suggestions.filter { s in !past.contains { $0.caseInsensitiveCompare(s) == .orderedSame } }, id: \.self) { suggestion in
                row(icon: "magnifyingglass", text: suggestion)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.immediately)
        .foregroundStyle(c.ink)
    }

    private func row(icon: String, text: String) -> some View {
        let c = theme.colors
        return HStack(spacing: 14) {
            Image(systemName: icon).foregroundStyle(c.ink3).frame(width: 22)
            Text(text).font(KFont.bodyLarge).foregroundStyle(c.ink).lineLimit(1)
            Spacer()
            Button {
                AppModel.shared.ui.searchQuery = text + " "
            } label: {
                Image(systemName: "arrow.up.left").foregroundStyle(c.ink3)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Edit")
        }
        .contentShape(Rectangle())
        .onTapGesture {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            AppModel.shared.submitSearch(text)
        }
        .listRowBackground(Color.clear)
    }
}

private struct SearchFilters: View {
    @Environment(\.theme) private var theme
    @Binding var filter: SearchFilter

    var body: some View {
        let c = theme.colors
        VStack(spacing: 0) {
            SheetHeader(title: "Filters")
            Form {
                Picker("Sort by", selection: $filter.sort) {
                    ForEach(SearchFilter.Sort.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Picker("Type", selection: $filter.kind) {
                    ForEach(SearchFilter.Kind.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Picker("Upload date", selection: $filter.uploadDate) {
                    ForEach(SearchFilter.UploadDate.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Picker("Length", selection: $filter.duration) {
                    ForEach(SearchFilter.Duration.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Toggle("Live now", isOn: $filter.live)
                Toggle("HD", isOn: $filter.hd)
                if !filter.isDefault {
                    Button("Reset Filters", role: .destructive) { filter = SearchFilter() }
                }
            }
            .tint(c.accent)
            .scrollContentBackground(.hidden)
        }
        .background(c.background)
    }
}
