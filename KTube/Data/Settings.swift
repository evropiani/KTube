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

enum CaptionSize: String, Codable, CaseIterable, Identifiable {
    case small, medium, large, huge
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
    var points: CGFloat {
        switch self {
        case .small: return 13
        case .medium: return 16
        case .large: return 20
        case .huge: return 26
        }
    }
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
    /** Restricted Mode: YouTube leaves out what may be mature. */
    var restrictedMode = false
    // Playback
    var autoplay = true
    var quality: VideoQuality = .auto
    var cellularQuality: VideoQuality = .p720
    var speed: Double = 1
    var backgroundPlay = true
    var autoPiP = true
    var rotateToFullscreen = true
    /** Coming back to KTube while a video plays shows its page, as a tap on the video in iOS's own player should. */
    var playerOnReturn = true
    var resumePlayback = true
    var captionsOn = false
    var captionLanguage = "en"
    var doubleTapSeconds = 10
    var normalizeVolume = false
    /** The picture's colours glow around it, in the dark theme. */
    var ambientMode = true
    var captionSize: CaptionSize = .medium
    var captionBackground = true
    /** Dubbed videos: "original", or a language code whose dub plays instead. */
    var audioLanguage = "original"
    // Shorts
    /** At the end of a Short, go on to the next one instead of playing it again. */
    var shortsAutoScroll = false
    // SponsorBlock
    var sponsorBlock = true
    var sponsorCategories: [String] = ["sponsor", "selfpromo", "interaction"]
    var sponsorNotify = true
    // Privacy
    var keepHistory = true
    var keepSearchHistory = true
    /** Signed in: what's watched goes into the account's YouTube history too, so its recommendations follow it. */
    var youtubeHistory = false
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

extension Settings {
    /** The audio a dubbed video starts with. */
    var audioPreference: HLSMaster.AudioPreference {
        audioLanguage == "original" ? .original : .language(audioLanguage)
    }
}

/** The languages offered for captions, translations and dubs. */
enum Languages {
    static let common: [(code: String, name: String)] = [
        ("en", "English"), ("de", "German"), ("fr", "French"), ("es", "Spanish"), ("it", "Italian"),
        ("pt", "Portuguese"), ("nl", "Dutch"), ("tr", "Turkish"), ("bs", "Bosnian"), ("hr", "Croatian"),
        ("sr", "Serbian"), ("pl", "Polish"), ("ru", "Russian"), ("uk", "Ukrainian"), ("ar", "Arabic"),
        ("hi", "Hindi"), ("ja", "Japanese"), ("ko", "Korean"), ("zh-Hans", "Chinese"),
    ]

    static func name(_ code: String) -> String {
        common.first { $0.code == code }?.name ?? Locale.current.localizedString(forLanguageCode: code) ?? code
    }
}
