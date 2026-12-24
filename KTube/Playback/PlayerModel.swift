import AVFoundation
import AVKit
import CoreImage
import MediaPlayer
import Observation
import SwiftUI
import UIKit

enum PlayerPresentation: Equatable {
    case hidden, mini, expanded
}

/**
 * The one player in the app. Videos play natively in AVPlayer from the HLS
 * stream YouTube's iPhone app is given (or a downloaded file), the same
 * player for the page, the mini player, full screen, Picture in Picture and
 * the lock screen.
 */
@MainActor
@Observable
final class PlayerModel {
    // ---------------------------------------------------------------- what --
    var presentation: PlayerPresentation = .hidden
    private(set) var fullscreen = false
    /** Full screen with the phone kept upright, even for a wide video (pulling the page down). */
    private(set) var fullscreenUpright = false
    private(set) var video: VideoItem?
    private(set) var stream: StreamInfo?
    private(set) var details: VideoDetails?
    private(set) var loading = false
    private(set) var error: String?
    private(set) var playingOffline = false

    // -------------------------------------------------------------- state --
    private(set) var isPlaying = false
    private(set) var buffering = false
    private(set) var time: Double = 0
    private(set) var duration: Double = 0
    private(set) var buffered: Double = 0
    private(set) var ended = false
    /** Width ÷ height of the picture. */
    private(set) var videoAspect: CGFloat = 16 / 9
    var controlsVisible = true
    /** Pinch: fill the screen, cutting the edges, instead of fitting the picture. */
    var zoomToFill = false {
        didSet { layer?.videoGravity = zoomToFill ? .resizeAspectFill : .resizeAspect }
    }
    private(set) var speed: Double = 1
    /** Pressing and holding plays at twice the speed, as in YouTube. */
    private(set) var boosted = false
    private(set) var quality: VideoQuality = .auto
    /** Videos picked with "Play next" and "Add to queue": they play before anything else. */
    private(set) var userQueue: [VideoItem] = []
    /** The video's end screen and info cards. */
    private(set) var extras: WatchExtras?
    /** An info card that just came up, shown over the video for a few seconds. */
    private(set) var cardTeaser: InfoCard?
    /** When playback stops by itself. */
    private(set) var sleepTimer: SleepTimer?
    /** The glow around the picture (ambient mode): the colours of its top and bottom. */
    private(set) var ambient: [Color] = []
    /** The audio languages of a dubbed video, and the one playing. */
    private(set) var audioChoices: [AudioChoice] = []
    private(set) var audioChoice: String?
    private(set) var captionTracks: [CaptionTrack] = []
    private(set) var captionTrack: CaptionTrack?
    /** The language the captions are machine-translated into, if they are. */
    private(set) var captionTranslation: String?
    private(set) var cue: CaptionCue?
    private(set) var segments: [SponsorSegment] = []
    private(set) var queue: PlaylistQueue?
    private(set) var shuffle = false
    var loop = false
    private(set) var pipActive = false
    /** Counting down to the next video, when autoplay is on. */
    private(set) var upNextCountdown: Int?
    /** While a clip is being chosen, play only this part, over and over. */
    var loopRange: ClosedRange<Double>?

    // ------------------------------------------------------------ plumbing --
    let player = AVPlayer()
    private unowned let model: AppModel
    @ObservationIgnored private weak var layer: AVPlayerLayer?
    @ObservationIgnored private var pip: AVPictureInPictureController?
    private let pipDelegate = PiPDelegate()
    /** Picture in Picture was started with its button, not by leaving KTube. */
    @ObservationIgnored private var pipByHand = false
    /** The picture goes back into the video's page once KTube is in front again. */
    @ObservationIgnored private var pipComesBack = false
    @ObservationIgnored private var cues: [CaptionCue] = []
    @ObservationIgnored private var skipped: Set<String> = []
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private var itemObservations: [NSKeyValueObservation] = []
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var detailsTask: Task<Void, Never>?
    @ObservationIgnored private var countdownTask: Task<Void, Never>?
    @ObservationIgnored private var hideControlsTask: Task<Void, Never>?
    @ObservationIgnored private var lastRecorded: Double = -100
    /** Fresh stream links were fetched once already for this video. */
    @ObservationIgnored private var retried = false
    /** Where the video plays from: the files first, YouTube's HLS when they fail or for AirPlay. */
    @ObservationIgnored private var source: StreamSource = .files
    /** The files through KTube's loader failed for this video: straight from YouTube instead. */
    @ObservationIgnored private var filesDirect = false
    /** Times this video stopped loading and was opened again; each try starts smaller. */
    @ObservationIgnored private var stalls = 0
    @ObservationIgnored private var watchdog: Task<Void, Never>?
    /** While it waits to play: since when, how much was loaded, and when that last grew. */
    @ObservationIgnored private var waitStart: Date?
    @ObservationIgnored private var waitLoaded: Double = 0
    @ObservationIgnored private var waitProgress: Date?
    /** A jump not yet playing: where to, when, and whether it left what was loaded. */
    @ObservationIgnored private var seekTarget: Double?
    @ObservationIgnored private var seekStarted = Date()
    @ObservationIgnored private var seekOutside = false
    /** Fresh links were fetched once already for a jump that didn't load. */
    @ObservationIgnored private var seekRefreshed = false
    @ObservationIgnored private var seekSerial = 0
    /** When the video playing was opened, for the playback log. */
    @ObservationIgnored private var openedAt = Date()
    /**
     * Auto, from the files: the sizes on offer (smallest first) and how far
     * up the player may go now. It may always go down by itself; going up
     * waits until the speed and what's loaded plainly allow (see stepUp).
     */
    @ObservationIgnored private var ladder: [DashHLS.Size] = []
    @ObservationIgnored private var ceiling = 0
    @ObservationIgnored private var ceilingChanged = Date()
    /** Until then the player finds its feet (it may open small and climb): its moves down aren't followed. */
    @ObservationIgnored private var settled = Date()
    @ObservationIgnored private var lastStall = Date.distantPast
    /** The speed the player measured on this video lately (bits per second), and how much of its log was counted. */
    @ObservationIgnored private var measuredSpeed: Double?
    @ObservationIgnored private var measuredUpTo: (events: Int, bytes: Int64) = (0, 0)
    @ObservationIgnored private var speedNoted = Date.distantPast
    /** The size on screen (its shorter side), for the log and for opening again after a stall. */
    @ObservationIgnored private var playingSide = 0
    @ObservationIgnored private var stallObserver: NSObjectProtocol?
    @ObservationIgnored private var accessLogObserver: NSObjectProtocol?
    @ObservationIgnored private var errorLogObserver: NSObjectProtocol?
    @ObservationIgnored private var lastLogged = ""
    @ObservationIgnored private var played: [String] = []
    @ObservationIgnored private var deviceTurnedLandscape = false
    /** The picture is really moving: not paused, and not waiting to load. */
    @ObservationIgnored private var rolling = false
    /** The video just opened hasn't played a frame yet. */
    @ObservationIgnored private var firstRoll = true
    /** The last of the playlist's videos that played: it goes on after this one when another is played in between. */
    @ObservationIgnored private var queuePlace: String?
    /** Paused with a button, rather than by iOS. */
    @ObservationIgnored private var pausedByHand = false
    @ObservationIgnored private var stoppedAt = Date.distantPast
    /** It was playing when a call or another app took over. */
    @ObservationIgnored private var interrupted = false
    @ObservationIgnored private var nowPlayingArtwork: MPMediaItemArtwork?
    @ObservationIgnored private var shownCards: Set<String> = []
    @ObservationIgnored private var teaserTask: Task<Void, Never>?
    @ObservationIgnored private var sleepTask: Task<Void, Never>?
    @ObservationIgnored private var videoOutput: AVPlayerItemVideoOutput?
    @ObservationIgnored private var ambientTask: Task<Void, Never>?
    @ObservationIgnored private let ciContext = CIContext(options: [.workingColorSpace: NSNull()])

    init(model: AppModel) {
        self.model = model
        speed = model.settings.settings.speed
        player.allowsExternalPlayback = true
        player.automaticallyWaitsToMinimizeStalling = true
        observePlayer()
        setUpRemoteCommands()
        observeApp()
        pipDelegate.owner = self
    }

    // ============================================================ playing ==

