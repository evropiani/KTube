import AVFoundation
import Observation
import SwiftUI
import UIKit

/** What the Shorts viewer opens with: the Short tapped and the ones listed with it. */
struct ShortsLaunch: Identifiable, Equatable {
    let id = UUID()
    let videos: [VideoItem]
    let start: Int
}

/**
 * One Shorts feed and its player: the Shorts in order, the one on screen
 * playing on a loop, the next ones' streams and details fetched ahead.
 * The Shorts tab has one; the viewer opened from a feed has its own.
 */
@MainActor
@Observable
final class ShortsModel {
    private(set) var videos: [VideoItem] = []
    private(set) var continuation: String?
    private(set) var loadingFeed = false
    private(set) var feedError: String?
    /** The Short on screen. */
    private(set) var currentId: String?
    /** Its picture has started, so the thumbnail can go. */
    private(set) var ready = false
    private(set) var paused = false
    private(set) var boosted = false
    private(set) var time: Double = 0
    private(set) var duration: Double = 0
    /** Upright videos fill the screen; wide ones are shown whole. */
    private(set) var upright = true
    private(set) var errors: [String: String] = [:]
    private(set) var details: [String: VideoDetails] = [:]

    let player = AVQueuePlayer()
    @ObservationIgnored private var looper: AVPlayerLooper?
    @ObservationIgnored private var streams: [String: StreamInfo] = [:]
    @ObservationIgnored private var fetching: Set<String> = []
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var statusObservation: NSKeyValueObservation?
    @ObservationIgnored private var sizeObservation: NSKeyValueObservation?
    @ObservationIgnored private var active = false
    @ObservationIgnored private var startedFeed = false
    @ObservationIgnored private var recorded: Set<String> = []
    @ObservationIgnored private let launch: ShortsLaunch?

