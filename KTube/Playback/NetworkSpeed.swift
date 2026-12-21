import AVFoundation
import Foundation

/**
 * How fast the connection was lately, for Wi-Fi and for mobile data, from
 * what Apple's player measured while it loaded videos (its access log). A
 * video starts on the size this carries instead of always on the sharpest,
 * and on Auto steps up only when the speed plainly allows (see PlayerModel).
 * Kept across launches, for a few days.
 */
@MainActor
final class NetworkSpeed {
    static let shared = NetworkSpeed()
    private static let key = "ktube.network-speed"
    /** Older than this, a figure says little about the network now. */
    private static let keep: TimeInterval = 3 * 86400

    private struct Entry: Codable {
        var bitsPerSecond: Double
        var at: Date
    }

    private var entries: [String: Entry] = [:]

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let stored = try? JSONDecoder().decode([String: Entry].self, from: data) {
            entries = stored
        }
    }

    private static func network(_ metered: Bool) -> String { metered ? "mobile" : "wifi" }

    /** The speed lately (bits per second) on this kind of network; nil if not measured lately. */
    func estimate(metered: Bool) -> Double? {
        guard let entry = entries[Self.network(metered)], Date().timeIntervalSince(entry.at) < Self.keep else { return nil }
        return entry.bitsPerSecond
    }

    /**
     * One measurement. It moves the figure part of the way, so one slow
     * moment doesn't sink it: down by half, up by a quarter, so a slower
     * network shows quickly and a faster one has to prove itself.
     */
    func note(_ bitsPerSecond: Double, metered: Bool) {
        guard bitsPerSecond.isFinite, bitsPerSecond > 50_000 else { return }
        let value: Double
        if let previous = estimate(metered: metered) {
            value = previous + (bitsPerSecond - previous) * (bitsPerSecond < previous ? 0.5 : 0.25)
        } else {
            value = bitsPerSecond
        }
        entries[Self.network(metered)] = Entry(bitsPerSecond: value, at: Date())
        if let data = try? JSONEncoder().encode(entries) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }

    /**
     * The speed a player item measured on its latest stretch, when it moved
     * enough to count (half a megabyte): [after] is how many bytes of that
     * stretch were counted before, so the same bytes aren't counted twice.
     */
    nonisolated static func measured(_ item: AVPlayerItem, after: (events: Int, bytes: Int64)) -> (speed: Double, events: Int, bytes: Int64)? {
        guard let events = item.accessLog()?.events, let last = events.last else { return nil }
        let before = events.count == after.events ? after.bytes : 0
        guard last.observedBitrate > 0, last.numberOfBytesTransferred >= before + 512_000 else { return nil }
        return (last.observedBitrate, events.count, last.numberOfBytesTransferred)
    }

    nonisolated static func text(_ bitsPerSecond: Double?) -> String {
        guard let bitsPerSecond, bitsPerSecond > 0 else { return "speed not measured yet" }
        return String(format: "%.1f Mbit/s", bitsPerSecond / 1_000_000)
    }
}
