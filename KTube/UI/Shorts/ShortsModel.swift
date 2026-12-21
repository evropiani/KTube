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
 * One Shorts feed and its players: the Shorts in order, the one on screen
 * playing on a loop, the ones either side of it loaded in players of their
 * own, so a swipe only has to press play, as in YouTube's app. The Shorts
 * tab has one; the viewer opened from a feed has its own.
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
    /** The Short on screen has started playing. */
    private(set) var ready = false
    private(set) var paused = false
    private(set) var boosted = false
    private(set) var time: Double = 0
    private(set) var duration: Double = 0
    private(set) var errors: [String: String] = [:]
    private(set) var details: [String: VideoDetails] = [:]
    /** The Shorts that have a player, so their page can show its picture. */
    private(set) var prepared: Set<String> = []
    /** The Shorts whose first frame is on show, so their thumbnail can go. */
    private(set) var frames: Set<String> = []
    /** Upright videos fill the screen; wide ones are shown whole. */
    private(set) var orientation: [String: Bool] = [:]
    /** The sound and menu of each Short, from YouTube's Shorts player. */
    private(set) var reels: [String: ReelInfo] = [:]
    /** The audio languages of the Short on screen, when it's dubbed, and the one playing. */
    private(set) var audioChoices: [AudioChoice] = []
    private(set) var audioChoice: String?
    /** The caption tracks of the Short on screen, and the one shown (captions off: nil). */
    private(set) var captionTracks: [CaptionTrack] = []
    private(set) var captionTrack: CaptionTrack?
    private(set) var cue: CaptionCue?
    /** The speed Shorts play at (a press and hold still plays at 2×). */
    private(set) var speed: Double = 1
    /** A quality picked in the menu for these Shorts; nil: the setting. */
    private(set) var qualityOverride: VideoQuality?
    /** Asks the pager to scroll to a Short (auto-scroll, not interested). */
    private(set) var scrollRequest: ScrollRequest?
    /** Shorts taken out with "Not interested". */
    private(set) var hidden: Set<String> = []
    /** Likes and dislikes given here, ahead of what YouTube's details last said. */
    private(set) var ratings: [String: LikeStatus] = [:]
    /**
     * Clear screen, from the menu: only the video while it plays, for every
     * Short that follows, until it's turned off. A pause brings everything back.
     */
    private(set) var clearScreen = false
    /** What clear screen takes away is away now: it's on and the Short plays. */
    var chromeHidden: Bool { clearScreen && !paused }

    struct ScrollRequest: Equatable {
        let id: String
        let serial: Int
    }

    @ObservationIgnored private var slots: [String: ShortSlot] = [:]
    @ObservationIgnored private var streams: [String: StreamInfo] = [:]
    @ObservationIgnored private var inflight: [String: Task<StreamInfo, Error>] = [:]
    @ObservationIgnored private var fetching: Set<String> = []
    @ObservationIgnored private var active = false
    @ObservationIgnored private var startedFeed = false
    @ObservationIgnored private var recorded: Set<String> = []
    /** Shorts the feed listed before a refresh: the next load leaves them out. */
    @ObservationIgnored private var listed: Set<String> = []
    @ObservationIgnored private var cues: [CaptionCue] = []
    @ObservationIgnored private var captionsFor: String?
    @ObservationIgnored private var scrollSerial = 0
    @ObservationIgnored private let launch: ShortsLaunch?
    /** Watches the Short on screen: when it waits and nothing arrives, it's opened another way. */
    @ObservationIgnored private var watchdog: Task<Void, Never>?
    /** Loads the Shorts either side once the one on screen has started. */
    @ObservationIgnored private var neighbourTask: Task<Void, Never>?
    /** When the Short on screen came on screen (for the playback log). */
    @ObservationIgnored private var shownAt = Date()

    /** [launch] nil: the Shorts tab's own feed. */
    init(launch: ShortsLaunch? = nil) {
        self.launch = launch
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
            let api = AppModel.shared.api
            var page = try await api.shorts()
            // Shorts shown before or watched are left out, so a refresh brings new ones;
            // YouTube's sequence is followed a little further if that leaves too few.
            let skip = listed.union(AppModel.shared.library.history.prefix(400).map(\.video.id))
            var fresh = page.videos.filter { !skip.contains($0.id) }
            var tries = 0
            while fresh.count < 6, let token = page.continuation, tries < 3 {
                tries += 1
                let next = try await api.shortsContinuation(token)
                fresh += next.videos.filter { !skip.contains($0.id) }
                page.continuation = next.continuation == token ? nil : next.continuation
            }
            videos = unique(fresh.isEmpty ? page.videos : fresh)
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
        listed.formUnion(videos.map(\.id))
        stopPlayback()
        streams.removeAll()
        details.removeAll()
        errors.removeAll()
        hidden.removeAll()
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

    /** The player of a Short loaded ahead or on screen, for its page's picture. */
    func player(for id: String) -> AVPlayer? {
        prepared.contains(id) ? slots[id]?.player : nil
    }

    func isUpright(_ id: String) -> Bool { orientation[id] ?? true }

    /** A page's picture layer has (or no longer has) a frame to show. */
    func setFrame(_ id: String, _ on: Bool) {
        if on { frames.insert(id) } else { frames.remove(id) }
    }

    private var currentPlayer: AVPlayer? {
        guard let currentId, let slot = slots[currentId], slot.player.currentItem != nil else { return nil }
        return slot.player
    }

    /** On screen or not: only a Short that's seen plays. */
    func setActive(_ on: Bool) {
        guard on != active else { return }
        active = on
        if on {
            AppModel.shared.player.pause()
            show(currentId)
        } else {
            for slot in slots.values { slot.player.pause() }
        }
    }

    /**
     * The pager is settling on [id] (called as the finger lifts, and again
     * when the page comes to rest): play it from the start, and load the
     * ones either side of it.
     */
    func show(_ id: String?) {
        guard let id else { return }
        if currentId != id {
            currentId = id
            shownAt = Date()
            ready = false
            paused = false
            boosted = false
            time = 0
            duration = durationOf(id)
            audioChoices = []
            audioChoice = nil
            cue = nil
            cues = []
            captionsFor = nil
            captionTracks = streams[id]?.captions ?? []
            captionTrack = nil
        }
        guard active else { return }
        setUpCaptions(id)
        // Everything else stops, and starts over when it's back on screen.
        for (key, slot) in slots where key != id {
            slot.player.pause()
            slot.player.rate = 0
            if slot.player.currentTime().seconds > 0.05 { slot.player.seek(to: .zero) }
            slot.player.currentItem?.preferredForwardBufferDuration = Self.preloadBuffer
        }
        // The Short on screen loads first, with the network to itself; the
        // ones either side once it plays (or after a moment, if it's slow).
        arrange(around: id, neighbours: false)
        if let slot = slots[id] { play(slot) }
        watch(id)
        neighbourTask?.cancel()
        neighbourTask = Task { [weak self] in
            for _ in 0..<25 {
                guard let self, !Task.isCancelled, self.currentId == id else { return }
                if self.ready { break }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            guard let self, !Task.isCancelled, self.currentId == id, self.active else { return }
            self.arrange(around: id, neighbours: true)
        }
        prefetchDetails(around: id)
        if let index = videos.firstIndex(where: { $0.id == id }), index >= videos.count - 4 {
            Task { await loadMore() }
        }
    }

    func retry(_ id: String) {
        errors[id] = nil
        streams[id] = nil
        drop(id)
        show(id)
        if slots[id] == nil { prepare(id) }
    }

    /** How much of a Short loaded ahead is fetched before it's on screen. */
    private static let preloadBuffer: TimeInterval = 3

    /**
     * Keeps players for the Short on screen, the one before and the next one
     * or two; frees the rest. Without [neighbours], only the one on screen
     * gets a player now; the others get their stream links.
     */
    private func arrange(around id: String, neighbours: Bool) {
        guard let index = videos.firstIndex(where: { $0.id == id }) else {
            if slots[id] == nil, errors[id] == nil { prepare(id) }
            return
        }
        let ahead = AppModel.shared.metered ? 1 : 2
        var wanted = [id]
        for step in 1...ahead { if let next = videos[safe: index + step]?.id { wanted.append(next) } }
        if let previous = videos[safe: index - 1]?.id { wanted.append(previous) }
        for key in Array(slots.keys) where !wanted.contains(key) { drop(key) }
        if slots[id] == nil, errors[id] == nil { prepare(id) }
        // One more ahead: only its stream links, so its player starts quickly too.
        var linksOnly: [String] = neighbours ? [] : Array(wanted.dropFirst())
        if let further = videos[safe: index + ahead + 1]?.id { linksOnly.append(further) }
        for key in linksOnly where streams[key] == nil && errors[key] == nil {
            Task { _ = try? await stream(key) }
        }
        guard neighbours else { return }
        for key in wanted where slots[key] == nil && errors[key] == nil { prepare(key) }
    }

    private func prepare(_ id: String, source: StreamSource = .files, direct: Bool = false, retried: Bool = false, resumeAt: Double? = nil) {
        let slot = ShortSlot(id: id)
        slot.source = source
        slot.direct = direct
        slot.retried = retried
        slot.resumeAt = resumeAt
        slots[id] = slot
        slot.task = Task { [weak self] in await self?.load(slot) }
    }

    private func drop(_ id: String) {
        slots.removeValue(forKey: id)?.tearDown()
        prepared.remove(id)
        frames.remove(id)
    }

    private func load(_ slot: ShortSlot) async {
        let id = slot.id
        do {
            let cached = streams[id] != nil
            let info = try await stream(id)
            guard !Task.isCancelled, slots[id] === slot else { return }
            let (item, used) = try makeItem(info, source: slot.source, direct: slot.direct, from: slot.resumeAt ?? 0)
            slot.source = used
            let links = cached ? "links kept" : "YouTube answered as \(info.client.name) in \(PlaybackLog.ms(since: slot.opened))"
            let why = used == .files ? "" : DashHLS.whyNot(info).map { " (files: \($0))" } ?? ""
            let files = FilesPlayback.isServed(item) ? "the files through KTube's loader" : "the files straight from YouTube"
            let from = (used == .files ? files : used == .hls ? "YouTube's HLS" : "YouTube's HLS as it is") + why
            log("Short \(id)\(id == currentId ? "" : " (next)"): \(links), plays from \(from)\(slot.retried ? ", fresh links" : "")")
            item.preferredForwardBufferDuration = id == currentId ? 0 : Self.preloadBuffer
            item.startsOnFirstEligibleVariant = true
            if info.duration > 0 { slot.duration = info.duration }
            observe(item, in: slot)
            slot.player.replaceCurrentItem(with: item)
            if let resume = slot.resumeAt {
                // Opened again after it stopped loading: from where it was.
                slot.player.seek(to: CMTime(seconds: resume, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: CMTime(seconds: 0.5, preferredTimescale: 600)) { _ in }
            }
            prepared.insert(id)
            if id == currentId {
                if duration == 0 { duration = slot.duration }
                captionTracks = info.captions
                setUpCaptions(id)
                play(slot)
            }
        } catch {
            guard !Task.isCancelled, slots[id] === slot else { return }
            log("Short \(id): can't play: \(error.localizedDescription)")
            errors[id] = error.localizedDescription
        }
    }

    /** What the menu or the setting asks for on this network. */
    var quality: VideoQuality {
        if let qualityOverride { return qualityOverride }
        let settings = AppModel.shared.settings.settings
        return AppModel.shared.metered ? settings.cellularQuality : settings.quality
    }

    /** The item for [source] (or the next one, when the video can't be played from it), and the source used. */
    private func makeItem(_ info: StreamInfo, source: StreamSource, direct: Bool, from: Double) throws -> (AVPlayerItem, StreamSource) {
        let agent = info.client.streamUserAgent
        let q = quality
        let metered = AppModel.shared.metered
        // Start on what the connection carried lately (see NetworkSpeed), up to
        // the setting (Auto: 1080p, 720p on mobile data); a fixed setting is
        // also the most it may climb to.
        let limit = q == .auto ? (metered ? 720 : 1080) : q.rawValue
        let cap = q == .auto ? nil : q.rawValue
        var start = limit
        var lowest: Int?
        if qualityOverride == nil, limit <= 1080, let choice = DashHLS.choice(info) {
            let sizes = DashHLS.sizes(choice, dropAbove: cap)
            start = DashHLS.startSide(sizes, bitsPerSecond: NetworkSpeed.shared.estimate(metered: metered), limit: limit)
            // Not the tiny sizes when the start is sharp (see DashHLS.floorSide).
            lowest = DashHLS.floorSide(sizes, start: start)
        }
        // YouTube's plain files (up to 1080p); sharper, as asked, is YouTube's HLS.
        if source == .files, q.rawValue <= 1080 || info.hlsURL == nil,
           let asset = FilesPlayback.shared.asset(for: info, maxShortSide: start, dropAbove: cap, dropBelow: lowest, audio: AppModel.shared.settings.settings.audioPreference, from: from, direct: direct) {
            return (AVPlayerItem(asset: asset), .files)
        }
        if let hls = info.hlsURL {
            if source == .plainHLS { return (AVPlayerItem(asset: HLSRewriter.plainAsset(for: hls, userAgent: agent)), .plainHLS) }
            let asset = HLSRewriter.shared.asset(for: hls, maxShortSide: start, dropAbove: cap, audio: AppModel.shared.settings.settings.audioPreference, userAgent: agent)
            return (AVPlayerItem(asset: asset), .hls)
        }
        if let muxed = info.bestMuxed {
            return (AVPlayerItem(asset: HLSRewriter.plainAsset(for: muxed.url, userAgent: agent)), .plainHLS)
        }
        throw PlayerError.unplayable(InnerTubeError.withheld)
    }

    private func observe(_ item: AVPlayerItem, in slot: ShortSlot) {
        let id = slot.id
        slot.observations.append(item.observe(\.status, options: [.new]) { [weak self, weak slot] item, _ in
            let status = item.status
            let message = item.error?.localizedDescription
            Task { @MainActor in
                guard let slot else { return }
                if status == .failed { self?.failed(id, slot: slot, message: message) }
                if status == .readyToPlay { await self?.loadAudioChoices(id, slot: slot) }
            }
        })
        slot.observations.append(item.observe(\.presentationSize, options: [.new]) { [weak self] item, _ in
            let size = item.presentationSize
            Task { @MainActor in
                guard size.width > 0, size.height > 0 else { return }
                self?.orientation[id] = size.height >= size.width * 1.2
            }
        })
        slot.observations.append(slot.player.observe(\.timeControlStatus, options: [.new]) { [weak self, weak slot] player, _ in
            let playing = player.timeControlStatus == .playing
            Task { @MainActor in
                guard let self, let slot, playing, self.currentId == id, self.slots[id] === slot else { return }
                if !slot.played {
                    slot.played = true
                    self.log("Short \(id): playing after \(PlaybackLog.ms(since: max(slot.opened, self.shownAt)))")
                }
                self.ready = true
                self.record(id)
            }
        })
        slot.errorObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.newErrorLogEntryNotification, object: item, queue: .main) { [weak self] _ in
            guard let event = item.errorLog()?.events.last else { return }
            let text = "Short \(id) player: \(event.errorStatusCode) \(event.errorDomain) \(event.errorComment ?? "") (\(PlaybackLog.describe(event.uri)))"
            MainActor.assumeIsolated { self?.log(text) }
        }
        slot.endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self, weak slot] _ in
            MainActor.assumeIsolated {
                guard let slot else { return }
                self?.finished(id, slot: slot)
            }
        }
        slot.timeObserver = slot.player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 10), queue: .main) { [weak self, weak slot] time in
            MainActor.assumeIsolated {
                guard let slot else { return }
                self?.tick(id, slot: slot, time: time)
            }
        }
    }

    /** The Short on screen plays, if it's loaded; otherwise it plays as soon as it is. */
    private func play(_ slot: ShortSlot) {
        guard slot.id == currentId, active, let item = slot.player.currentItem else { return }
        item.preferredForwardBufferDuration = 0
        guard !paused else { return }
        try? AVAudioSession.sharedInstance().setActive(true)
        slot.player.playImmediately(atRate: boosted ? 2 : Float(speed))
        if audioChoices.isEmpty, slot.player.currentItem?.status == .readyToPlay {
            Task { await loadAudioChoices(slot.id, slot: slot) }
        }
    }

    /** At the end a Short starts over, as in YouTube, or the next one comes (auto-scroll). */
    private func finished(_ id: String, slot: ShortSlot) {
        guard slots[id] === slot else { return }
        if id == currentId, active, AppModel.shared.settings.settings.shortsAutoScroll, let next = nextId(after: id) {
            scroll(to: next)
            return
        }
        slot.player.seek(to: .zero)
        if id == currentId, active, !paused { slot.player.playImmediately(atRate: boosted ? 2 : Float(speed)) }
    }

    private func nextId(after id: String) -> String? {
        guard let index = videos.firstIndex(where: { $0.id == id }) else { return nil }
        return videos[(index + 1)...].first { !hidden.contains($0.id) }?.id
    }

    /** Has the pager scroll to [id]; it settles there and shows it. */
    func scroll(to id: String) {
        scrollSerial += 1
        scrollRequest = ScrollRequest(id: id, serial: scrollSerial)
    }

    /**
     * A Short failed, or stopped loading ([stalled]): it's opened again
     * with fresh links if they've expired, else from the next source, else
     * with fresh links once; after that it says so, with Try Again.
     */
    private func failed(_ id: String, slot: ShortSlot, message: String?, stalled: Bool = false) {
        guard slots[id] === slot else { return }
        let info = streams[id]
        let expired = (info?.expiresAt ?? .distantFuture) < Date().addingTimeInterval(60)
        let position = slot.seekTarget ?? slot.player.currentTime().seconds
        let resume = position.isFinite && position > 1 ? position : nil
        log("Short \(id): \(stalled ? "nothing loaded for 8 s" : "failed: \(message ?? "-")")")
        let served = FilesPlayback.isServed(slot.player.currentItem)
        drop(id)
        if !expired, slot.source == .files, !slot.direct, served {
            // Through KTube's loader first; then the same files straight from YouTube.
            log("Short \(id): opening again from the files straight from YouTube")
            prepare(id, source: .files, direct: true, retried: slot.retried, resumeAt: resume)
        } else if !expired, let next = slot.source.next(hasHLS: info?.hlsURL != nil) {
            log("Short \(id): opening again from \(next == .hls ? "YouTube's HLS" : "YouTube's HLS as it is")")
            prepare(id, source: next, retried: slot.retried, resumeAt: resume)
        } else if !slot.retried {
            log("Short \(id): opening again with fresh links")
            // Fresh links, checked again before they're trusted.
            streams[id] = nil
            Task {
                await AppModel.shared.api.distrustStreams()
                // Opened again meanwhile (a swipe back): that one carries on.
                guard slots[id] == nil, errors[id] == nil else { return }
                prepare(id, retried: true, resumeAt: resume)
                if id == currentId { show(id) }
            }
            return
        } else if stalled {
            log("Short \(id): gave up")
            errors[id] = "This Short isn't loading. Check the connection, then try again."
        } else {
            log("Short \(id): gave up")
            errors[id] = (message ?? "").contains("403") ? InnerTubeError.withheld : "This Short stopped loading."
        }
        if id == currentId { show(id) }
    }

    private func log(_ text: String) {
        PlaybackLog.shared.add(text)
    }

    /**
     * While [id] is on screen: if it waits to play and nothing more loads
     * for 8 seconds, AVPlayer would wait for ever, so it's opened another
     * way (see failed). A slow network that brings something in keeps waiting.
     */
    private func watch(_ id: String) {
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            var loadedBefore = -1.0
            var still = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self, !Task.isCancelled, self.currentId == id, self.active else { return }
                guard let slot = self.slots[id], self.errors[id] == nil, !self.paused,
                      slot.player.timeControlStatus == .waitingToPlayAtSpecifiedRate, let item = slot.player.currentItem, item.status != .failed else {
                    // Playing, paused (by hand, or by a call), or its links still coming: nothing to do.
                    still = 0
                    loadedBefore = -1
                    continue
                }
                let loaded = item.loadedTimeRanges.reduce(0.0) { $0 + $1.timeRangeValue.duration.seconds }
                if loaded > loadedBefore + 0.2 {
                    loadedBefore = loaded
                    still = 0
                } else {
                    still += 1
                }
                if still >= 8 {
                    still = 0
                    loadedBefore = -1
                    self.failed(id, slot: slot, message: nil, stalled: true)
                }
            }
        }
    }

    private func tick(_ id: String, slot: ShortSlot, time: CMTime) {
        guard id == currentId, slots[id] === slot else { return }
        let seconds = time.seconds
        guard seconds.isFinite else { return }
        self.time = seconds
        if let item = slot.player.currentItem, item.duration.isNumeric {
            let total = item.duration.seconds
            if total.isFinite, total > 0 {
                slot.duration = total
                duration = total
            }
        }
        if seconds > 0.05, slot.player.timeControlStatus == .playing, !ready { ready = true }
        // Now and then, what the player measured while loading: where the next video starts (see NetworkSpeed).
        if let item = slot.player.currentItem, Date().timeIntervalSince(slot.speedChecked) >= 5 {
            slot.speedChecked = Date()
            if FilesPlayback.isServed(item) {
                // The player only sees the phone serving it: the loader measures the network.
                if let speed = FilesPlayback.shared.loaderSpeed { NetworkSpeed.shared.note(speed, metered: AppModel.shared.metered) }
            } else if let measured = NetworkSpeed.measured(item, after: slot.measuredUpTo) {
                slot.measuredUpTo = (measured.events, measured.bytes)
                NetworkSpeed.shared.note(measured.speed, metered: AppModel.shared.metered)
            }
        }
        if !cues.isEmpty {
            let next = WebVTT.cue(in: cues, at: seconds)
            if next != cue { cue = next }
        }
    }

    private func durationOf(_ id: String) -> Double {
        slots[id]?.duration ?? streams[id]?.duration ?? 0
    }

    private func stream(_ id: String) async throws -> StreamInfo {
        if let cached = streams[id], (cached.expiresAt ?? .distantFuture) > Date().addingTimeInterval(60) { return cached }
        // A fetch already running for it (a prefetch) is waited for, not repeated.
        if let running = inflight[id] { return try await running.value }
        let task = Task { try await AppModel.shared.api.player(id) }
        inflight[id] = task
        defer { inflight[id] = nil }
        let info = try await task.value
        streams[id] = info
        return info
    }

    /** The details (channel, likes, comments) of the Short on screen and the next two. */
    private func prefetchDetails(around id: String) {
        guard let index = videos.firstIndex(where: { $0.id == id }) else { return }
        for next in videos[index...].prefix(3).map(\.id) where details[next] == nil && !fetching.contains(next) {
            fetching.insert(next)
            Task { [weak self] in
                let result = try? await AppModel.shared.api.next(videoId: next)
                guard let self else { return }
                details[next] = result
                fetching.remove(next)
                // Its title is known now: it can go into the history.
                if currentId == next, ready { record(next) }
            }
        }
        // The sound and the menu: the Short on screen and the next one.
        for next in videos[index...].prefix(2).map(\.id) where reels[next] == nil && !fetching.contains("r" + next) {
            fetching.insert("r" + next)
            Task { [weak self] in
                let result = try? await AppModel.shared.api.reelItem(next)
                guard let self else { return }
                if let result { reels[next] = result }
                fetching.remove("r" + next)
            }
        }
    }

    private func stopPlayback() {
        watchdog?.cancel()
        neighbourTask?.cancel()
        for key in Array(slots.keys) { drop(key) }
        ready = false
        time = 0
        duration = 0
    }

    func togglePause() {
        guard let player = currentPlayer else { return }
        paused.toggle()
        if paused { player.pause() } else { player.playImmediately(atRate: boosted ? 2 : Float(speed)) }
        Haptics.tap()
    }

    func setClearScreen(_ on: Bool) {
        clearScreen = on
    }

    func boost(_ on: Bool) {
        guard let player = currentPlayer, on != boosted else { return }
        boosted = on
        if on {
            paused = false
            player.rate = 2
            Haptics.tap()
        } else {
            player.rate = paused ? 0 : Float(speed)
        }
    }

    func seek(to fraction: Double) {
        guard duration > 0, let id = currentId, let slot = slots[id] else { return }
        let player = slot.player
        let seconds = max(0, min(duration - 0.1, fraction * duration))
        let target = CMTime(seconds: seconds, preferredTimescale: 600)
        let loaded = player.currentItem?.loadedTimeRanges.contains { $0.timeRangeValue.containsTime(target) } ?? false
        if !loaded { log("Short \(id): jump to \(Format.clock(seconds)), outside the loaded part") }
        // If it stalls there, it's opened again at the jump, not where it was.
        slot.seekTarget = seconds
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak slot] done in
            Task { @MainActor in
                if done, slot?.seekTarget == seconds { slot?.seekTarget = nil }
            }
        }
        time = seconds
    }

    // --------------------------------------------------------- the menu --

    func setSpeed(_ value: Double) {
        speed = value
        if let player = currentPlayer, !paused, !boosted { player.rate = Float(value) }
    }

    /** A quality for these Shorts (nil: the setting). The ones loaded are loaded again. */
    func setQuality(_ value: VideoQuality?) {
        guard value != qualityOverride else { return }
        qualityOverride = value
        let position = currentPlayer?.currentTime()
        for key in Array(slots.keys) { drop(key) }
        guard let currentId else { return }
        show(currentId)
        if let position, position.seconds > 1 {
            Task {
                // Back to where it was once the new player has it.
                for _ in 0..<40 {
                    if let player = currentPlayer, player.currentItem?.status == .readyToPlay {
                        _ = await player.seek(to: position)
                        return
                    }
                    try? await Task.sleep(nanoseconds: 100_000_000)
                }
            }
        }
    }

    private func loadAudioChoices(_ id: String, slot: ShortSlot) async {
        guard id == currentId, slots[id] === slot, let item = slot.player.currentItem else { return }
        let result = await AudioTracks.load(item)
        guard id == currentId, slots[id] === slot else { return }
        audioChoices = result?.choices ?? []
        audioChoice = result?.selected
    }

    func selectAudio(_ choice: String) {
        guard let item = currentPlayer?.currentItem else { return }
        audioChoice = choice
        Task { await AudioTracks.select(choice, in: item) }
    }

    /** Captions for the Short on screen, when they're on (the same setting as videos). */
    private func setUpCaptions(_ id: String) {
        guard captionsFor != id else { return }
        let settings = AppModel.shared.settings.settings
        let tracks = streams[id]?.captions ?? []
        captionTracks = tracks
        guard settings.captionsOn, !tracks.isEmpty else { return }
        captionsFor = id
        let language = settings.captionLanguage
        let pick = tracks.first { $0.languageCode == language && !$0.isAutoGenerated }
            ?? tracks.first { $0.languageCode.hasPrefix(language) }
            ?? tracks.first { !$0.isAutoGenerated }
            ?? tracks.first
        if let pick { loadCaptions(pick, for: id) }
    }

    /** Shows [track] for the Short on screen (nil: captions off, for Shorts and videos). */
    func selectCaptions(_ track: CaptionTrack?) {
        guard let currentId else { return }
        captionsFor = currentId
        AppModel.shared.settings.update {
            $0.captionsOn = track != nil
            if let track { $0.captionLanguage = track.languageCode }
        }
        guard let track else {
            captionTrack = nil
            cues = []
            cue = nil
            return
        }
        loadCaptions(track, for: currentId)
    }

    private func loadCaptions(_ track: CaptionTrack, for id: String) {
        captionTrack = track
        cues = []
        cue = nil
        Task {
            guard let data = try? await AppModel.shared.api.get(track.vttURL()), currentId == id, captionTrack == track else { return }
            cues = WebVTT.parse(String(decoding: data, as: UTF8.self))
            cue = WebVTT.cue(in: cues, at: time)
        }
    }

    // ------------------------------------------------------------ likes --

    /** Whether the account likes [id], dislikes it or neither. */
    func likeStatus(_ id: String) -> LikeStatus {
        ratings[id] ?? details[id]?.likeStatus ?? .indifferent
    }

    /**
     * Likes, dislikes or takes either back, on the YouTube account. Signed
     * out, it says how to sign in and returns false.
     */
    @discardableResult
    func rate(_ id: String, _ new: LikeStatus) -> Bool {
        let model = AppModel.shared
        guard model.account.isSignedIn else {
            model.messages.show("Sign in to YouTube (Settings → Account) to like videos.")
            return false
        }
        let before = likeStatus(id)
        ratings[id] = new
        Haptics.success()
        Task {
            do {
                switch new {
                case .like: try await model.api.like(id)
                case .dislike: try await model.api.dislike(id)
                case .indifferent: try await model.api.removeLike(id)
                }
            } catch {
                if ratings[id] == new { ratings[id] = before }
                model.messages.error(error.localizedDescription)
            }
        }
        return true
    }

    /** A double tap: likes the Short. One liked already stays liked. Signed out: false. */
    func doubleTapLike(_ id: String) -> Bool {
        if likeStatus(id) == .like, AppModel.shared.account.isSignedIn {
            Haptics.tap()
            return true
        }
        return rate(id, .like)
    }

    /** "Not interested" / "Don't recommend channel": tells YouTube, and the Short goes. */
    func sendFeedback(_ token: String, for id: String) async -> Bool {
        do {
            try await AppModel.shared.api.feedback(token)
        } catch {
            return false
        }
        hidden.insert(id)
        if id == currentId, let next = nextId(after: id) { scroll(to: next) }
        return true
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
    }
}