    /** [launch] nil: the Shorts tab's own feed. */
    init(launch: ShortsLaunch? = nil) {
        self.launch = launch
        player.isMuted = false
        player.actionAtItemEnd = .advance
        player.automaticallyWaitsToMinimizeStalling = true
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 10), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time) }
        }
        statusObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            let playing = player.timeControlStatus == .playing
            Task { @MainActor in
                if playing { self?.ready = true }
            }
        }
        if let launch {
            videos = unique(launch.videos)
            currentId = videos[safe: launch.start]?.id ?? videos.first?.id
        }
    }

    // ------------------------------------------------------------- the feed --

    /** Loads the first Shorts, once. The viewer starts from its launch and goes on with YouTube's sequence. */
    func start() async {
        guard !startedFeed else { return }
        startedFeed = true
        if let launch {
            // Go on from the Short tapped with what YouTube would show after it.
            let seed = launch.videos[safe: launch.start]?.id ?? launch.videos.first?.id
            if let page = try? await AppModel.shared.api.shorts(seed: seed) {
                append(page.videos)
                continuation = page.continuation
            }
            return
        }
        await loadFeed()
    }

    func loadFeed() async {
        loadingFeed = true
        feedError = nil
        do {
            let page = try await AppModel.shared.api.shorts()
            videos = unique(page.videos)
            continuation = page.continuation
            if currentId == nil || !videos.contains(where: { $0.id == currentId }) {
                currentId = videos.first?.id
            }
            if active, let currentId { show(currentId) }
        } catch {
            feedError = error.localizedDescription
        }
        loadingFeed = false
    }

    func loadMore() async {
        guard let token = continuation, !loadingFeed else { return }
        loadingFeed = true
        defer { loadingFeed = false }
        guard let page = try? await AppModel.shared.api.shortsContinuation(token) else { return }
        append(page.videos)
        continuation = page.continuation == token ? nil : page.continuation
    }

    /** Starts over with fresh Shorts (pull to refresh on the tab). */
    func refresh() async {
        stopPlayback()
        streams.removeAll()
        details.removeAll()
        errors.removeAll()
        currentId = nil
        await loadFeed()
    }

    private func append(_ more: [VideoItem]) {
        var seen = Set(videos.map(\.id))
        videos += more.filter { seen.insert($0.id).inserted }
    }

    private func unique(_ list: [VideoItem]) -> [VideoItem] {
        var seen = Set<String>()
        return list.filter { seen.insert($0.id).inserted }
    }

    // ------------------------------------------------------------- playback --

    /** On screen or not: only a Short that's seen plays. */
    func setActive(_ on: Bool) {
        guard on != active else { return }
        active = on
        if on {
            AppModel.shared.player.pause()
            if let currentId {
                if looper == nil || playingId != currentId { show(currentId) } else if !paused { player.play() }
            }
        } else {
            player.pause()
        }
    }

    @ObservationIgnored private var playingId: String?

    /** The pager settled on [id]: play it from the start. */
    func show(_ id: String?) {
        guard let id else { return }
        if currentId != id { currentId = id }
        guard active else { return }
        if playingId == id, looper != nil { return }
        stopPlayback()
        playingId = id
        paused = false
        boosted = false
        loadTask = Task { [weak self] in await self?.load(id) }
        prefetch(after: id)
        if let index = videos.firstIndex(where: { $0.id == id }), index >= videos.count - 4 {
            Task { await loadMore() }
        }
    }

    func retry(_ id: String) {
        errors[id] = nil
        streams[id] = nil
        playingId = nil
        show(id)
    }

    private func load(_ id: String) async {
        do {
            let info = try await stream(id)
            guard !Task.isCancelled, playingId == id else { return }
            let options: [String: Any] = [AVURLAssetHTTPUserAgentKey: info.client.streamUserAgent]
            let item: AVPlayerItem
            if let hls = info.hlsURL {
                item = AVPlayerItem(asset: AVURLAsset(url: hls, options: options))
            } else if let muxed = info.bestMuxed {
                item = AVPlayerItem(asset: AVURLAsset(url: muxed.url, options: options))
            } else {
                throw PlayerError.unplayable(InnerTubeError.withheld)
            }
            item.preferredForwardBufferDuration = 4
            if info.duration > 0 { duration = info.duration }
            looper = AVPlayerLooper(player: player, templateItem: item)
            sizeObservation = item.observe(\.presentationSize, options: [.new]) { [weak self] item, _ in
                let size = item.presentationSize
                Task { @MainActor in
                    guard size.width > 0, size.height > 0 else { return }
                    self?.upright = size.height >= size.width * 1.2
                }
            }
            try? AVAudioSession.sharedInstance().setActive(true)
            player.rate = 1
            player.play()
            record(id)
        } catch {
            guard !Task.isCancelled, playingId == id else { return }
            errors[id] = error.localizedDescription
        }
    }

    private func stream(_ id: String) async throws -> StreamInfo {
        if let cached = streams[id], (cached.expiresAt ?? .distantFuture) > Date().addingTimeInterval(60) { return cached }
        let info = try await AppModel.shared.api.player(id)
        streams[id] = info
        return info
    }

    /** The next two Shorts' streams and details, so swiping on starts at once. */
    private func prefetch(after id: String) {
        guard let index = videos.firstIndex(where: { $0.id == id }) else { return }
        let ids = videos[index...].prefix(3).map(\.id)
        for (offset, next) in ids.enumerated() {
            if details[next] == nil, !fetching.contains("d" + next) {
                fetching.insert("d" + next)
                Task { [weak self] in
                    let result = try? await AppModel.shared.api.next(videoId: next)
                    guard let self else { return }
                    details[next] = result
                    fetching.remove("d" + next)
                    // Its title is known now: it can go into the history.
                    if playingId == next, looper != nil { record(next) }
                }
            }
            if offset > 0, streams[next] == nil, !fetching.contains(next) {
                fetching.insert(next)
                Task { [weak self] in
                    _ = try? await self?.stream(next)
                    self?.fetching.remove(next)
                }
            }
        }
    }

    private func stopPlayback() {
        loadTask?.cancel()
        looper?.disableLooping()
        looper = nil
        sizeObservation = nil
        player.removeAllItems()
        playingId = nil
        ready = false
        time = 0
        duration = 0
        upright = true
    }

    private func tick(_ time: CMTime) {
        let seconds = time.seconds
        guard seconds.isFinite else { return }
        self.time = seconds
        if let item = player.currentItem, item.duration.isNumeric {
            let total = item.duration.seconds
            if total.isFinite, total > 0 { duration = total }
        }
        if seconds > 0.05, player.timeControlStatus == .playing { ready = true }
    }

    func togglePause() {
        guard looper != nil else { return }
        paused.toggle()
        if paused { player.pause() } else { player.play() }
        Haptics.tap()
    }

    func boost(_ on: Bool) {
        guard looper != nil, on != boosted else { return }
        boosted = on
        if on {
            paused = false
            player.rate = 2
            Haptics.tap()
        } else {
            player.rate = 1
        }
    }

    func seek(to fraction: Double) {
        guard duration > 0 else { return }
        let target = CMTime(seconds: max(0, min(duration - 0.1, fraction * duration)), preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        time = target.seconds
    }

    /** Shorts watched go into the history on the phone, like other videos. */
    private func record(_ id: String) {
        guard !recorded.contains(id), let item = self.video(id), !item.title.isEmpty else { return }
        recorded.insert(id)
        AppModel.shared.library.recordWatch(item, position: 0, duration: duration)
    }

    /** The video as known so far, with what the details added. */
    func video(_ id: String) -> VideoItem? {
        guard var video = videos.first(where: { $0.id == id }) else { return nil }
        if let d = details[id] {
            if video.title.isEmpty { video.title = d.title }
            if video.channelName == nil { video.channelName = d.channel?.title }
            if video.channelId == nil { video.channelId = d.channel?.id }
            if video.channelAvatar == nil { video.channelAvatar = d.channel?.avatar }
            if video.viewsText == nil { video.viewsText = d.shortViewsText }
        }
        return video
    }

    func shutdown() {
        setActive(false)
        stopPlayback()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        statusObservation = nil
    }
}

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
