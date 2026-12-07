import SwiftUI

/**
 * "Save to playlist": the account's YouTube playlists with a tick where the
 * video is in already, and a new playlist. Signed out, KTube's own Watch
 * Later on the phone.
 */
struct SaveToPlaylistSheet: View {
    @Environment(\.theme) private var theme
    let video: VideoItem
    @State private var choices: [PlaylistChoice]?
    @State private var error: String?
    @State private var busy: Set<String> = []
    @State private var creating = false
    @State private var newTitle = ""
    @State private var newPrivacy: PlaylistPrivacy = .private

    var body: some View {
        let c = theme.colors
        let model = AppModel.shared
        VStack(spacing: 0) {
            SheetHeader(title: "Save to playlist")
            List {
                Section {
                    toggleRow("Watch Later on this phone", icon: "clock", on: model.library.isInWatchLater(video.id), busy: false) {
                        model.library.toggleWatchLater(video)
                    }
                } footer: {
                    Text("KTube's own Watch Later stays on this phone.")
                }
                if model.account.isSignedIn {
                    Section("Your YouTube playlists") {
                        if let choices {
                            ForEach(choices) { playlist in
                                toggleRow(playlist.title, icon: playlist.id == "WL" ? "clock.fill" : "list.bullet.rectangle", on: playlist.contains, busy: busy.contains(playlist.id), detail: privacyLabel(playlist.privacy)) {
                                    toggle(playlist)
                                }
                            }
                            if creating {
                                TextField("Playlist name", text: $newTitle)
                                    .submitLabel(.done)
                                    .onSubmit(create)
                                Picker("Who can see it", selection: $newPrivacy) {
                                    ForEach(PlaylistPrivacy.allCases, id: \.self) { Text($0.label).tag($0) }
                                }
                                Button("Create and save", action: create)
                                    .disabled(newTitle.trimmingCharacters(in: .whitespaces).isEmpty || busy.contains("new"))
                            } else {
                                Button {
                                    creating = true
                                } label: {
                                    Label("New playlist", systemImage: "plus")
                                }
                            }
                        } else if let error {
                            Text(error).font(KFont.labelMedium).foregroundStyle(c.ink3)
                            Button("Try Again") { Task { await load() } }
                        } else {
                            ProgressView().frame(maxWidth: .infinity)
                        }
                    }
                } else {
                    Section {
                        Text("Sign in to YouTube (Settings → Account) to save to your YouTube playlists.")
                            .font(KFont.labelMedium).foregroundStyle(c.ink3)
                    }
                }
            }
            .tint(c.accent)
            .scrollContentBackground(.hidden)
        }
        .background(c.background)
        .task { await load() }
    }

    private func privacyLabel(_ raw: String?) -> String? {
        switch raw {
        case "PRIVATE": return "Private"
        case "UNLISTED": return "Unlisted"
        case "PUBLIC": return "Public"
        default: return nil
        }
    }

    private func load() async {
        guard AppModel.shared.account.isSignedIn else { return }
        error = nil
        do {
            choices = try await AppModel.shared.api.playlistChoices(for: video.id)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func toggle(_ playlist: PlaylistChoice) {
        guard !busy.contains(playlist.id) else { return }
        busy.insert(playlist.id)
        let adding = !playlist.contains
        Task {
            do {
                if adding {
                    try await AppModel.shared.api.addToPlaylist(playlist.id, videoId: video.id)
                } else {
                    try await AppModel.shared.api.removeFromPlaylist(playlist.id, videoId: video.id)
                }
                if let index = choices?.firstIndex(where: { $0.id == playlist.id }) { choices?[index].contains = adding }
                AppModel.shared.messages.show(adding ? "Saved to \(playlist.title)." : "Removed from \(playlist.title).")
            } catch {
                AppModel.shared.messages.error(error.localizedDescription)
            }
            busy.remove(playlist.id)
        }
    }

    private func create() {
        let title = newTitle.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty, !busy.contains("new") else { return }
        busy.insert("new")
        Task {
            do {
                let id = try await AppModel.shared.api.createPlaylist(title: title, privacy: newPrivacy, videoId: video.id)
                choices = (choices ?? []) + [PlaylistChoice(id: id ?? UUID().uuidString, title: title, contains: true, privacy: newPrivacy.rawValue)]
                creating = false
                newTitle = ""
                AppModel.shared.messages.show("Saved to \(title).")
            } catch {
                AppModel.shared.messages.error(error.localizedDescription)
            }
            busy.remove("new")
        }
    }

    private func toggleRow(_ title: String, icon: String, on: Bool, busy: Bool, detail: String? = nil, action: @escaping () -> Void) -> some View {
        let c = theme.colors
        return Button {
            Haptics.select()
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
                if busy {
                    ProgressView()
                } else {
                    Image(systemName: on ? "checkmark.square.fill" : "square")
                        .font(.system(size: 20))
                        .foregroundStyle(on ? c.accent : c.ink3)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
