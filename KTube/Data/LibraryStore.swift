import Foundation
import Observation
import SwiftUI
import UIKit

struct HistoryEntry: Codable, Hashable, Identifiable {
    var video: VideoItem
    var watchedAt: Date
    /** Where you stopped, in seconds. */
    var position: Double
    var duration: Double

    var id: String { video.id }
    var progress: Double { duration > 0 ? min(1, position / duration) : 0 }
}

/**
 * What KTube keeps on the phone, and only there: your history, Watch Later,
 * the channels you follow without an account, your channel groups, saved
 * playlists and searches.
 * None of it is sent anywhere.
 */
@MainActor
@Observable
final class LibraryStore {
    private struct Snapshot: Codable {
        var history: [HistoryEntry] = []
        var watchLater: [VideoItem] = []
        var subscriptions: [ChannelItem] = []
        var playlists: [PlaylistItem] = []
        var searches: [String] = []
        /** Optional, so a library saved before there were groups still loads. */
        var groups: [ChannelGroup]?

        init(history: [HistoryEntry], watchLater: [VideoItem], subscriptions: [ChannelItem], playlists: [PlaylistItem], searches: [String], groups: [ChannelGroup]?) {
            self.history = history
            self.watchLater = watchLater
            self.subscriptions = subscriptions
            self.playlists = playlists
            self.searches = searches
            self.groups = groups
        }

