import Foundation

/**
 * Some of the channels subscribed to, under a name ("Music", "Tech"), with a
 * feed of their own. A group is KTube's: YouTube has none, so it's kept on the
 * phone. It remembers its channels' names and pictures, to show them before
 * the subscriptions have loaded.
 */
public struct ChannelGroup: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var channels: [ChannelItem]

    public init(id: String = UUID().uuidString, name: String, channels: [ChannelItem] = []) {
        self.id = id
        self.name = name
        self.channels = channels
    }

    public func contains(_ channelId: String) -> Bool {
        channels.contains { $0.id == channelId }
    }

    /** Puts a channel in, or takes it out. */
    public mutating func set(_ channel: ChannelItem, _ on: Bool) {
        channels.removeAll { $0.id == channel.id }
        if on { channels.append(channel) }
    }

    /**
     * The channels picked from a list. Members that weren't in the list (the
     * other account's, or unsubscribed from for now) stay in the group.
     */
    public mutating func pick(_ picked: Set<String>, from offered: [ChannelItem]) {
        let listed = Set(offered.map(\.id))
        channels = channels.filter { !listed.contains($0.id) } + offered.filter { picked.contains($0.id) }
    }

    /** A typed name as it's kept: one line, no spaces around it, not endless. */
    public static func cleanName(_ typed: String) -> String {
        let line = typed.components(separatedBy: .newlines).joined(separator: " ")
        return String(line.trimmingCharacters(in: .whitespaces).prefix(40))
    }

    /** Whether another of [groups] has that name already. */
    public static func isTaken(_ name: String, in groups: [ChannelGroup], except id: String? = nil) -> Bool {
        groups.contains { $0.id != id && $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }
}
