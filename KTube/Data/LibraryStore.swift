import Foundation
import Observation
import SwiftUI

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
    }

    private(set) var history: [HistoryEntry] = []
    private(set) var watchLater: [VideoItem] = []
    private(set) var subscriptions: [ChannelItem] = []
    private(set) var playlists: [PlaylistItem] = []
    private(set) var searches: [String] = []
    /** Subscriptions sorted into groups, in the order they're shown. */
    private(set) var groups: [ChannelGroup] = []

    @ObservationIgnored private var saveTask: Task<Void, Never>?
    private let file: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("library.json")
    }()

    init() {
        if let data = try? Data(contentsOf: file), let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data) {
            history = snapshot.history
            watchLater = snapshot.watchLater
            subscriptions = snapshot.subscriptions
            playlists = snapshot.playlists
            searches = snapshot.searches
            groups = snapshot.groups ?? []
        }
    }

    private func save() {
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
        searches = []
        save()
    }
}