    func play(_ item: VideoItem, playlistId: String? = nil, startAt: Double? = nil, shuffle: Bool = false) {
        let samePlaylist = playlistId != nil && playlistId == queue?.id
        if !samePlaylist {
            queue = nil
            queuePlace = nil
            self.shuffle = shuffle
        } else if shuffle {
            self.shuffle = true
        }
        if let queue, queue.videos.contains(where: { $0.id == item.id }) { queuePlace = item.id }
        // A quality picked by hand is for the video it was picked for.
        if item.id != video?.id { quality = .auto }
        recordHistory(force: true)
        cancelCountdown()
        loadTask?.cancel()
        detailsTask?.cancel()
        video = item
        details = nil
        stream = nil
        error = nil
        ended = false
        loading = true
        time = startAt ?? 0
        duration = Double(item.durationSeconds ?? 0)
        buffered = 0
        segments = []
        skipped = []
        cues = []
        cue = nil
        captionTracks = []
        captionTrack = nil
        captionTranslation = nil
        audioChoices = []
        audioChoice = nil
        extras = nil
        cardTeaser = nil
        shownCards = []
        ambient = []
        loopRange = nil
        retried = false
        source = .files
        filesDirect = false
        stalls = 0
        waitStart = nil
        seekTarget = nil
        seekRefreshed = false
        openedAt = Date()
        ladder = []
        lastStall = .distantPast
        measuredSpeed = nil
        playingSide = 0
        log("▶ \(item.id) \(item.title.prefix(40))")
        boosted = false
        zoomToFill = false
        lastRecorded = -100
        nowPlayingArtwork = nil
        played.removeAll { $0 == item.id }
        played.append(item.id)
        firstRoll = true
        if presentation == .hidden || presentation == .mini, !fullscreen {
            presentation = .expanded
        }
        player.replaceCurrentItem(with: nil)
        showControls()
        loadTask = Task { await load(item, playlistId: playlistId, startAt: startAt) }
        detailsTask = Task { await loadDetails(item.id, playlistId: playlistId) }
        Task { await loadSponsorSegments(item.id) }
        Task { await loadExtras(item.id) }
        userQueue.removeAll { $0.id == item.id }
    }

    /** [reuse]: the stream links already fetched, when only the source changes. */
    private func load(_ item: VideoItem, playlistId: String?, startAt: Double?, reuse: StreamInfo? = nil) async {
        let settings = model.settings.settings
        let resume = startAt ?? (settings.resumePlayback ? model.library.resumePosition(item.id) : nil)
        if let test = ProcessInfo.processInfo.environment["KTUBE_STREAM"].flatMap(URL.init(string:)) {
            playingOffline = true
            start(AVPlayerItem(asset: AVURLAsset(url: test)), at: resume)
            if duration == 0 { duration = 1800 }
            loading = false
            return
        }
        // A downloaded copy plays from the phone, with no network at all.
        if let local = model.downloads.localVideo(item.id) {
            playingOffline = true
            let file = model.downloads.fileURL(local)
            let playerItem = AVPlayerItem(asset: AVURLAsset(url: file))
            start(playerItem, at: resume)
            if duration == 0 { duration = local.duration }
            loading = false
            // Captions and the storyboard still come from YouTube when online.
            if let info = try? await model.api.player(item.id), !Task.isCancelled {
                stream = info
                setUpCaptions(info)
            }
            return
        }
        playingOffline = false
        do {
            let info: StreamInfo
            if let reuse, reuse.videoId == item.id {
                info = reuse
            } else {
                let asked = Date()
                info = try await model.api.player(item.id)
                log("\(item.id): YouTube answered as \(info.client.name) in \(PlaybackLog.ms(since: asked)); files \(DashHLS.whyNot(info).map { "no (\($0))" } ?? "yes"), HLS \(info.hlsURL != nil ? "yes" : "no")")
            }
            guard !Task.isCancelled else { return }
            guard info.isPlayable, info.hasStreams else {
                throw PlayerError.unplayable(info.reason ?? "This video can't be played.")
            }
            stream = info
            fill(from: info)
            guard let playerItem = await makeItem(info, at: info.isLive ? nil : resume) else {
                throw PlayerError.unplayable("There's no stream of this video this iPhone can play.")
            }
            guard !Task.isCancelled else { return }
            if info.duration > 0 { duration = info.duration }
            start(playerItem, at: info.isLive ? nil : resume)
            applyQuality()
            applyLoudness(info)
            setUpCaptions(info)
            loading = false
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled else { return }
            loading = false
            self.error = error.localizedDescription
            log("\(item.id): can't play: \(error.localizedDescription)")
            updateNowPlaying()
        }
    }

    /** Fills in what a link or a notification didn't know about the video. */
    private func fill(from info: StreamInfo) {
        guard var current = video, current.id == info.videoId else { return }
        if current.title.isEmpty { current.title = info.title }
        if current.channelName == nil || current.channelName?.isEmpty == true { current.channelName = info.author }
        if current.channelId == nil { current.channelId = info.channelId }
        if current.durationSeconds == nil, info.duration > 0 { current.durationSeconds = Int(info.duration) }
        if info.isLive { current.isLive = true }
        video = current
        updateNowPlaying()
    }

    private func makeItem(_ info: StreamInfo, at position: Double?) async -> AVPlayerItem? {
        let options: [String: Any] = [AVURLAssetHTTPUserAgentKey: info.client.streamUserAgent]
        let q = effectiveQuality
        // Picked by hand for this video: that size only, as in YouTube (it waits
        // rather than drop). The settings are the most Auto may go up to.
        let picked = quality != .auto
        let limit = q == .auto ? 1080 : q.rawValue
        let choice = DashHLS.choice(info)
        let all = choice.map { DashHLS.sizes($0, dropAbove: picked ? nil : min(limit, 1080)) } ?? []
        let start = picked ? q.rawValue : startSide(all, quality: q, limit: limit)
        // Auto: not the tiny sizes when the start is sharp (see DashHLS.floorSide).
        let lowest = picked ? nil : DashHLS.floorSide(all, start: start)
        let sizes = choice.map { DashHLS.sizes($0, dropAbove: picked ? nil : min(limit, 1080), dropBelow: lowest) } ?? []
        ladder = []
        // A TV can't open playlists made on the phone: YouTube's own link.
        if player.isExternalPlaybackActive, info.hlsURL != nil { source = .plainHLS }
        if source == .files {
            // The files go up to 1080p (H.264); sharper, as asked, is YouTube's HLS.
            if q.rawValue <= 1080 || info.hlsURL == nil,
               let asset = FilesPlayback.shared.asset(for: info, maxShortSide: start, dropAbove: picked ? nil : min(limit, 1080), dropBelow: lowest, single: picked, audio: model.settings.settings.audioPreference, from: position ?? 0, direct: filesDirect) {
                if !picked, sizes.count > 1 {
                    ladder = sizes
                    ceiling = sizes.lastIndex { $0.side <= start } ?? 0
                    ceilingChanged = Date()
                    settled = Date().addingTimeInterval(30)
                }
                let speed = NetworkSpeed.text(NetworkSpeed.shared.estimate(metered: model.metered))
                let way = FilesPlayback.isLocal(asset.url) ? "through KTube's loader" : "straight from YouTube"
                log("\(info.videoId): plays from the files \(way), \(picked ? "only" : "starting at") \(start)p (\(model.metered ? "mobile data" : "Wi-Fi") lately: \(speed))")
                let item = AVPlayerItem(asset: asset)
                item.preferredForwardBufferDuration = 0
                item.startsOnFirstEligibleVariant = true
                return item
            }
            source = .hls
        }
        if let hls = info.hlsURL {
            let agent = info.client.streamUserAgent
            let asset: AVURLAsset
            if source == .plainHLS {
                asset = HLSRewriter.plainAsset(for: hls, userAgent: agent)
            } else {
                asset = HLSRewriter.shared.asset(for: hls, maxShortSide: start, audio: model.settings.settings.audioPreference, userAgent: agent)
            }
            log("\(info.videoId): plays from YouTube's HLS\(source == .plainHLS ? " as it is" : ", starting at \(start)p")")
            let item = AVPlayerItem(asset: asset)
            item.preferredForwardBufferDuration = 0
            item.startsOnFirstEligibleVariant = true
            return item
        }
        let maxHeight = effectiveQuality.rawValue > 0 ? effectiveQuality.rawValue : 1080
        let pair = info.downloadPair(maxHeight: maxHeight)
        guard let videoFormat = pair.video else { return nil }
        let videoAsset = AVURLAsset(url: videoFormat.url, options: options)
        guard let audioFormat = pair.audio else { return AVPlayerItem(asset: videoAsset) }
        // Picture and sound come as two files: put them together without copying.
        let audioAsset = AVURLAsset(url: audioFormat.url, options: options)
        do {
            let composition = AVMutableComposition()
            async let videoTracks = videoAsset.loadTracks(withMediaType: .video)
            async let audioTracks = audioAsset.loadTracks(withMediaType: .audio)
            async let videoDuration = videoAsset.load(.duration)
            guard let sourceVideo = try await videoTracks.first, let sourceAudio = try await audioTracks.first else { return nil }
            // AVFoundation counts YouTube's files twice.
            let length = MP4Header.length(reported: try await videoDuration.seconds, known: info.duration)
            let range = CMTimeRange(start: .zero, duration: CMTime(seconds: length, preferredTimescale: 90_000))
            let v = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
            let a = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
            try v?.insertTimeRange(range, of: sourceVideo, at: .zero)
            try a?.insertTimeRange(range, of: sourceAudio, at: .zero)
            return AVPlayerItem(asset: composition)
        } catch {
            return info.bestMuxed.map { AVPlayerItem(asset: AVURLAsset(url: $0.url, options: options)) }
        }
    }

