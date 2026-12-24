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
                    let model = AppModel.shared
                    // Noted at once: iOS can hand over the link before it says the app is back,
                    // and the page the link opened stays on top then (see openOnVideo).
                    if model.handle(link: Links.youtube(fromAppLink: url.absoluteString)) { model.linkOpened = Date() }
                }
        }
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

    /** iOS fetched the rest of a download while KTube was away. */
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void) {
        AppModel.shared.downloads.woken(completionHandler)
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
