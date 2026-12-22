import SwiftUI

/** The TVs linked with their codes, kept on the phone. */
@MainActor
@Observable
final class TVStore {
    static let shared = TVStore()
    private static let key = "linked-tvs"
    /** Where they were before 1.9.1. A TV's token lets anyone play on it, so it belongs in the Keychain. */
    private static let oldKey = "linkedScreens"

    private(set) var screens: [LinkedScreen] = []
    /** The TV the video was last sent to. */
    private(set) var current: LinkedScreen?
    let link = TVLink()

    private init() {
        let old = UserDefaults.standard.data(forKey: Self.oldKey)
        if let data = Keychain.get(Self.key).map({ Data($0.utf8) }) ?? old,
           let saved = try? JSONDecoder().decode([LinkedScreen].self, from: data) {
            screens = saved
        }
        if old != nil {
            save()
            UserDefaults.standard.removeObject(forKey: Self.oldKey)
        }
    }

    /** Unlinks them all, for Settings → Privacy → Erase. */
    func forgetAll() {
        screens = []
        current = nil
        save()
        UserDefaults.standard.removeObject(forKey: Self.oldKey)
    }

    private func save() {
        guard !screens.isEmpty else { return Keychain.delete(Self.key) }
        if let data = try? JSONEncoder().encode(screens) { Keychain.set(String(decoding: data, as: UTF8.self), for: Self.key) }
    }

    func pair(_ code: String) async throws -> LinkedScreen {
        let screen = try await link.pair(code: code)
        screens.removeAll { $0.id == screen.id }
        screens.insert(screen, at: 0)
        save()
        return screen
    }

    func forget(_ screen: LinkedScreen) {
        screens.removeAll { $0.id == screen.id }
        if current?.id == screen.id { current = nil }
        save()
    }

    /** Sends the video playing to [screen], from where it is, and pauses it on the phone. */
    func send(to screen: LinkedScreen) async throws {
        let player = AppModel.shared.player
        guard let video = player.video else { return }
        var target = screen
        if let renewed = try? await link.refresh(screen), renewed != screen {
            target = renewed
            if let index = screens.firstIndex(where: { $0.id == screen.id }) { screens[index] = renewed }
            save()
        }
        try await link.play(video.id, at: player.time, on: target)
        current = target
        player.pause()
    }

    func pause() async throws {
        guard let current else { return }
        try await link.pause(on: current)
    }

    func resume() async throws {
        guard let current else { return }
        try await link.resume(on: current)
    }
}

/**
 * "Watch on TV": YouTube on a TV, linked with the code it shows under
 * Settings → Link with TV code, plays the video from where it is.
 */
struct TVLinkSheet: View {
    @Environment(\.theme) private var theme
    @State private var code = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        let c = theme.colors
        let store = TVStore.shared
        let player = AppModel.shared.player
        VStack(spacing: 0) {
            SheetHeader(title: "Watch on TV")
            List {
                if !store.screens.isEmpty {
                    Section("Your TVs") {
                        ForEach(store.screens) { screen in
                            Button { send(screen) } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "tv").foregroundStyle(c.accent).frame(width: 26)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(screen.name).font(KFont.bodyMedium).foregroundStyle(c.ink)
                                        Text(store.current?.id == screen.id ? "Playing there" : "Play \(player.video?.title.isEmpty == false ? "this video" : "the video") there")
                                            .font(KFont.labelSmall).foregroundStyle(c.ink3)
                                    }
                                    Spacer()
                                    if busy { ProgressView() }
                                }
                            }
                            .buttonStyle(.plain)
                            .swipeActions {
                                Button("Forget", role: .destructive) { store.forget(screen) }
                            }
                        }
                    }
                    if store.current != nil {
                        Section("On the TV") {
                            HStack(spacing: 12) {
                                Button { remote { try await store.pause() } } label: { Label("Pause", systemImage: "pause.fill") }
                                    .buttonStyle(.bordered)
                                Button { remote { try await store.resume() } } label: { Label("Play", systemImage: "play.fill") }
                                    .buttonStyle(.bordered)
                            }
                        }
                    }
                }
                Section {
                    TextField("TV code", text: $code)
                        .keyboardType(.numberPad)
                        .font(.system(size: 22, weight: .semibold, design: .monospaced))
                    Button(store.screens.isEmpty ? "Link and play" : "Link another TV and play") { link() }
                        .disabled(code.filter(\.isNumber).count < 12 || busy)
                } header: {
                    Text("Link a TV")
                } footer: {
                    Text("On the TV, open YouTube, go to Settings → Link with TV code, and type the code it shows. The TV stays linked for next time; no account is needed.")
                }
                if let error {
                    Section {
                        Text(error).font(KFont.labelMedium).foregroundStyle(.red)
                    }
                }
            }
            .tint(c.accent)
            .scrollContentBackground(.hidden)
        }
        .background(c.background)
    }

    private func link() {
        busy = true
        error = nil
        Task {
            do {
                let screen = try await TVStore.shared.pair(code)
                code = ""
                try await TVStore.shared.send(to: screen)
                AppModel.shared.messages.show("Playing on \(screen.name).")
            } catch {
                self.error = error.localizedDescription
            }
            busy = false
        }
    }

    private func send(_ screen: LinkedScreen) {
        busy = true
        error = nil
        Task {
            do {
                try await TVStore.shared.send(to: screen)
                AppModel.shared.messages.show("Playing on \(screen.name).")
            } catch {
                self.error = error.localizedDescription
            }
            busy = false
        }
    }

    private func remote(_ action: @escaping () async throws -> Void) {
        Task {
            do { try await action() } catch { self.error = error.localizedDescription }
        }
    }
}