    private func start(_ item: AVPlayerItem, at position: Double?) {
        observe(item)
        startAmbient(item)
        startWatchdog(item)
        player.replaceCurrentItem(with: item)
        if let position, position > 1 {
            let target = CMTime(seconds: position, preferredTimescale: 600)
            player.seek(to: target, toleranceBefore: .zero, toleranceAfter: CMTime(seconds: 1, preferredTimescale: 600))
            time = position
            if seekTarget != nil { seekTarget = position }
        }
        measuredUpTo = (0, 0)
        try? AVAudioSession.sharedInstance().setActive(true)
        player.defaultRate = Float(speed)
        // Plays once enough has loaded to go on without stopping (rather than at
        // the first frame, which stopped again at the first slow moment). The
        // watchdog starts it anyway if the player is too careful (see checkWaiting).
        player.play()
        recordHistory(force: true)
        updateNowPlaying()
        loadArtwork()
    }

    private func loadDetails(_ id: String, playlistId: String?) async {
        do {
            let index = queue?.videos.firstIndex { $0.id == id }
            let result = try await model.api.next(videoId: id, playlistId: playlistId, index: index)
            guard !Task.isCancelled, video?.id == id else { return }
            details = result
            if var current = video {
                if current.title.isEmpty { current.title = result.title }
                if current.channelName == nil, let channel = result.channel { current.channelName = channel.title }
                if current.channelId == nil { current.channelId = result.channel?.id }
                if current.channelAvatar == nil { current.channelAvatar = result.channel?.avatar }
                if current.viewsText == nil { current.viewsText = result.shortViewsText }
                if current.publishedText == nil { current.publishedText = result.relativeDateText }
                video = current
            }
            if let list = result.playlist {
                let known = list.videos.contains { $0.id == id }
                if queue?.id == list.id, let existing = queue, existing.videos.count > list.videos.count || !known {
                    var merged = existing
                    merged.currentIndex = existing.videos.firstIndex { $0.id == id } ?? existing.currentIndex
                    queue = merged
                } else {
                    queue = list
                }
                if known { queuePlace = id }
            }
            updateNowPlaying()
        } catch {}
    }

    private func loadSponsorSegments(_ id: String) async {
        let settings = model.settings.settings
        guard settings.sponsorBlock else { return }
        let categories = Set(settings.sponsorCategories.compactMap(SponsorCategory.init(rawValue:)))
        guard !categories.isEmpty else { return }
        let found = await SponsorBlock.segments(videoId: id, categories: categories)
        guard video?.id == id else { return }
        segments = found
    }

    func retry() {
        guard let video else { return }
        play(video, playlistId: queue?.id, startAt: time > 0 ? time : nil)
    }

    // =========================================================== controls ==

    func togglePlay() {
        if ended {
            seek(to: 0)
            ended = false
            player.play()
            return
        }
        if player.timeControlStatus == .paused { resume() } else { pause() }
    }

    func resume() {
        cancelCountdown()
        try? AVAudioSession.sharedInstance().setActive(true)
        player.defaultRate = Float(speed)
        if boosted { player.rate = 2 } else { player.play() }
    }

    func pause() {
        pausedByHand = true
        interrupted = false
        player.pause()
        recordHistory(force: true)
    }

