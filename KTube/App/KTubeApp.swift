import AVFoundation
import SwiftUI
import UIKit

@main
struct KTubeApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup {
            RootView()
                .onOpenURL { url in
                    _ = AppModel.shared.handle(link: Self.link(from: url))
                }
        }
    }

    /** ktube://watch?v=… and ktube://open?url=… become the YouTube link they stand for. */
    static func link(from url: URL) -> String {
        guard url.scheme == "ktube" else { return url.absoluteString }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        if let inner = items.first(where: { $0.name == "url" })?.value { return inner }
        var rest = url.absoluteString
        rest.removeFirst("ktube://".count)
        return "https://www.youtube.com/" + rest
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    /** The orientations allowed right now: portrait for browsing on iPhone, landscape in full screen. */
    static var orientations: UIInterfaceOrientationMask = UIDevice.current.userInterfaceIdiom == .pad ? .all : .portrait

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, policy: .longFormVideo)
        // Before anything this launch writes, so a first start can be told from an update.
        WhatsNew.noteLaunch()
        _ = AppModel.shared
        // Listens for the core's playback notes from the start.
        _ = PlaybackLog.shared
        // KTube's loader for the video pieces, ready before the first video.
        FilesPlayback.shared.startServer()
        #if DEBUG
        ScreenshotDriver.start()
        #endif
        return true
    }

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Self.orientations
    }

    /** Turn the screen to [mask] and allow only that until changed again. */
    @MainActor
    static func lock(_ mask: UIInterfaceOrientationMask) {
        allow(mask)
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
    }

    /** Allow [mask] without turning the screen now. */
    @MainActor
    static func allow(_ mask: UIInterfaceOrientationMask) {
        orientations = UIDevice.current.userInterfaceIdiom == .pad ? .all : mask
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        var controller = scene.windows.first { $0.isKeyWindow }?.rootViewController ?? scene.windows.first?.rootViewController
        while let current = controller {
            current.setNeedsUpdateOfSupportedInterfaceOrientations()
            controller = current.presentedViewController
        }
    }
}
