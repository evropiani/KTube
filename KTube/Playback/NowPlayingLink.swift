import Foundation

/**
 * Makes a tap on the video in iOS's own player (Lock Screen, Dynamic Island,
 * Control Center) open KTube.
 *
 * iOS opens the app named in the signature of what is playing. A store that
 * signs KTube with its own certificate can leave another id there than the
 * one KTube is installed under; iOS then looks for an app that doesn't exist,
 * and the tap does nothing. So KTube tells iOS's media service the id it is
 * really installed under. Apple has no public way to do that: the two
 * functions are looked up by name, and where they are missing nothing changes.
 */
@MainActor
enum NowPlayingLink {
    private typealias LocalOrigin = @convention(c) () -> UnsafeRawPointer?
    private typealias SetParentApplication = @convention(c) (UnsafeRawPointer, CFString) -> Void

    private static let functions: (origin: LocalOrigin, setParent: SetParentApplication)? = {
        guard let library = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY),
              let origin = dlsym(library, "MRMediaRemoteGetLocalOrigin"),
              let setParent = dlsym(library, "MRMediaRemoteSetParentApplication")
        else { return nil }
        return (unsafeBitCast(origin, to: LocalOrigin.self), unsafeBitCast(setParent, to: SetParentApplication.self))
    }()

    /**
     * The id KTube is installed under. None when iOS didn't install it itself
     * (inside an app like LiveContainer), because then there is no such app to open.
     */
    private static let installedId: String? =
        Bundle.main.bundlePath.localizedCaseInsensitiveContains("/containers/bundle/") ? Bundle.main.bundleIdentifier : nil

    private static var noted = false

    /** After a video was handed to iOS. */
    static func claim() {
        guard let installedId else { return }
        guard let functions, let origin = functions.origin() else {
            note("This iOS doesn't let KTube name itself to its player; a tap on the video there may not open KTube")
            return
        }
        functions.setParent(origin, installedId as CFString)
        note("Told iOS's player to open \(installedId)")
    }

    /** One line per start in the Playback log. */
    private static func note(_ text: String) {
        guard !noted else { return }
        noted = true
        PlaybackLog.shared.add(text)
    }
}
