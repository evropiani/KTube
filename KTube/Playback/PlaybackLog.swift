import Foundation
import Observation
import UIKit

/**
 * What playback did lately, for Settings → About KTube → Playback log: the
 * client and source each video played from, how long starts and jumps took,
 * and what failed. Kept on the phone (the last 500 lines) until it's copied;
 * stream links are shortened to their format and byte range, so no address
 * (they carry the network's IP) ends up in it.
 */
@MainActor
@Observable
final class PlaybackLog {
    static let shared = PlaybackLog()

    private(set) var lines: [String] = []
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private let file: URL? = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?.appendingPathComponent("playback-log.txt")
    @ObservationIgnored private let clock: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.S"
        return f
    }()

    private init() {
        if let file, let text = try? String(contentsOf: file, encoding: .utf8) {
            lines = text.split(separator: "\n").map(String.init).suffix(500)
        }
        // What the core (FilesPlayback) notes comes here too.
        PlaybackEvents.shared.listen { text in
            Task { @MainActor in PlaybackLog.shared.add(text) }
        }
    }

    func add(_ text: String) {
        lines.append("\(clock.string(from: Date())) \(Self.scrub(text))")
        if lines.count > 600 { lines.removeFirst(lines.count - 500) }
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard let self, !Task.isCancelled, let file = self.file else { return }
            try? self.lines.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
        }
    }

    func clear() {
        lines = []
        if let file { try? FileManager.default.removeItem(at: file) }
    }

    /** The log with what it was written on, to paste into a message. */
    var report: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        let device = UIDevice.current
        let network = AppModel.shared.metered ? "mobile data" : "Wi-Fi"
        let settings = AppModel.shared.settings.settings
        let quality = "quality \(settings.quality.label), on mobile data \(settings.cellularQuality.label)"
        let speeds = "speed lately: Wi-Fi \(NetworkSpeed.text(NetworkSpeed.shared.estimate(metered: false))), mobile data \(NetworkSpeed.text(NetworkSpeed.shared.estimate(metered: true)))"
        return (["KTube \(version) (\(build)), \(Self.model), iOS \(device.systemVersion), \(network), \(quality)", speeds] + lines).joined(separator: "\n")
    }

    /** The phone's model name, such as iPhone16,1. */
    private static var model: String {
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
    }

    /** A stream link, shortened: its format, byte range or piece, never its address. */
    nonisolated static func describe(_ uri: String?) -> String {
        guard let uri, let url = URL(string: uri) else { return "-" }
        if url.scheme == FilesPlayback.scheme || url.scheme == HLSRewriter.scheme { return "playlist " + url.lastPathComponent }
        if FilesPlayback.isLocal(url) {
            // KTube's loader: "137/14.mp4" is piece 14 of itag 137.
            let parts = url.path.split(separator: "/").dropFirst()
            return "KTube's loader " + parts.joined(separator: "/")
        }
        var parts: [String] = []
        let host = url.host ?? ""
        parts.append(host.contains("manifest") ? "manifest" : host.contains("googlevideo") ? "video server" : host.hasSuffix("youtube.com") ? "youtube.com" : "other server")
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let path = url.path.split(separator: "/").map(String.init)
        func field(_ name: String) -> String? {
            items.first { $0.name == name }?.value ?? path.firstIndex(of: name).flatMap { path.indices.contains($0 + 1) ? path[$0 + 1] : nil }
        }
        if let itag = field("itag") { parts.append("itag \(itag)") }
        if let range = field("range") { parts.append("range \(range)") }
        if let sq = field("sq") { parts.append("piece \(sq)") }
        return parts.joined(separator: " ")
    }

    /** [text] with any link in it shortened (see describe), in case an error message quotes one. */
    nonisolated static func scrub(_ text: String) -> String {
        guard text.contains("://") else { return text }
        var out = ""
        for word in text.split(separator: " ", omittingEmptySubsequences: false) {
            if !out.isEmpty { out += " " }
            out += word.contains("://") ? "[\(describe(String(word)))]" : String(word)
        }
        return out
    }

    nonisolated static func ms(since start: Date) -> String {
        "\(Int(Date().timeIntervalSince(start) * 1000)) ms"
    }
}