        /** What a list can't be read from is left out, not the whole library with it. */
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            history = (try c.decodeIfPresent(Readable<HistoryEntry>.self, forKey: .history))?.items ?? []
            watchLater = (try c.decodeIfPresent(Readable<VideoItem>.self, forKey: .watchLater))?.items ?? []
            subscriptions = (try c.decodeIfPresent(Readable<ChannelItem>.self, forKey: .subscriptions))?.items ?? []
            playlists = (try c.decodeIfPresent(Readable<PlaylistItem>.self, forKey: .playlists))?.items ?? []
            searches = (try c.decodeIfPresent(Readable<String>.self, forKey: .searches))?.items ?? []
            groups = (try c.decodeIfPresent(Readable<ChannelGroup>.self, forKey: .groups))?.items
        }
    }

    /** The entries of a list that can be read. */
    private struct Readable<Item: Decodable>: Decodable {
        private struct Entry: Decodable {
            let item: Item?
            init(from decoder: Decoder) throws { item = try? Item(from: decoder) }
        }

        let items: [Item]
        init(from decoder: Decoder) throws {
            items = try decoder.singleValueContainer().decode([Entry].self).compactMap(\.item)
        }
    }

    private(set) var history: [HistoryEntry] = []
    private(set) var watchLater: [VideoItem] = []
    private(set) var subscriptions: [ChannelItem] = []
    private(set) var playlists: [PlaylistItem] = []
    private(set) var searches: [String] = []
    /** Subscriptions sorted into groups, in the order they're shown. */
    private(set) var groups: [ChannelGroup] = []

    @ObservationIgnored private var saveTask: Task<Void, Never>?
    /** The library is there but can't be opened yet: nothing is saved over it. */
    @ObservationIgnored private var locked = false
    private static let folder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }()
    private let file = LibraryStore.folder.appendingPathComponent("library.json")
    /** The library as it was when KTube last started, in case the file can't be read one day. */
    private let copy = LibraryStore.folder.appendingPathComponent("library-copy.json")
    /** One that couldn't be read, kept instead of written over. */
    private let damaged = LibraryStore.folder.appendingPathComponent("library-damaged.json")

    init() {
        load()
        guard locked else { return }
        // iOS started KTube before the phone was unlocked for the first time.
        NotificationCenter.default.addObserver(forName: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.locked else { return }
                self.load()
            }
        }
    }

    private func load() {
        locked = false
        let fm = FileManager.default
        let data = try? Data(contentsOf: file)
        if data == nil, fm.fileExists(atPath: file.path), !UIApplication.shared.isProtectedDataAvailable {
            locked = true
            return
        }
        var snapshot = data.flatMap { try? JSONDecoder().decode(Snapshot.self, from: $0) }
        if snapshot != nil {
            try? data?.write(to: copy, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } else {
            if fm.fileExists(atPath: file.path) {
                try? fm.removeItem(at: damaged)
                try? fm.moveItem(at: file, to: damaged)
            }
            snapshot = (try? Data(contentsOf: copy)).flatMap { try? JSONDecoder().decode(Snapshot.self, from: $0) }
        }
        guard let snapshot else { return }
        history = snapshot.history
        watchLater = snapshot.watchLater
        subscriptions = snapshot.subscriptions
        playlists = snapshot.playlists
        searches = snapshot.searches
        groups = snapshot.groups ?? []
    }

    private func save() {
        guard !locked else { return }
        saveTask?.cancel()
        let snapshot = Snapshot(history: history, watchLater: watchLater, subscriptions: subscriptions, playlists: playlists, searches: searches, groups: groups)
        let file = self.file
        saveTask = Task.detached(priority: .utility) {
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled, let data = try? JSONEncoder().encode(snapshot) else { return }
            try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    // ------------------------------------------------------------ history --

    func recordWatch(_ video: VideoItem, position: Double, duration: Double) {
        guard AppModel.shared.settings.settings.keepHistory else { return }
        var entry = HistoryEntry(video: video, watchedAt: Date(), position: position, duration: duration)
        if let index = history.firstIndex(where: { $0.video.id == video.id }) {
            if entry.video.channelAvatar == nil { entry.video.channelAvatar = history[index].video.channelAvatar }
            history.remove(at: index)
        }
        history.insert(entry, at: 0)
        if history.count > 1000 { history.removeLast(history.count - 1000) }
        save()
    }

    /** Where to start a video again, or nil to start from the beginning (also when it was nearly finished). */
    func resumePosition(_ id: String) -> Double? {
        guard let entry = history.first(where: { $0.video.id == id }) else { return nil }
        guard entry.position > 10, entry.duration <= 0 || entry.position < entry.duration - 15 else { return nil }
        return entry.position
    }

    func progress(_ id: String) -> Double? {
        history.first { $0.video.id == id }.map(\.progress)
    }

    func removeFromHistory(_ id: String) {
        history.removeAll { $0.video.id == id }
        save()
    }

    func clearHistory() {
        history = []
        save()
    }

    // --------------------------------------------------------- watch later --

    func isInWatchLater(_ id: String) -> Bool { watchLater.contains { $0.id == id } }

    func toggleWatchLater(_ video: VideoItem) {
        if let index = watchLater.firstIndex(where: { $0.id == video.id }) {
            watchLater.remove(at: index)
        } else {
            watchLater.insert(video, at: 0)
        }
        save()
    }

    func removeFromWatchLater(_ id: String) {
        watchLater.removeAll { $0.id == id }
        save()
    }

    // ------------------------------------------------------- subscriptions --

    func isSubscribed(_ channelId: String) -> Bool { subscriptions.contains { $0.id == channelId } }

    func toggleSubscription(_ channel: ChannelItem) {
        if let index = subscriptions.firstIndex(where: { $0.id == channel.id }) {
            subscriptions.remove(at: index)
        } else {
            subscriptions.append(channel)
            subscriptions.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        }
        save()
    }

    func importSubscriptions(_ channels: [ChannelItem]) -> Int {
        var added = 0
        for channel in channels where !isSubscribed(channel.id) {
            subscriptions.append(channel)
            added += 1
        }
        subscriptions.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        save()
        return added
    }

    func updateChannel(_ channel: ChannelItem) {
        guard let index = subscriptions.firstIndex(where: { $0.id == channel.id }) else { return }
        var updated = subscriptions[index]
        if channel.avatar != nil { updated.avatar = channel.avatar }
        if !channel.title.isEmpty { updated.title = channel.title }
        if updated != subscriptions[index] {
            subscriptions[index] = updated
            save()
        }
    }

    // ------------------------------------------------------------- groups --

    /** Saves a new group (at the end) or a changed one (in its place). */
    func saveGroup(_ group: ChannelGroup) {
        if let index = groups.firstIndex(where: { $0.id == group.id }) {
            groups[index] = group
        } else {
            groups.append(group)
        }
        save()
    }

    func deleteGroup(_ id: String) {
        groups.removeAll { $0.id == id }
        save()
    }

    func moveGroups(from: IndexSet, to: Int) {
        groups.move(fromOffsets: from, toOffset: to)
        save()
    }

    // ----------------------------------------------------------- playlists --

    func isSaved(_ playlistId: String) -> Bool { playlists.contains { $0.id == playlistId } }

    func toggleSaved(_ playlist: PlaylistItem) {
        if let index = playlists.firstIndex(where: { $0.id == playlist.id }) {
            playlists.remove(at: index)
        } else {
            playlists.insert(playlist, at: 0)
        }
        save()
    }

    // ------------------------------------------------------------ searches --

    func recordSearch(_ query: String) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, AppModel.shared.settings.settings.keepSearchHistory else { return }
        searches.removeAll { $0.caseInsensitiveCompare(q) == .orderedSame }
        searches.insert(q, at: 0)
        if searches.count > 50 { searches.removeLast(searches.count - 50) }
        save()
    }

    func removeSearch(_ query: String) {
        searches.removeAll { $0 == query }
        save()
    }

    func clearSearches() {
        searches = []
        save()
    }

    /** Everything, for Settings → Privacy → Erase. */
    func eraseAll() {
        history = []
        watchLater = []
        subscriptions = []
        playlists = []
        searches = []
        groups = []
        for url in [copy, damaged] { try? FileManager.default.removeItem(at: url) }
        save()
    }
}
