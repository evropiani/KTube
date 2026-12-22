import Foundation

/**
 * With "Add what I watch to YouTube history" on and an account signed in,
 * what plays goes into the account's YouTube history too, so YouTube's
 * recommendations follow it. A video counts once it has played a few
 * seconds; how far it got is sent every minute or so and when it's left.
 * The streams themselves are still fetched without the account.
 */
@MainActor
final class YouTubeHistory {
    private unowned let model: AppModel
    private var report: WatchHistoryReport?
    /** The video whose start is on its way to YouTube. */
    private var starting: String?
    /** Videos YouTube wouldn't take this time, so they aren't asked again and again. */
    private var refused: Set<String> = []
    private var lastSent: Double = 0

    init(model: AppModel) {
        self.model = model
    }

    private var enabled: Bool {
        model.settings.settings.youtubeHistory && model.account.isSignedIn
    }

    /** The player's position in [videoId], as it plays; [leaving]: the video is left, paused in the background or done. */
    func update(videoId: String, position: Double, leaving: Bool) {
        guard enabled, !refused.contains(videoId) else { return }
        if let report, report.videoId == videoId {
            guard leaving || position - lastSent >= 60 else { return }
            lastSent = position
            let api = model.api
            Task { try? await api.reportWatchTime(report, position: position) }
            return
        }
        // Not counted yet: after a few seconds, as youtube.com does once a video really plays.
        guard position >= 5, starting != videoId else { return }
        starting = videoId
        report = nil
        let api = model.api
        Task { [weak self] in
            do {
                let result = try await api.startWatchHistory(videoId: videoId, position: position)
                guard let self, self.starting == videoId else { return }
                self.starting = nil
                self.report = result
                self.lastSent = position
            } catch {
                guard let self, self.starting == videoId else { return }
                self.starting = nil
                // No connection just now isn't a no: it's asked again with the next few seconds played.
                if !(error is URLError) { self.refused.insert(videoId) }
            }
        }
    }
}