    func seek(to seconds: Double, precise: Bool = true) {
        let upper = duration > 0 ? duration : seconds
        let target = max(0, min(seconds, upper))
        // Outside what's loaded, the jump has to fetch: watched (see checkWaiting).
        let loaded = player.currentItem?.loadedTimeRanges.map(\.timeRangeValue) ?? []
        let inside = loaded.contains { $0.start.seconds - 0.5 <= target && target < ($0.start + $0.duration).seconds - 0.5 }
        if !inside {
            log("\(video?.id ?? "-"): jump from \(Format.clock(time)) to \(Format.clock(target)), outside the loaded part")
        }
        seekTarget = target
        seekOutside = !inside
        seekStarted = Date()
        waitStart = nil
        time = target
        ended = false
        let tolerance = precise ? CMTime.zero : CMTime(seconds: 2, preferredTimescale: 600)
        seekSerial += 1
        let serial = seekSerial
        let item = player.currentItem
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: tolerance, toleranceAfter: tolerance) { [weak self] finished in
            DispatchQueue.main.async { self?.seekDone(serial, item: item, finished: finished) }
        }
        updateNowPlaying()
    }

    /**
     * AVPlayer gave up on a jump (it then goes on where it was): one that
     * left what was loaded is opened again at the jump (see jumpStuck).
     */
    private func seekDone(_ serial: Int, item: AVPlayerItem?, finished: Bool) {
        guard serial == seekSerial, let item, player.currentItem === item, let target = seekTarget else { return }
        if finished {
            // Where it landed (a loose jump lands near): what the bar and a reopen go by.
            let landed = item.currentTime().seconds
            if landed.isFinite, abs(landed - target) < 5 { seekTarget = landed }
            if !seekOutside { seekTarget = nil }
            return
        }
        log("\(video?.id ?? "-"): the jump to \(Format.clock(target)) didn't finish")
        if seekOutside, item.status != .failed {
            seekOutside = false
            jumpStuck()
        } else {
            seekTarget = nil
        }
    }

    func seek(by delta: Double) {
        seek(to: time + delta)
    }

    func setSpeed(_ value: Double) {
        speed = value
        player.defaultRate = Float(value)
        if player.timeControlStatus != .paused, !boosted { player.rate = Float(value) }
        model.settings.update { $0.speed = value }
        updateNowPlaying()
    }

    func beginBoost() {
        guard !boosted, isPlaying || player.timeControlStatus != .paused else { return }
        boosted = true
        Haptics.tap()
        player.rate = 2
    }

    func endBoost() {
        guard boosted else { return }
        boosted = false
        if player.timeControlStatus != .paused { player.rate = Float(speed) }
    }

    func setQuality(_ value: VideoQuality) {
        quality = value
        stalls = 0
        if source == .files, !playingOffline, let stream, let video, player.currentItem != nil {
            // From the files a size picked by hand is the only one in the playlist
            // (and Auto brings them all back): opened again from where it was.
            // Sharper than the files go is YouTube's HLS.
            if effectiveQuality.rawValue > 1080, stream.hlsURL != nil { source = .hls }
            log("\(video.id): quality \(value.label) at \(Format.clock(seekTarget ?? time))")
            reload(video, at: seekTarget ?? time, reuse: stream)
        } else if stream?.hlsURL != nil || playingOffline {
            applyQuality()
        } else if let video {
            // Separate files: open the stream again at the new size, where it was.
            play(video, playlistId: queue?.id, startAt: time)
            quality = value
        }
    }

    /**
     * The size to start on: what the connection carried lately (720p
     * before anything was measured), up to [limit]. After a stall, no
     * sharper than what was playing; after the second, a size below it.
     */
    private func startSide(_ sizes: [DashHLS.Size], quality q: VideoQuality, limit: Int) -> Int {
        guard !sizes.isEmpty else {
            // Nothing to go by (YouTube's HLS only): as sharp as the setting allows.
            let start = q == .auto ? (model.metered ? 720 : 1080) : q.rawValue
            return stalls > 0 ? min(start, stalls == 1 ? 720 : 480) : start
        }
        var side = DashHLS.startSide(sizes, bitsPerSecond: NetworkSpeed.shared.estimate(metered: model.metered), limit: limit)
        if stalls > 0 {
            let reference = playingSide > 0 ? min(playingSide, side) : side
            let below = sizes.last { $0.side < reference }?.side ?? reference
            side = stalls == 1 ? reference : below
        }
        return side
    }

    /** What to play at: the one picked for this video, or the setting for this network. */
    private var effectiveQuality: VideoQuality {
        if quality != .auto { return quality }
        let settings = model.settings.settings
        return model.metered ? settings.cellularQuality : settings.quality
    }

    private func applyQuality() {
        guard let item = player.currentItem else { return }
        if FilesPlayback.isFiles(item) {
            // The playlist holds what may play (one size, when picked by hand);
            // on Auto, how far up it may go now is KTube's (see stepUp).
            item.preferredMaximumResolution = .zero
            item.preferredPeakBitRate = ladder.indices.contains(ceiling) ? Double(ladder[ceiling].peak) + 1000 : 0
            return
        }
        let q = effectiveQuality
        if q == .auto {
            item.preferredMaximumResolution = .zero
            item.preferredPeakBitRate = 0
        } else {
            // A square box, so an upright video's 1080×1920 counts as the 1080p it is.
            let side = ceil(CGFloat(q.rawValue) * 16 / 9) + 2
            item.preferredMaximumResolution = CGSize(width: side, height: side)
            item.preferredPeakBitRate = 0
        }
    }

    private func applyLoudness(_ info: StreamInfo) {
        guard model.settings.settings.normalizeVolume, let db = info.loudnessDb, db > 0 else {
            player.volume = 1
            return
        }
        player.volume = Float(max(0.3, pow(10, -db / 20)))
    }

    // ------------------------------------------------------------ captions --

    private func setUpCaptions(_ info: StreamInfo) {
        captionTracks = info.captions
        guard model.settings.settings.captionsOn, !info.captions.isEmpty else { return }
        let language = model.settings.settings.captionLanguage
        let pick = info.captions.first { $0.languageCode == language && !$0.isAutoGenerated }
            ?? info.captions.first { $0.languageCode.hasPrefix(language) }
            ?? info.captions.first { !$0.isAutoGenerated }
        if let pick { selectCaptions(pick) }
    }

    func selectCaptions(_ track: CaptionTrack?, translateTo: String? = nil) {
        captionTrack = track
        captionTranslation = track == nil ? nil : translateTo
        cues = []
        cue = nil
        guard let track else {
            model.settings.update { $0.captionsOn = false }
            return
        }
        model.settings.update {
            $0.captionsOn = true
            $0.captionLanguage = translateTo ?? track.languageCode
        }
        let id = video?.id
        Task {
            guard let data = try? await model.api.get(track.vttURL(translateTo: translateTo)), video?.id == id else { return }
            cues = WebVTT.parse(String(decoding: data, as: UTF8.self))
            cue = WebVTT.cue(in: cues, at: time)
        }
    }

    // ------------------------------------------------------------- queue --

    /** Where in the playlist we are: at the video playing, or, with one from the queue in between, at the one before it. */
    private var placeInQueue: Int? {
        queue?.videos.firstIndex { $0.id == video?.id } ?? queue?.videos.firstIndex { $0.id == queuePlace }
    }

    var nextVideo: VideoItem? {
        if let queued = userQueue.first { return queued }
        if let queue, let index = placeInQueue {
            if shuffle {
                let remaining = queue.videos.filter { !played.contains($0.id) }
                return remaining.randomElement()
            }
            if index + 1 < queue.videos.count { return queue.videos[index + 1] }
        }
        return upNext.first { !played.contains($0.id) && !$0.isLive && !$0.isUpcoming }
    }

    var previousVideo: VideoItem? {
        if let queue, let index = placeInQueue {
            // One from the queue in between: back to the playlist's.
            if queue.videos[index].id != video?.id { return queue.videos[index] }
            if index > 0 { return queue.videos[index - 1] }
        }
        return played.dropLast().last.flatMap { id in model.library.history.first { $0.video.id == id }?.video }
    }

    /** Related videos, without Shorts and with what's been watched here left out. */
    var upNext: [VideoItem] {
        guard let details else { return [] }
        return details.related.compactMap { item -> VideoItem? in
            if case .video(let v) = item { return v }
            return nil
        }
    }

    var currentChapter: Chapter? {
        details?.chapters.last { $0.start <= time + 0.5 }
    }

    #if DEBUG
    /** For CI's screenshots: chapters on a video that has none. */
    func debugSetChapters(_ chapters: [Chapter]) {
        details?.chapters = chapters
    }
    #endif

    /** The chapter after the one playing, if there is one. */
    var nextChapter: Chapter? {
        details?.chapters.first { $0.start > time + 0.5 }
    }

    /** Skips to the start of the next chapter. */
    func skipToNextChapter() {
        guard let next = nextChapter else { return }
        seek(to: next.start)
    }

    /**
     * Back to the start of the chapter playing, or, within its first three
     * seconds, to the start of the one before (as a music player's back button does).
     */
    func skipToPreviousChapter() {
        guard let chapters = details?.chapters, !chapters.isEmpty else { return }
        guard let index = chapters.lastIndex(where: { $0.start <= time + 0.5 }) else {
            seek(to: 0)
            return
        }
        if time - chapters[index].start > 3 || index == 0 {
            seek(to: chapters[index].start)
        } else {
            seek(to: chapters[index - 1].start)
        }
    }

    func playNext() {
        guard let next = nextVideo else { return }
        if userQueue.first?.id == next.id {
            // Picked by hand: it plays on its own, and the playlist it came from (if any) carries on after.
            play(next, playlistId: queue?.id)
            return
        }
        let list = queue.flatMap { q in q.videos.contains { $0.id == next.id } ? q.id : nil }
        play(next, playlistId: list)
    }

    // -------------------------------------------------------------- queue --

    /** Plays [video] right after the one playing (or now, if nothing is). */
    func playNextInQueue(_ video: VideoItem) {
        guard self.video != nil else { return play(video) }
        userQueue.removeAll { $0.id == video.id }
        userQueue.insert(video, at: 0)
        model.messages.show("Plays next: \(video.title)")
    }

    /** Puts [video] at the end of the queue (or plays it now, if nothing is playing). */
    func addToQueue(_ video: VideoItem) {
        guard self.video != nil else { return play(video) }
        guard !userQueue.contains(where: { $0.id == video.id }) else {
            model.messages.show("It's in the queue already.")
            return
        }
        userQueue.append(video)
        model.messages.show("Added to the queue (\(userQueue.count)).")
    }

    func removeFromQueue(_ id: String) {
        userQueue.removeAll { $0.id == id }
    }

    func moveInQueue(from source: IndexSet, to destination: Int) {
        userQueue.move(fromOffsets: source, toOffset: destination)
    }

    func clearQueue() {
        userQueue.removeAll()
    }

    // --------------------------------------------------------- sleep timer --

    enum SleepTimer: Equatable {
        case at(Date)
        case endOfVideo
    }

    /** Stops playback after [minutes] (0: at the end of this video; nil: no timer). */
    func setSleepTimer(minutes: Int?) {
        sleepTask?.cancel()
        sleepTask = nil
        guard let minutes else {
            sleepTimer = nil
            return
        }
        if minutes == 0 {
            sleepTimer = .endOfVideo
            return
        }
        let end = Date().addingTimeInterval(TimeInterval(minutes * 60))
        sleepTimer = .at(end)
        sleepTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(minutes) * 60 * 1_000_000_000)
            guard !Task.isCancelled else { return }
            sleepTimer = nil
            pause()
            model.messages.show("Sleep timer: playback stopped.")
        }
    }

    // ------------------------------------------------- end screens and cards --

    private func loadExtras(_ id: String) async {
        guard let result = try? await model.api.watchExtras(id), video?.id == id else { return }
        extras = result
    }

    /** The end-screen tiles on show at this point of the video. */
    var activeEndscreen: [EndscreenElement] {
        guard let extras, !extras.endscreen.isEmpty, duration > 0 else { return [] }
        return extras.endscreen.filter { time >= $0.start && time <= $0.end }
    }

    /** Opens what an end-screen tile or an info card points to. */
    func open(_ target: ExtraTarget) {
        switch target {
        case .video(let id):
            play(VideoItem(id: id, title: ""))
        case .playlist(let id, let first):
            if let first {
                play(VideoItem(id: first, title: ""), playlistId: id)
            } else {
                minimize()
                model.open(.playlist(id))
            }
        case .channel(let id):
            minimize()
            model.openChannel(id)
        case .link(let url):
            // A web page, never another app's own kind of link.
            guard ["https", "http"].contains(url.scheme?.lowercased() ?? "") else { return }
            UIApplication.shared.open(url)
        }
    }

    private func checkCards(at seconds: Double) {
        guard let cards = extras?.cards, !cards.isEmpty else { return }
        for card in cards where !shownCards.contains(card.id) && seconds >= card.start && seconds < card.start + 2 {
            shownCards.insert(card.id)
            withAnimation(.easeOut(duration: 0.25)) { cardTeaser = card }
            teaserTask?.cancel()
            teaserTask = Task {
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(.easeIn(duration: 0.25)) { cardTeaser = nil }
            }
        }
    }

    func dismissCardTeaser() {
        teaserTask?.cancel()
        cardTeaser = nil
    }

    // -------------------------------------------------------- ambient mode --

    /** Samples the picture now and then for the glow around it, while the page shows it. */
    private func startAmbient(_ item: AVPlayerItem) {
        ambientTask?.cancel()
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        item.add(output)
        videoOutput = output
        ambientTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard let self, !Task.isCancelled else { return }
                self.sampleAmbient()
            }
        }
    }

    private func sampleAmbient() {
        guard model.settings.settings.ambientMode, presentation == .expanded, !fullscreen, isPlaying,
              let output = videoOutput, let item = player.currentItem, item.outputs.contains(output) else { return }
        let now = item.currentTime()
        guard output.hasNewPixelBuffer(forItemTime: now),
              let buffer = output.copyPixelBuffer(forItemTime: now, itemTimeForDisplay: nil) else { return }
        let image = CIImage(cvPixelBuffer: buffer)
        let extent = image.extent
        let top = CGRect(x: extent.minX, y: extent.midY, width: extent.width, height: extent.height / 2)
        let bottom = CGRect(x: extent.minX, y: extent.minY, width: extent.width, height: extent.height / 2)
        // Core Image's y goes up: the top half of the picture is the upper rectangle.
        let colors = [top, bottom].compactMap { averageColor(image, in: $0) }
        guard colors.count == 2 else { return }
        withAnimation(.easeInOut(duration: 1.2)) { ambient = colors }
    }

    private func averageColor(_ image: CIImage, in rect: CGRect) -> Color? {
        guard let filter = CIFilter(name: "CIAreaAverage", parameters: [kCIInputImageKey: image, kCIInputExtentKey: CIVector(cgRect: rect)]),
              let output = filter.outputImage else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        ciContext.render(output, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
        return Color(red: Double(pixel[0]) / 255, green: Double(pixel[1]) / 255, blue: Double(pixel[2]) / 255)
    }

    func playPrevious() {
        if time > 5 {
            seek(to: 0)
            return
        }
        guard let previous = previousVideo else {
            seek(to: 0)
            return
        }
        let list = queue.flatMap { q in q.videos.contains { $0.id == previous.id } ? q.id : nil }
        play(previous, playlistId: list)
    }

    func toggleShuffle() {
        shuffle.toggle()
    }

    private func finished() {
        recordHistory(force: true, completed: true)
        if sleepTimer == .endOfVideo {
            sleepTimer = nil
            ended = true
            showControls(autoHide: false)
            model.messages.show("Sleep timer: playback stopped.")
            return
        }
        if loop {
            seek(to: 0)
            player.play()
            return
        }
        ended = true
        showControls(autoHide: false)
        let continuesPlaylist = !userQueue.isEmpty || (queue != nil && nextVideo.map { n in queue!.videos.contains { $0.id == n.id } } == true)
        guard continuesPlaylist || model.settings.settings.autoplay, nextVideo != nil else { return }
        if continuesPlaylist || pipActive || UIApplication.shared.applicationState != .active {
            playNext()
            return
        }
        upNextCountdown = 5
        countdownTask = Task {
            for left in stride(from: 4, through: 0, by: -1) {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled else { return }
                upNextCountdown = left
            }
            guard !Task.isCancelled else { return }
            upNextCountdown = nil
            playNext()
        }
    }

    func cancelCountdown() {
        countdownTask?.cancel()
        countdownTask = nil
        upNextCountdown = nil
    }

    // ======================================================== presentation ==

    func expand() {
        presentation = .expanded
        showControls()
    }

    func minimize() {
        if fullscreen { exitFullscreen() }
        presentation = .mini
    }

    func close() {
        recordHistory(force: true)
        cancelCountdown()
        loadTask?.cancel()
        detailsTask?.cancel()
        watchdog?.cancel()
        if fullscreen { exitFullscreen() }
        player.pause()
        player.replaceCurrentItem(with: nil)
        presentation = .hidden
        video = nil
        stream = nil
        details = nil
        queue = nil
        queuePlace = nil
        interrupted = false
        error = nil
        loopRange = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private var isPhone: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    /**
     * Full screen: landscape for wide videos, the whole screen in portrait for
     * tall ones. [upright] keeps a wide one upright too, across the screen.
     */
    func enterFullscreen(_ orientation: UIInterfaceOrientationMask = .landscapeRight, upright: Bool = false) {
        guard presentation != .hidden else { return }
        presentation = .expanded
        fullscreen = true
        fullscreenUpright = upright
        deviceTurnedLandscape = UIDevice.current.orientation.isLandscape
        showControls()
        guard isPhone, videoAspect > 1.05, !upright else { return }
        // The pages under the video turn too: their lists remember their places.
        PlaceKeeper.holdAll()
        AppDelegate.lock(orientation)
        Task {
            try? await Task.sleep(nanoseconds: 600_000_000)
            if fullscreen { AppDelegate.allow(.landscape) }
        }
    }

    func exitFullscreen() {
        guard fullscreen else { return }
        fullscreen = false
        fullscreenUpright = false
        zoomToFill = false
        // A brightness swiped in full screen stays only while it lasts.
        ScreenControls.shared.putBack()
        if isPhone { AppDelegate.lock(.portrait) }
        showControls()
    }

    func toggleFullscreen() {
        if fullscreen { exitFullscreen() } else { enterFullscreen() }
    }

    /** Turning the phone on its side opens full screen, and upright again closes it, as in YouTube. */
    private func deviceRotated() {
        guard isPhone, model.settings.settings.rotateToFullscreen, presentation == .expanded else { return }
        let orientation = UIDevice.current.orientation
        if orientation.isLandscape {
            // Turning the phone itself sideways still turns the picture, upright full screen too.
            if !fullscreen || fullscreenUpright, videoAspect > 1.05 {
                enterFullscreen(orientation == .landscapeLeft ? .landscapeRight : .landscapeLeft)
            }
            deviceTurnedLandscape = true
        } else if orientation == .portrait, fullscreen, videoAspect > 1.05, deviceTurnedLandscape {
            exitFullscreen()
        }
    }

    // ------------------------------------------------------------ controls --

    func showControls(autoHide: Bool = true) {
        controlsVisible = true
        scheduleHide(autoHide)
    }

    func toggleControls() {
        if controlsVisible {
            controlsVisible = false
            hideControlsTask?.cancel()
        } else {
            showControls()
        }
    }

    /** Keeps the controls up a while longer, after any touch on them. */
    func touchedControls() {
        scheduleHide(true)
    }

    private func scheduleHide(_ autoHide: Bool, after seconds: Double = 3.5) {
        hideControlsTask?.cancel()
        guard autoHide else { return }
        hideControlsTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled, isPlaying, !ended else { return }
            withAnimation(.easeOut(duration: 0.25)) { controlsVisible = false }
        }
    }

    // ============================================================ observing ==

    private func observePlayer() {
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { [weak self] t in
            MainActor.assumeIsolated { self?.tick(t.seconds) }
        }
        observations.append(player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] player, _ in
            let status = player.timeControlStatus
            let waiting = player.reasonForWaitingToPlay
            DispatchQueue.main.async {
                guard let self else { return }
                let playing = status == .playing
                let wasRolling = self.rolling
                self.rolling = playing
                if self.isPlaying, status == .paused { self.stoppedAt = Date() }
                self.isPlaying = status != .paused
                NSLog("RETURNLOG status \(status.rawValue) app \(UIApplication.shared.applicationState.rawValue)")
                if self.isPlaying, self.player.timeControlStatus != .paused { self.pausedByHand = false }
                self.buffering = status == .waitingToPlayAtSpecifiedRate && waiting != .noItemToPlay
                // The picture has started moving (a new video once it has loaded, or after a
                // pause): the controls fade by themselves. Waiting to load counts as playing
                // for isPlaying, so this goes by the moment it really plays.
                if playing, !wasRolling { self.scheduleHide(true, after: self.firstRoll ? 2.5 : 3.5) }
                if playing, self.firstRoll { self.log("\(self.video?.id ?? "-"): playing after \(PlaybackLog.ms(since: self.openedAt))") }
                if playing { self.firstRoll = false }
                if !self.isPlaying { self.showControls(autoHide: false) }
                self.updateNowPlaying()
            }
        })
        observations.append(player.observe(\.isExternalPlaybackActive, options: [.new]) { [weak self] player, _ in
            let external = player.isExternalPlaybackActive
            DispatchQueue.main.async { self?.externalPlaybackChanged(external) }
        })
    }

    /**
     * AirPlay sends the TV the stream's link, and a TV can't open KTube's
     * reordered playlist: the video goes on from where it was with YouTube's own.
     */
    private func externalPlaybackChanged(_ external: Bool) {
        let item = player.currentItem
        guard external, source != .plainHLS, HLSRewriter.isRewritten(item) || FilesPlayback.isFiles(item),
              let video, let stream, stream.hlsURL != nil else { return }
        source = .plainHLS
        reload(video, at: time, reuse: stream)
    }

    /** Opens the video again from [position], with the source chosen now. */
    private func reload(_ video: VideoItem, at position: Double, reuse: StreamInfo?) {
        loadTask?.cancel()
        watchdog?.cancel()
        waitStart = nil
        loadTask = Task { await load(video, playlistId: queue?.id, startAt: position, reuse: reuse) }
    }

    private func observe(_ item: AVPlayerItem) {
        itemObservations = []
        if let errorLogObserver { NotificationCenter.default.removeObserver(errorLogObserver) }
        errorLogObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.newErrorLogEntryNotification, object: item, queue: .main) { [weak self] _ in
            guard let event = item.errorLog()?.events.last else { return }
            let text = "player: \(event.errorStatusCode) \(event.errorDomain) \(event.errorComment ?? "") (\(PlaybackLog.describe(event.uri)))"
            MainActor.assumeIsolated { self?.log(text) }
        }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.finished() }
        }
        if let stallObserver { NotificationCenter.default.removeObserver(stallObserver) }
        stallObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.playbackStalledNotification, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stalled(item) }
        }
        if let accessLogObserver { NotificationCenter.default.removeObserver(accessLogObserver) }
        accessLogObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.newAccessLogEntryNotification, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.switched(item) }
        }
        itemObservations.append(item.observe(\.status, options: [.new]) { [weak self] item, _ in
            let status = item.status
            let message = item.error?.localizedDescription
            DispatchQueue.main.async {
                guard let self, self.player.currentItem === item else { return }
                if status == .readyToPlay {
                    let seconds = item.duration.seconds
                    if seconds.isFinite, seconds > 0 { self.duration = seconds }
                    Task { await self.loadAudioChoices(item) }
                } else if status == .failed {
                    self.itemFailed(message)
                }
            }
        })
        itemObservations.append(item.observe(\.presentationSize, options: [.new]) { [weak self] item, _ in
            let size = item.presentationSize
            DispatchQueue.main.async {
                guard let self, size.width > 0, size.height > 0 else { return }
                self.videoAspect = size.width / size.height
                guard self.player.currentItem === item, !self.playingOffline else { return }
                // A change of size on screen, for the playback log.
                let side = Int(min(size.width, size.height).rounded())
                if side != self.playingSide {
                    let what = self.playingSide == 0 ? "showing" : (side > self.playingSide ? "up to" : "down to")
                    self.log("\(self.video?.id ?? "-"): \(what) \(side)p at \(Format.clock(self.time)) (\(NetworkSpeed.text(self.measuredSpeed)), \(Self.seconds(self.loadedAhead(item))) loaded ahead)")
                    self.playingSide = side
                }
            }
        })
    }

    // ------------------------------------------------------- steady sizes --

    /** How many seconds are loaded from where it plays on. */
    private func loadedAhead(_ item: AVPlayerItem) -> Double {
        let now = item.currentTime().seconds
        guard now.isFinite else { return 0 }
        let range = item.loadedTimeRanges.map(\.timeRangeValue).first {
            $0.start.seconds - 0.5 <= now && now <= ($0.start + $0.duration).seconds
        }
        return range.map { max(0, ($0.start + $0.duration).seconds - now) } ?? 0
    }

    private static func seconds(_ value: Double) -> String {
        String(format: "%.1f s", value)
    }

    /**
     * How much to keep loaded ahead once it plays: a minute on Wi-Fi, less
     * on mobile data. Not more, so a sharper size (full screen) isn't
     * long behind what's already loaded.
     */
    private var aheadTarget: TimeInterval { model.metered ? 40 : 60 }

    /** The player stopped to load: noted, so Auto doesn't step up again soon. */
    private func stalled(_ item: AVPlayerItem) {
        guard player.currentItem === item else { return }
        lastStall = Date()
        log("\(video?.id ?? "-"): stopped to load at \(Format.clock(time)) (\(NetworkSpeed.text(measuredSpeed)), \(Self.seconds(loadedAhead(item))) loaded ahead)")
        // Through the loader the player doesn't go down by itself (see stepDown).
        if quality == .auto, FilesPlayback.isServed(item), Date().timeIntervalSince(ceilingChanged) >= 5, !firstRoll {
            lowerCeiling(item, why: "it stopped to load")
        }
    }

    /**
     * The player began a new stretch in its access log, as it does when it
     * changes size. When it went down by itself for want of speed, once past
     * its first half minute, the most Auto may go up to comes down with it:
     * going back up waits for stepUp, so it doesn't go up and down every few
     * seconds.
     */
    private func switched(_ item: AVPlayerItem) {
        guard player.currentItem === item, Date() >= settled, ladder.indices.contains(ceiling),
              let indicated = item.accessLog()?.events.last?.indicatedBitrate, indicated > 0,
              let index = ladder.lastIndex(where: { Double($0.peak) <= indicated + 1000 }), index < ceiling else { return }
        // Only a move down for the network's sake: little loaded, or it just
        // stopped. The player also picks a smaller size for a small picture
        // (the page, not full screen), which mustn't hold it down later.
        guard loadedAhead(item) < 15 || Date().timeIntervalSince(lastStall) < 10 else { return }
        ceiling = index
        ceilingChanged = Date()
        item.preferredPeakBitRate = Double(ladder[index].peak) + 1000
    }

    /**
     * Every second while it plays: the speed the player measures (now and
     * then kept for the next video), and on Auto one size up, once it has
     * been playing at this size for a while, nothing stopped lately, plenty
     * is loaded ahead and the speed carries the next size easily.
     */
    private func monitor(_ item: AVPlayerItem) {
        guard !playingOffline, !player.isExternalPlaybackActive else { return }
        if FilesPlayback.isServed(item) {
            // The player only sees the phone serving it: the loader measures the network.
            if let speed = FilesPlayback.shared.loaderSpeed {
                measuredSpeed = speed
                if Date().timeIntervalSince(speedNoted) >= 10 {
                    speedNoted = Date()
                    NetworkSpeed.shared.note(speed, metered: model.metered)
                }
            }
        } else if let measured = NetworkSpeed.measured(item, after: measuredUpTo) {
            measuredUpTo = (measured.events, measured.bytes)
            measuredSpeed = measured.speed
            if Date().timeIntervalSince(speedNoted) >= 10 {
                speedNoted = Date()
                NetworkSpeed.shared.note(measured.speed, metered: model.metered)
            }
        }
        if rolling, item.preferredForwardBufferDuration == 0 {
            // Only once it plays, so the start isn't kept waiting for it.
            item.preferredForwardBufferDuration = aheadTarget
        }
        stepUp(item)
        stepDown(item)
    }

    /**
     * Through KTube's loader the player sees a phone that serves it in no
     * time, so it never goes down by itself until nothing is left: on Auto,
     * one size down when the speed the loader measures can't carry this
     * size and less than 20 seconds are loaded ahead.
     */
    private func stepDown(_ item: AVPlayerItem) {
        guard quality == .auto, FilesPlayback.isServed(item), ladder.indices.contains(ceiling), ceiling > 0 else { return }
        let now = Date()
        guard now.timeIntervalSince(ceilingChanged) >= 10, let speed = measuredSpeed else { return }
        let ahead = loadedAhead(item)
        guard ahead < 20, !DashHLS.carries(speed, ladder[ceiling]) else { return }
        lowerCeiling(item, why: "\(NetworkSpeed.text(speed)), \(Self.seconds(ahead)) loaded ahead")
    }

    private func lowerCeiling(_ item: AVPlayerItem, why: String) {
        guard ceiling > 0, ladder.indices.contains(ceiling - 1) else { return }
        ceiling -= 1
        ceilingChanged = Date()
        item.preferredPeakBitRate = Double(ladder[ceiling].peak) + 1000
        log("\(video?.id ?? "-"): no higher than \(ladder[ceiling].side)p for now (\(why))")
    }

    private func stepUp(_ item: AVPlayerItem) {
        guard rolling, quality == .auto, ladder.indices.contains(ceiling + 1) else { return }
        let now = Date()
        guard now.timeIntervalSince(ceilingChanged) >= 12, now.timeIntervalSince(lastStall) >= 30 else { return }
        let ahead = loadedAhead(item)
        guard ahead >= 20, let speed = measuredSpeed ?? NetworkSpeed.shared.estimate(metered: model.metered) else { return }
        let next = ladder[ceiling + 1]
        guard DashHLS.carriesEasily(speed, next) else { return }
        ceiling += 1
        ceilingChanged = now
        item.preferredPeakBitRate = Double(next.peak) + 1000
        log("\(video?.id ?? "-"): may go up to \(next.side)p (\(NetworkSpeed.text(speed)), \(Self.seconds(ahead)) loaded ahead)")
    }

    private func loadAudioChoices(_ item: AVPlayerItem) async {
        let result = await AudioTracks.load(item)
        guard player.currentItem === item else { return }
        audioChoices = result?.choices ?? []
        audioChoice = result?.selected
    }

    /** Plays a dubbed video in another of its languages. */
    func selectAudio(_ id: String) {
        guard let item = player.currentItem else { return }
        audioChoice = id
        Task { await AudioTracks.select(id, in: item) }
    }

    private func itemFailed(_ message: String?) {
        let detail = (player.currentItem?.error as NSError?).map { "\($0.domain) \($0.code)" } ?? ""
        log("\(video?.id ?? "-"): failed: \(message ?? "-") \(detail)")
        recover(message, stalled: false)
    }

    /**
     * The video failed or stopped loading: go on from where it was with
     * fresh links if they've expired, else with the next source, else with
     * fresh links once; after that, say so (with Try Again).
     */
    private func recover(_ message: String?, stalled: Bool) {
        guard let video, !playingOffline else {
            error = message ?? "The video stopped loading."
            return
        }
        if stalled {
            stalls += 1
            lastStall = Date()
        }
        // A jump that didn't load carries on at the jump, not where it was.
        let position = seekTarget ?? time
        let expired = (stream?.expiresAt ?? .distantFuture) < Date().addingTimeInterval(60)
        // Through KTube's loader first; if that fails, the same files straight
        // from YouTube, before YouTube's HLS (where the stalls in December's logs were).
        if !expired, let stream, source == .files, !filesDirect, FilesPlayback.isServed(player.currentItem) {
            filesDirect = true
            log("\(video.id): opening again at \(Format.clock(position)) from the files straight from YouTube")
            reload(video, at: position, reuse: stream)
            return
        }
        if !expired, let stream, let next = source.next(hasHLS: stream.hlsURL != nil) {
            log("\(video.id): opening again at \(Format.clock(position)) from \(next == .hls ? "YouTube's HLS" : "YouTube's HLS as it is")")
            source = next
            reload(video, at: position, reuse: stream)
            return
        }
        // Stream links expire after a few hours, and another answer may come from another client.
        if !retried {
            retried = true
            source = .files
            log("\(video.id): opening again at \(Format.clock(position)) with fresh links")
            loadTask?.cancel()
            watchdog?.cancel()
            waitStart = nil
            loadTask = Task {
                await model.api.distrustStreams()
                await load(video, playlistId: queue?.id, startAt: position)
            }
            return
        }
        watchdog?.cancel()
        player.pause()
        error = stalled ? "The video isn't loading. Check the connection, then try again." : (message ?? "The video stopped loading.")
        log("\(video.id): gave up: \(error ?? "-")")
    }

    /**
     * A jump outside the loaded part brought nothing in 6 seconds. YouTube's
     * servers sometimes hold back a part far from what was fetched with the
     * same links: fresh links, from the jump, once; after that as any stall.
     */
    private func jumpStuck() {
        guard let video, let target = seekTarget else { return }
        if !seekRefreshed {
            seekRefreshed = true
            log("\(video.id): the jump to \(Format.clock(target)) brought nothing in 6 s; fresh links")
            loadTask?.cancel()
            watchdog?.cancel()
            waitStart = nil
            loadTask = Task {
                await model.api.distrustStreams()
                await load(video, playlistId: queue?.id, startAt: target)
            }
            return
        }
        log("\(video.id): the jump to \(Format.clock(target)) still brought nothing")
        recover(nil, stalled: true)
    }

    // ------------------------------------------------------------ the log --

    /** A line in the playback log (Settings → About KTube); repeats are left out. */
    private func log(_ text: String) {
        guard text != lastLogged else { return }
        lastLogged = text
        PlaybackLog.shared.add(text)
    }

    // ------------------------------------------------------------ watchdog --

    /** Every second while [item] is the player's: notices when it waits and nothing arrives. */
    private func startWatchdog(_ item: AVPlayerItem) {
        watchdog?.cancel()
        waitStart = nil
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self, !Task.isCancelled, self.player.currentItem === item else { return }
                self.checkWaiting(item)
                self.monitor(item)
            }
        }
    }

    /**
     * Waiting to play (at the start, or after a jump) with nothing more
     * loaded for 10 seconds counts as stuck: AVPlayer would wait for ever.
     * A slow network that brings something in keeps waiting.
     */
    private func checkWaiting(_ item: AVPlayerItem) {
        let waiting = player.timeControlStatus == .waitingToPlayAtSpecifiedRate && player.reasonForWaitingToPlay != .noItemToPlay
        // On AirPlay the TV loads the video itself: nothing to judge here.
        guard waiting, error == nil, !playingOffline, !player.isExternalPlaybackActive, item.status != .failed else {
            waitStart = nil
            return
        }
        let loaded = item.loadedTimeRanges.reduce(0.0) { $0 + $1.timeRangeValue.duration.seconds }
        let now = Date()
        guard let since = waitStart, let progress = waitProgress else {
            waitStart = now
            waitProgress = now
            waitLoaded = loaded
            return
        }
        if loaded > waitLoaded + 0.2 {
            waitLoaded = loaded
            waitProgress = now
        }
        // At the start or after a jump the player waits until it thinks it can
        // go on without stopping; with a good few seconds there, it can.
        let ahead = loadedAhead(item)
        if firstRoll || seekTarget != nil, now.timeIntervalSince(since) >= 2.5, ahead >= 6 {
            log("\(video?.id ?? "-"): starting with \(Self.seconds(ahead)) loaded after waiting \(Self.seconds(now.timeIntervalSince(since)))")
            waitStart = nil
            player.playImmediately(atRate: Float(boosted ? 2 : speed))
            return
        }
        // A jump out of what was loaded, with nothing new for 6 s.
        if seekTarget != nil, seekOutside, now.timeIntervalSince(progress) >= 6, now.timeIntervalSince(seekStarted) >= 6 {
            waitStart = nil
            seekOutside = false
            jumpStuck()
            return
        }
        // Nothing new for 10 s, or a minute of waiting however it goes.
        if now.timeIntervalSince(progress) >= 10 || now.timeIntervalSince(since) >= 60 {
            waitStart = nil
            log("\(video?.id ?? "-"): waited \(Int(now.timeIntervalSince(since))) s at \(Format.clock(seekTarget ?? time)) with nothing new (\(String(format: "%.1f", loaded)) s loaded)")
            recover(nil, stalled: true)
        }
    }

    private func tick(_ seconds: Double) {
        guard seconds.isFinite, player.currentItem != nil else { return }
        if let target = seekTarget {
            if abs(seconds - target) < 2, player.timeControlStatus == .playing {
                if seekOutside || seekRefreshed || stalls > 0 {
                    log("\(video?.id ?? "-"): playing at \(Format.clock(target)) \(PlaybackLog.ms(since: seekStarted)) after the jump")
                }
                seekTarget = nil
                seekOutside = false
            } else if abs(seconds - target) >= 2 {
                // Still on its way: the bar stays at the jump (for 20 s at most).
                if Date().timeIntervalSince(seekStarted) < 20 { return }
                seekTarget = nil
            }
        }
        if !(player.currentItem?.seekableTimeRanges.isEmpty ?? true) || seconds > 0 {
            time = seconds
        }
        if let range = player.currentItem?.loadedTimeRanges.last?.timeRangeValue {
            buffered = (range.start + range.duration).seconds
        }
        if let loopRange, seconds >= loopRange.upperBound || seconds < loopRange.lowerBound - 1 {
            seek(to: loopRange.lowerBound)
        }
        skipSponsors(at: seconds)
        checkCards(at: seconds)
        if !cues.isEmpty {
            let next = WebVTT.cue(in: cues, at: seconds)
            if next != cue { cue = next }
        }
        recordHistory()
    }

    private func skipSponsors(at seconds: Double) {
        guard loopRange == nil, !segments.isEmpty else { return }
        for segment in segments where seconds >= segment.start && seconds < segment.end - 0.5 && !skipped.contains(segment.uuid) {
            skipped.insert(segment.uuid)
            seek(to: segment.end)
            if model.settings.settings.sponsorNotify {
                model.messages.show("Skipped \(segment.category.label.lowercased())")
            }
            break
        }
    }

    /** Undo the last skip: back to where the segment starts. */
    func unskip(_ segment: SponsorSegment) {
        seek(to: segment.start)
    }

    private func recordHistory(force: Bool = false, completed: Bool = false) {
        guard let video, !video.title.isEmpty || stream != nil else { return }
        let position = completed ? duration : time
        guard force || abs(position - lastRecorded) >= 10 else { return }
        guard position > 1 || completed else { return }
        lastRecorded = position
        var entry = video
        if entry.thumbnail == nil { entry.thumbnail = Thumbnails.video(entry.id) }
        model.library.recordWatch(entry, position: position, duration: duration)
        if !video.isLive {
            model.youtubeHistory.update(videoId: video.id, position: position, leaving: force)
        }
    }

    private func observeApp() {
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.enteredBackground() }
        }
        center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.enteringForeground() }
        }
        center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.becameActive() }
        }
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        center.addObserver(forName: UIDevice.orientationDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.deviceRotated() }
        }
        center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            let options = AVAudioSession.InterruptionOptions(rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            MainActor.assumeIsolated { self?.interruption(type, goOn: options.contains(.shouldResume)) }
        }
    }

    /** A call or another app's sound: what was playing goes on after it, what was paused stays paused. */
    private func interruption(_ type: AVAudioSession.InterruptionType, goOn: Bool) {
        if type == .began {
            // iOS may have stopped the player already, just before saying so.
            interrupted = video != nil && !ended && !pausedByHand && (isPlaying || Date().timeIntervalSince(stoppedAt) < 2)
            return
        }
        guard interrupted else { return }
        interrupted = false
        guard goOn, UIApplication.shared.applicationState != .background || pipActive || model.settings.settings.backgroundPlay else { return }
        resume()
    }

    private func enteredBackground() {
        NSLog("RETURNLOG background pip \(pipActive) \(presentation) status \(player.timeControlStatus.rawValue)")
        recordHistory(force: true)
        guard video != nil, !pipActive else { return }
        guard model.settings.settings.backgroundPlay else {
            player.pause()
            return
        }
        let wasPlaying = player.timeControlStatus != .paused
        // Picture in Picture may be starting on its own; give it a moment. If it
        // didn't, keep the sound going: a player with no picture to draw isn't
        // paused by iOS.
        Task {
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !pipActive, pip?.isPictureInPictureActive != true,
                  UIApplication.shared.applicationState == .background else { return }
            layer?.player = nil
            if wasPlaying { player.play() }
        }
    }

    private func enteringForeground() {
        layer?.player = player
        openOnVideo()
    }

    /**
     * Back in KTube while a video plays: its page, so a tap on the video on the
     * Lock Screen or in the Dynamic Island lands there. iOS opens the app for
     * such a tap but doesn't say so, hence on every return. What was opened on
     * top (a sheet, a Short, the page of a link that just came in) stays, and
     * so does Picture in Picture that was started by hand.
     */
    private func openOnVideo() {
        NSLog("RETURNLOG back pip \(pipActive) really \(pip?.isPictureInPictureActive ?? false) \(presentation) status \(player.timeControlStatus.rawValue)")
        guard model.settings.settings.playerOnReturn, presentation == .mini, player.timeControlStatus != .paused,
              !(pipActive && pipByHand), model.ui.shortsViewer == nil, Date().timeIntervalSince(model.linkOpened) > 3
        else { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard scenes.flatMap(\.windows).allSatisfy({ $0.rootViewController?.presentedViewController == nil }) else { return }
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { expand() }
        pipComesBack = pipActive
    }

    private func becameActive() {
        NSLog("RETURNLOG active comes back \(pipComesBack) really \(pip?.isPictureInPictureActive ?? false)")
        guard pipComesBack else { return }
        pipComesBack = false
        if let pip, pip.isPictureInPictureActive { pip.stopPictureInPicture() }
    }

    // =================================================== picture in picture ==

    /** The view the picture is drawn in, which Picture in Picture takes over. */
    func attach(_ newLayer: AVPlayerLayer) {
        NSLog("RETURNLOG attach new \(layer !== newLayer) pip \(pipActive)")
        guard layer !== newLayer else { return }
        layer = newLayer
        newLayer.player = player
        newLayer.videoGravity = zoomToFill ? .resizeAspectFill : .resizeAspect
        guard AVPictureInPictureController.isPictureInPictureSupported(),
              let controller = AVPictureInPictureController(playerLayer: newLayer) else { return }
        controller.delegate = pipDelegate
        controller.canStartPictureInPictureAutomaticallyFromInline = model.settings.settings.autoPiP
        pip = controller
    }

    var canPiP: Bool { pip?.isPictureInPicturePossible ?? false }

    func togglePiP() {
        guard let pip else { return }
        if pip.isPictureInPictureActive {
            pip.stopPictureInPicture()
        } else {
            pipByHand = true
            pip.startPictureInPicture()
        }
    }

    func updatePiPSetting() {
        pip?.canStartPictureInPictureAutomaticallyFromInline = model.settings.settings.autoPiP
    }

    fileprivate func pipChanged(_ active: Bool) {
        NSLog("RETURNLOG pipChanged \(active) was \(pipActive) \(presentation) status \(player.timeControlStatus.rawValue) app \(UIApplication.shared.applicationState.rawValue)")
        pipActive = active
        if !active { pipByHand = false }
        if ProcessInfo.processInfo.environment["PIP_WHEN"] == "did" { return }
        if active, presentation == .expanded, !fullscreen { presentation = .mini }
    }

    fileprivate func pipStarted() {
        NSLog("RETURNLOG started: \(presentation) app \(UIApplication.shared.applicationState.rawValue)")
        if ProcessInfo.processInfo.environment["PIP_WHEN"] == "did", pipActive, presentation == .expanded, !fullscreen { presentation = .mini }
    }

    fileprivate func restoreFromPiP() {
        presentation = .expanded
    }

    // ========================================================== lock screen ==

    private func setUpRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.resume() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.pause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.togglePlay() }
            return .success
        }
        center.skipForwardCommand.preferredIntervals = [10]
        center.skipForwardCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.seek(by: 10) }
            return .success
        }
        center.skipBackwardCommand.preferredIntervals = [10]
        center.skipBackwardCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.seek(by: -10) }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            MainActor.assumeIsolated { self?.seek(to: event.positionTime) }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.playNext() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.playPrevious() }
            return .success
        }
    }

    private func updateNowPlaying() {
        guard let video else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: video.title,
            MPMediaItemPropertyArtist: video.channelName ?? "",
            MPNowPlayingInfoPropertyElapsedPlaybackTime: time,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? (boosted ? 2 : speed) : 0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: speed,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
        ]
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        if video.isLive { info[MPNowPlayingInfoPropertyIsLiveStream] = true }
        if let nowPlayingArtwork { info[MPMediaItemPropertyArtwork] = nowPlayingArtwork }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
        NowPlayingLink.claim()
    }

    private func loadArtwork() {
        guard let video else { return }
        let id = video.id
        Task {
            let url = Thumbnails.video(id, quality: "mqdefault")
            guard let image = await ImageLoader.shared.image(url, pixelSize: 640), self.video?.id == id else { return }
            nowPlayingArtwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
            updateNowPlaying()
        }
    }
}

