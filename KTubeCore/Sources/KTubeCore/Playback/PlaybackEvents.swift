import Foundation

/**
 * Notes from the core's playback code (FilesPlayback), for the app's
 * playback log. Nothing listens unless the app does.
 */
public final class PlaybackEvents: @unchecked Sendable {
    public static let shared = PlaybackEvents()
    private let lock = NSLock()
    private var listener: (@Sendable (String) -> Void)?

    public func listen(_ listener: @escaping @Sendable (String) -> Void) {
        lock.lock()
        self.listener = listener
        lock.unlock()
    }

    public func note(_ text: String) {
        lock.lock()
        let listener = self.listener
        lock.unlock()
        listener?(text)
    }
}