/** One Short made ready to play: a player of its own, loaded ahead of the swipe. */
@MainActor
final class ShortSlot {
    let id: String
    let player = AVPlayer()
    var task: Task<Void, Never>?
    var observations: [NSKeyValueObservation] = []
    var endObserver: NSObjectProtocol?
    var timeObserver: Any?
    var duration: Double = 0
    /** Where it plays from: the files first, then YouTube's HLS (see StreamSource). */
    var source: StreamSource = .files
    /** The files straight from YouTube, not through KTube's loader (it failed for this Short). */
    var direct = false
    /** Fresh links were fetched once already. */
    var retried = false
    /** Opened again after it stopped loading: where to carry on. */
    var resumeAt: Double?
    /** When its links were asked for, and whether it has played (for the playback log). */
    let opened = Date()
    var played = false
    var errorObserver: NSObjectProtocol?
    /** How much of the player's access log was counted for NetworkSpeed, and when it was last looked at. */
    var measuredUpTo: (events: Int, bytes: Int64) = (0, 0)
    var speedChecked = Date.distantPast
    /** A jump that hasn't finished yet. */
    var seekTarget: Double?

    init(id: String) {
        self.id = id
        player.actionAtItemEnd = .none
        player.automaticallyWaitsToMinimizeStalling = true
        player.allowsExternalPlayback = false
    }

    func tearDown() {
        task?.cancel()
        observations = []
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        if let errorObserver { NotificationCenter.default.removeObserver(errorObserver) }
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        errorObserver = nil
        endObserver = nil
        timeObserver = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
    }
}

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