enum PlayerError: LocalizedError {
    case unplayable(String)

    var errorDescription: String? {
        switch self {
        case .unplayable(let reason): return reason
        }
    }
}

/** Picture in Picture reports here; a plain object, so the model can stay observable. */
private final class PiPDelegate: NSObject, AVPictureInPictureControllerDelegate {
    weak var owner: PlayerModel?

    func pictureInPictureControllerWillStartPictureInPicture(_ controller: AVPictureInPictureController) {
        NSLog("RETURNLOG pip will start")
        Task { @MainActor in owner?.pipChanged(true) }
    }

    func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        NSLog("RETURNLOG pip did start")
        Task { @MainActor in owner?.pipStarted() }
    }
    func pictureInPictureControllerWillStopPictureInPicture(_ controller: AVPictureInPictureController) { NSLog("RETURNLOG pip will stop") }

    func pictureInPictureController(_ controller: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
        NSLog("RETURNLOG pip failed \(error)")
        Task { @MainActor in owner?.pipChanged(false) }
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        NSLog("RETURNLOG pip did stop")
        Task { @MainActor in owner?.pipChanged(false) }
    }

    func pictureInPictureController(_ controller: AVPictureInPictureController, restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        Task { @MainActor in
            owner?.restoreFromPiP()
            completionHandler(true)
        }
    }
}

/** The picture: an AVPlayerLayer, in a view of its own. */
struct PlayerLayerView: UIViewRepresentable {
    let model: PlayerModel

    final class LayerView: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> LayerView {
        let view = LayerView()
        view.backgroundColor = .black
        view.isUserInteractionEnabled = false
        model.attach(view.playerLayer)
        return view
    }

    func updateUIView(_ view: LayerView, context: Context) {
        if UIApplication.shared.applicationState != .background, view.playerLayer.player == nil {
            view.playerLayer.player = model.player
        }
    }
}
