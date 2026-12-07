import Foundation
import Observation

enum ThemeMode: String, Codable, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var label: String {
        switch self {
        case .system: return "Automatic"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }
}

/** A height to play or download at; `auto` lets the stream pick. */
enum VideoQuality: Int, Codable, CaseIterable, Identifiable {
    case auto = 0, p2160 = 2160, p1440 = 1440, p1080 = 1080, p720 = 720, p480 = 480, p360 = 360, p240 = 240, p144 = 144
    var id: Int { rawValue }
    var label: String { self == .auto ? "Auto" : "\(rawValue)p" }
    static var fixed: [VideoQuality] { allCases.filter { $0 != .auto } }
}

/** Every setting, saved as one JSON object; keys added later fall back to their defaults. */
struct Settings: Codable, Equatable {
    // Appearance
    var theme: ThemeMode = .system
    var nightMode = false
    var reduceMotion = false
    // Content
    var region = "US"
    var hideShorts = false
    var hideWatched = false
    // Playback
    var autoplay = true
    var quality: VideoQuality = .auto
    var cellularQuality: VideoQuality = .p720
    var speed: Double = 1
    var backgroundPlay = true
    var autoPiP = true
    var rotateToFullscreen = true
    var resumePlayback = true
    var captionsOn = false
    var captionLanguage = "en"
    var doubleTapSeconds = 10
    var normalizeVolume = false
    // SponsorBlock
    var sponsorBlock = true
    var sponsorCategories: [String] = ["sponsor", "selfpromo", "interaction"]
    var sponsorNotify = true
    // Privacy
    var keepHistory = true
    var keepSearchHistory = true
    // Downloads and clips
    var downloadQuality: VideoQuality = .p720
    var clipQuality: VideoQuality = .p720
    var clipsToPhotos = true
    var downloadsToPhotos = false

    static func load(_ data: Data?) -> Settings {
        guard let data,
              let stored = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let defaultsData = try? JSONEncoder().encode(Settings()),
              var merged = try? JSONSerialization.jsonObject(with: defaultsData) as? [String: Any]
        else { return Settings() }
        for (key, value) in stored where merged[key] != nil { merged[key] = value }
        guard let mergedData = try? JSONSerialization.data(withJSONObject: merged),
              let settings = try? JSONDecoder().decode(Settings.self, from: mergedData)
        else { return Settings() }
        return settings
    }
}

@MainActor
@Observable
final class SettingsStore {
    private static let key = "ktube.settings"
    var settings: Settings {
        didSet {
            guard settings != oldValue else { return }
            UserDefaults.standard.set(try? JSONEncoder().encode(settings), forKey: Self.key)
        }
    }

    init() {
        settings = Settings.load(UserDefaults.standard.data(forKey: Self.key))
    }

    func update(_ change: (inout Settings) -> Void) {
        var copy = settings
        change(&copy)
        settings = copy
    }
}
