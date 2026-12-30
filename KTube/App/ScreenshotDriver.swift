#if DEBUG
import AVFoundation
import Foundation
import SwiftUI
import UIKit

/**
 * For CI's simulator check only (Debug builds). With KTUBE_SCREEN set in the
 * environment, KTube opens that screen, waits for it to load, and drops a
 * marker file in Documents with what it found, so the script knows when to
 * take the picture and whether playback worked. Release builds leave this out.
 */
@MainActor
enum ScreenshotDriver {
    // A video GitHub's runners may still play: YouTube bot-checks most videos from their addresses.
    // For the published screenshots, KTUBE_VIDEO_QUERY finds a freely licensed one instead.
    static var testVideo = VideoItem(id: "dQw4w9WgXcQ", title: "")

    /** "homescrollold": the pages turn with landscape full screen as before 1.8.5, to compare. */
    static var keepOff = false

    /** Lists' places (their scroll views), by their scrollProbeName. */
    static var places: [String: WeakPlace] = [:]

    final class WeakPlace {
        weak var place: PlaceKeeper?
        init(_ place: PlaceKeeper) { self.place = place }
    }

    static func start() {
        let env = ProcessInfo.processInfo.environment
        guard let screen = env["KTUBE_SCREEN"], !screen.isEmpty else { return }
        keepOff = screen == "homescrollold"
        Task { @MainActor in
            let model = AppModel.shared
            let look: ThemeMode = env["KTUBE_LOOK"] == "light" ? .light : .dark
            if model.settings.settings.theme != look { model.settings.update { $0.theme = look } }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if let query = env["KTUBE_VIDEO_QUERY"], !query.isEmpty, let page = try? await model.api.search(query),
               let video = page.items.lazy.compactMap({ item -> VideoItem? in
                   if case .video(let video) = item, !video.isLive { return video }
                   return nil
               }).first {
                testVideo = video
            }
            var note = "ok"
            switch screen {
            case "home":
                try? await Task.sleep(nanoseconds: 12_000_000_000)
                note = await probe()
            case "search":
                model.ui.select(.search)
                model.submitSearch(env["KTUBE_SEARCH"] ?? "lofi hip hop")
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                try? await Task.sleep(nanoseconds: 10_000_000_000)
            case "whatsnew":
                model.ui.whatsNewOpen = true
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            case "subscriptions":
                model.ui.select(.library)
                model.ui.push(.subscriptions)
                try? await Task.sleep(nanoseconds: 8_000_000_000)
            case "groups":
                // A channel group's own feed, with the groups over it.
                model.ui.select(.library)
                guard let group = await makeGroups() else { note = "no channels found"; break }
                let asked = Date()
                do {
                    let channels = model.channels(in: group)
                    let entries = try await LocalFeeds.uploads(channels, detailed: true)
                    note = "group=\(group.name) channels=\(channels.count) videos=\(entries.count) from=\(Set(entries.compactMap(\.video.channelId)).count) lengths=\(entries.filter { $0.video.durationText != nil }.count) shorts=\(entries.filter(\.video.isShort).count) took=\(Int(Date().timeIntervalSince(asked) * 1000))ms"
                    for entry in entries.prefix(8) { note += "\n\(entry.video.publishedText ?? "-") | \(entry.video.channelName ?? "-") | \(entry.video.title)" }
                    let light = try await LocalFeeds.uploads(model.subscriptions, days: 60)
                    note += "\nall, light: videos=\(light.count)"
                } catch {
                    note = "error=\(error.localizedDescription)"
                }
                model.ui.push(.channelGroup(group.id))
                try? await Task.sleep(nanoseconds: 6_000_000_000)
            case "groupchannels":
                // The channels list, with the groups over the channels.
                model.ui.select(.library)
                _ = await makeGroups()
                model.ui.push(.localSubscriptions)
                try? await Task.sleep(nanoseconds: 4_000_000_000)
            case "grouplibrary":
                model.ui.select(.library)
                _ = await makeGroups()
                try? await Task.sleep(nanoseconds: 4_000_000_000)
            case "groupedit":
                let group = await makeGroups()
                present(GroupEditor(group: group))
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            case "groupchannel":
                // A channel's page, and the groups it can go in.
                guard let channel = await makeGroups()?.channels.first else { note = "no channels found"; break }
                model.open(.channel(channel.id))
                try? await Task.sleep(nanoseconds: 8_000_000_000)
            case "grouppick":
                guard let channel = await makeGroups()?.channels.first else { note = "no channels found"; break }
                present(ChannelGroupsSheet(channel: channel))
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            case "shorts":
                model.ui.select(.shorts)
                note = await waitForShorts(model.shorts)
            case "shortsclear":
                // Clear screen from the Shorts menu: only the video, the tab bar gone too.
                model.ui.select(.shorts)
                note = await waitForShorts(model.shorts)
                model.shorts.setClearScreen(true)
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            case "likes":
                // The five double-tap like animations of Shorts, each at three moments.
                let gallery = UIHostingController(rootView: LikeAnimationGallery())
                gallery.modalPresentationStyle = .fullScreen
                let root = UIApplication.shared.connectedScenes
                    .compactMap { ($0 as? UIWindowScene)?.keyWindow }
                    .first?.rootViewController
                root?.present(gallery, animated: false)
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            case "shortsviewer":
                // A Short opened from a feed: the viewer, over everything. It starts on
                // the test video, the one this runner is let play, so the Shorts
                // player itself is tried; the feed's Shorts follow it.
                let page = try? await model.api.shorts()
                let first = VideoItem(id: testVideo.id, title: "", isShort: true)
                model.openShorts([first] + (page?.videos.prefix(4) ?? []), start: 0)
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if let viewer = model.viewerShorts {
                    note = "viewer=true " + (await waitForShorts(viewer))
                } else {
                    try? await Task.sleep(nanoseconds: 8_000_000_000)
                    note = "viewer=\(model.ui.shortsViewer != nil)"
                }
            case "homescroll", "homescrollold":
                note = await homeScroll()
            case "library":
                model.ui.select(.library)
                try? await Task.sleep(nanoseconds: 4_000_000_000)
            case "downloads":
                model.ui.select(.downloads)
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            case "downloadrun":
                model.ui.select(.downloads)
                note = await downloadRun()
            case "downloadcut":
                // KTube is gone as soon as some of it is there; "downloadresume" comes next.
                model.ui.select(.downloads)
                clearDownloads()
                model.downloads.download(testVideo, kind: .video, height: 1080)
                note = await waitForDownload(seconds: 60) { $0.progress > 0 } + ", then closed"
                mark(screen, note)
                kill(getpid(), SIGKILL)
            case "downloadresume":
                model.ui.select(.downloads)
                note = "after a restart: \(percent(model.downloads.activeDownload(testVideo.id)?.progress)) at the start, "
                note += await waitForDownload(seconds: 80) { _ in false } + " " + (await checkDownload())
            case "settings":
                model.ui.select(.library)
                model.ui.push(.settings)
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            case "channel":
                model.open(.channel(env["KTUBE_CHANNEL"] ?? testVideo.channelId ?? "UCSMOQeBJ2RAnuFungnQOxLg"))
                try? await Task.sleep(nanoseconds: 10_000_000_000)
            case "livechat":
                // A live stream with its chat under it. The stream may not play from
                // the runner's address; the chat comes through the watch page anyway.
                let page = try? await model.api.search("live news", filter: SearchFilter(live: true))
                let live = (page?.items ?? []).compactMap { item -> VideoItem? in
                    if case .video(let video) = item, video.isLive { return video }
                    return nil
                }
                note = "live=\(live.count) chat=none"
                for video in live.prefix(8) {
                    guard let details = try? await model.api.next(videoId: video.id), let token = details.liveChatToken else { continue }
                    let first = try? await model.api.liveChat(token)
                    note = "live=\(live.count) video=\(video.id) token=\(token.count) messages=\(first?.messages.count ?? -1) modes=\(first?.modes.map(\.title).joined(separator: "/") ?? "-")"
                    model.play(video)
                    break
                }
                try? await Task.sleep(nanoseconds: 20_000_000_000)
            default:
                // The player, in one shape or another.
                model.play(testVideo)
                note = await waitForPlayback()
                let player = model.player
                switch screen {
                case "controls":
                    player.pause()
                    player.showControls(autoHide: false)
                case "chapters":
                    // The test video has no chapters: three made up, to show the skip buttons.
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    player.debugSetChapters([
                        Chapter(title: "Intro", start: 0),
                        Chapter(title: "The chorus everyone knows", start: 20),
                        Chapter(title: "Ending", start: 150),
                    ])
                    player.seek(to: 30)
                    player.pause()
                    player.showControls(autoHide: false)
                    note += " chapter=\(player.currentChapter?.title ?? "-") next=\(player.nextChapter?.title ?? "-")"
                case "playersettings":
                    model.ui.playerSettingsOpen = true
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                case "jump":
                    // A jump far past what has loaded (the test video is 3:33), against YouTube itself.
                    let loaded = player.player.currentItem?.loadedTimeRanges.last.map { Int(($0.timeRangeValue.start + $0.timeRangeValue.duration).seconds) } ?? -1
                    let asked = Date()
                    player.seek(to: 180)
                    var landed = false
                    for _ in 0..<120 {
                        try? await Task.sleep(nanoseconds: 250_000_000)
                        if player.player.timeControlStatus == .playing, player.player.currentTime().seconds > 180.3 { landed = true; break }
                    }
                    let took = Int(Date().timeIntervalSince(asked) * 1000)
                    note += " loadedTo=\(loaded) jump=180 \(landed ? "playing after \(took) ms" : "stuck") at=\(Int(player.player.currentTime().seconds)) bar=\(Int(player.time)) error=\(player.error ?? "-")"
                    player.showControls(autoHide: false)
                case "playbacklog":
                    // Settings → About KTube → Playback log, after this and the earlier screens played.
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    let sheet = UIHostingController(rootView: PlaybackLogSheet())
                    UIApplication.shared.connectedScenes
                        .compactMap { ($0 as? UIWindowScene)?.keyWindow }
                        .first?.rootViewController?.present(sheet, animated: false)
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    note += "\n" + PlaybackLog.shared.report
                case "fullscreen":
                    player.enterFullscreen()
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    player.showControls(autoHide: false)
                case "fullupright":
                    // Pulling the page down: full screen with the phone kept upright.
                    player.enterFullscreen(upright: true)
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    player.showControls(autoHide: false)
                case "mini":
                    player.minimize()
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                case "sametap":
                    note += "\n" + (await sameTap())
                case "comments":
                    model.ui.commentsOpen = true
                    try? await Task.sleep(nanoseconds: 6_000_000_000)
                case "description":
                    model.ui.descriptionOpen = true
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                case "download":
                    model.ui.downloadVideo = player.video
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                case "clip":
                    model.ui.clipOpen = true
                    try? await Task.sleep(nanoseconds: 5_000_000_000)
                default:
                    player.controlsVisible = false
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                }
            }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            mark(screen, note)
        }
    }

    /** Follows a few channels on the phone and sorts them into groups, once. Returns the first group. */
    private static func makeGroups() async -> ChannelGroup? {
        let model = AppModel.shared
        if let group = model.library.groups.first { return group }
        for (name, queries) in [("Films", ["@BlenderOfficial", "@BlenderStudio"]), ("Music", ["Kevin MacLeod", "Scott Buckley"]), ("Space", ["@NASA", "@EuropeanSpaceAgency"])] {
            var group = ChannelGroup(name: name)
            for query in queries {
                let found = try? await model.api.search(query, filter: SearchFilter(kind: .channel)).items.compactMap { item -> ChannelItem? in
                    if case .channel(let channel) = item { return channel }
                    return nil
                }
                // By its handle: other channels go by the same name.
                guard let channel = found?.first(where: { $0.handle == query }) ?? found?.first else { continue }
                if !model.library.isSubscribed(channel.id) { model.library.toggleSubscription(channel) }
                group.set(channel, true)
            }
            if !group.channels.isEmpty { model.library.saveGroup(group) }
        }
        return model.library.groups.first
    }

    private static func percent(_ value: Double?) -> String { value.map { "\(Int($0 * 100))%" } ?? "not there" }

    private static func clearDownloads() {
        let downloads = AppModel.shared.downloads
        downloads.cancelAll()
        downloads.deleteAll()
    }

    /** Until the test video is downloaded, its download failed, or [enough] says so. */
    private static func waitForDownload(seconds: Double, until enough: (ActiveDownload) -> Bool) async -> String {
        let downloads = AppModel.shared.downloads
        let began = Date()
        var last: Double?
        while Date().timeIntervalSince(began) < seconds {
            if downloads.isDownloaded(testVideo.id) { return "done after \(Int(Date().timeIntervalSince(began))) s" }
            if let job = downloads.activeDownload(testVideo.id) {
                if case .failed(let why) = job.state { return "failed: \(why)" }
                last = job.progress
                if enough(job) { return percent(last) }
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return "not done, at \(percent(last))"
    }

    /** Whether the downloaded file is a whole video. */
    private static func checkDownload() async -> String {
        let downloads = AppModel.shared.downloads
        guard let record = downloads.localVideo(testVideo.id) else { return "file=none" }
        let asset = AVURLAsset(url: downloads.fileURL(record))
        let playable = (try? await asset.load(.isPlayable)) ?? false
        let seconds = (try? await asset.load(.duration).seconds) ?? 0
        let tracks = (try? await asset.load(.tracks).count) ?? 0
        let left = (try? FileManager.default.contentsOfDirectory(atPath: DownloadManager.unfinished.path)) ?? []
        return "file=\(record.bytes / 1_000_000) MB playable=\(playable) seconds=\(Int(seconds)) of \(Int(record.duration)) tracks=\(tracks) leftovers=\(left.filter { $0 != "list.json" }.count)"
    }

    /** A real download, with KTube told in the middle of it that it's being left, and ten seconds later that it's back. */
    private static func downloadRun() async -> String {
        let model = AppModel.shared
        clearDownloads()
        model.downloads.download(testVideo, kind: .video, height: 1080)
        var note = "left at " + (await waitForDownload(seconds: 40) { $0.progress > 0 })
        NotificationCenter.default.post(name: UIApplication.willResignActiveNotification, object: nil)
        let away = Date()
        note += ", back at " + (await waitForDownload(seconds: 15) { _ in Date().timeIntervalSince(away) > 10 })
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        note += ", " + (await waitForDownload(seconds: 60) { _ in false })
        note += " " + (await checkDownload())
        return note + "\nas before 1.9.1: " + (await mendRun())
    }

    /** The downloaded file made as versions before 1.9.1 did, twice as long as it is, and then mended. */
    private static func mendRun() async -> String {
        let model = AppModel.shared
        guard let record = model.downloads.localVideo(testVideo.id), let stream = try? await model.api.player(testVideo.id) else { return "nothing to try it on" }
        let pair = stream.downloadPair(maxHeight: 360)
        guard let picture = pair.video, let sound = pair.audio else { return "no files" }
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        do {
            try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
            let (video, audio) = (temp.appendingPathComponent("video.mp4"), temp.appendingPathComponent("audio.m4a"))
            try await DownloadManager.fetch(picture, to: video, userAgent: stream.client.userAgent) { _ in }
            try await DownloadManager.fetch(sound, to: audio, userAgent: stream.client.userAgent) { _ in }
            try FileManager.default.removeItem(at: model.downloads.fileURL(record))
            try await MediaMerger.merge(video: video, audio: audio, to: model.downloads.fileURL(record))
            let before = await checkDownload()
            await model.downloads.mendLengths()
            return before + "\nmended: " + (await checkDownload())
        } catch {
            return "\(error)"
        }
    }

    /** A sheet's page over everything. */
    private static func present(_ page: some View) {
        let host = UIHostingController(rootView: page)
        UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }
            .first?.rootViewController?.present(host, animated: false)
    }

    /**
     * Home scrolled down by hand, a video opened, landscape full screen and
     * back, then the mini player: Home should still be where it was.
     */
    private static func homeScroll() async -> String {
        let model = AppModel.shared
        let player = model.player
        var found: (PlaceKeeper, UIScrollView)?
        for _ in 0..<100 {
            if let place = places["home"]?.place, let view = place.scroll, view.contentSize.height > view.bounds.height * 4 {
                found = (place, view)
                break
            }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        guard let found else {
            return "keep=\(!keepOff) home list not found or short: content=\(Int(places["home"]?.place?.scroll?.contentSize.height ?? -1))"
        }
        let scroll = found.1
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        // A swipe at a time, so every row on the way is laid out, as with a finger.
        let target = min(2400, scroll.contentSize.height - scroll.bounds.height - 100)
        var y: CGFloat = 0
        while y < target {
            y = min(target, y + 180)
            scroll.setContentOffset(CGPoint(x: 0, y: y), animated: false)
            try? await Task.sleep(nanoseconds: 70_000_000)
        }
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        let before = scroll.contentOffset.y
        let content = scroll.contentSize.height
        model.play(testVideo)
        try? await Task.sleep(nanoseconds: 3_000_000_000)
        player.enterFullscreen()
        try? await Task.sleep(nanoseconds: 3_000_000_000)
        let wide = scroll.contentOffset.y
        let window = scroll.window?.bounds.size ?? .zero
        let list = scroll.bounds.size
        player.exitFullscreen()
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        player.minimize()
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        let now = places["home"]?.place?.scroll
        let after = now?.contentOffset.y ?? -1
        return [
            "keep=\(!keepOff)",
            "before=\(Int(before))",
            "landscape=\(Int(wide))",
            "window=\(Int(window.width))x\(Int(window.height))",
            "list=\(Int(list.width))x\(Int(list.height))",
            "after=\(Int(after))",
            "content=\(Int(content))->\(Int(now?.contentSize.height ?? -1))",
            "same-list=\(now === scroll)",
            "kept=\(now === scroll && abs(after - before) < 2)",
        ].joined(separator: " ")
    }

    /** The video that plays tapped again from under the mini player: its page opens, and nothing starts over. */
    private static func sameTap() async -> String {
        let model = AppModel.shared
        let player = model.player
        func tap(_ name: String, _ action: () -> Void) async -> String {
            player.minimize()
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            let item = player.player.currentItem
            let before = player.player.currentTime().seconds
            let mini = player.presentation == .mini
            action()
            let kept = item != nil && player.player.currentItem === item && !player.loading
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            let after = player.player.currentTime().seconds
            let goesOn = kept && player.player.currentItem === item && player.isPlaying && after > before && after - before < 6
            return "\(name): mini=\(mini) opened=\(player.presentation == .expanded) kept=\(kept) goes-on=\(goesOn) from=\(String(format: "%.1f", before)) to=\(String(format: "%.1f", after))"
        }
        var lines = [await tap("playing") { model.play(testVideo) }]
        player.pause()
        lines.append(await tap("paused") { model.play(testVideo) })
        lines.append(await tap("in a mix") { model.play(testVideo, playlistId: "RD" + testVideo.id) })
        try? await Task.sleep(nanoseconds: 4_000_000_000)
        lines[2] += " list=\(player.queue?.videos.count ?? 0) next=\(player.nextVideo?.id ?? "-")"
        lines.append(await tap("on Home, from the mix") { model.play(testVideo) } + " list=\(player.queue?.videos.count ?? 0)")
        // As every tap did before 1.9.3, to see that this check notices it.
        lines.append(await tap("started over") { player.play(testVideo) })
        return lines.joined(separator: "\n")
    }

    /** Waits until the test video plays (or fails), and says how it went. */
    private static func waitForPlayback() async -> String {
        let player = AppModel.shared.player
        for _ in 0..<120 {
            if player.error != nil || (player.isPlaying && player.time > 2) { break }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        // Let the details below the video load too.
        try? await Task.sleep(nanoseconds: 3_000_000_000)
        return [
            "playing=\(player.isPlaying)",
            "time=\(Int(player.time))",
            "duration=\(Int(player.duration))",
            "aspect=\(String(format: "%.2f", Double(player.videoAspect)))",
            "hls=\(player.stream?.hlsURL != nil)",
            "rewritten=\(HLSRewriter.isRewritten(player.player.currentItem))",
            "files=\(FilesPlayback.isFiles(player.player.currentItem))",
            "loader=\(FilesPlayback.isServed(player.player.currentItem))",
            "size=\(Int(player.player.currentItem?.presentationSize.width ?? 0))x\(Int(player.player.currentItem?.presentationSize.height ?? 0))",
            "bitrate=\(Int((player.player.currentItem?.accessLog()?.events.last?.indicatedBitrate ?? 0) / 1000))k",
            "client=\(player.stream?.client.name ?? "-")",
            "formats=\(player.stream?.formats.count ?? 0)",
            "related=\(player.details?.related.count ?? -1)",
            "comments=\(player.details?.commentsToken != nil)",
            "sponsor=\(player.segments.count)",
            "endscreen=\(player.extras?.endscreen.count ?? -1)",
            "heatmap=\(player.details?.heatmap.count ?? -1)",
            "ambient=\(player.ambient.count)",
            // Seconds into playback the controls should have faded by themselves.
            "controls=\(player.controlsVisible ? "shown" : "faded")",
            "error=\(player.error ?? "-")",
        ].joined(separator: " ")
    }

    /** Waits for the Shorts tab to play its first Short (or fail), and says how it went. */
    private static func waitForShorts(_ shorts: ShortsModel) async -> String {
        for _ in 0..<80 {
            if let id = shorts.currentId, shorts.ready || shorts.errors[id] != nil { break }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        let id = shorts.currentId ?? "-"
        return [
            "shorts=\(shorts.videos.count)",
            "current=\(id)",
            "ready=\(shorts.ready)",
            "time=\(Int(shorts.time))",
            "prepared=\(shorts.prepared.count)",
            "audio=\(shorts.audioChoices.count)",
            "frames=\(shorts.frames.count)",
            "details=\(shorts.details[id] != nil)",
            "error=\(shorts.errors[id] ?? shorts.feedError ?? "-")",
        ].joined(separator: " ")
    }

    /** Asks YouTube for a few things directly, to show in the CI log. */
    private static func probe() async -> String {
        let api = AppModel.shared.api
        let session = await api.session
        var parts: [String] = ["visitor=\(session.visitorData != nil)"]
        do {
            let results = try await api.search("music")
            parts.append("search=\(results.items.count)")
        } catch {
            parts.append("search-error=\(error.localizedDescription)")
        }
        do {
            let info = try await api.player(testVideo.id)
            parts.append("player=\(info.status) hls=\(info.hlsURL != nil) client=\(info.client.name)")
        } catch {
            parts.append("player-error=\(error.localizedDescription)")
        }
        return parts.joined(separator: " ")
    }

    private static func mark(_ screen: String, _ note: String) {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        try? note.write(to: docs.appendingPathComponent("ktube-ready-\(screen)"), atomically: true, encoding: .utf8)
    }
}

private struct ScrollProbeNameKey: EnvironmentKey {
    static let defaultValue = ""
}

extension EnvironmentValues {
    /** The name a list's ScrollProbe registers under (CI's check only). */
    var scrollProbeName: String {
        get { self[ScrollProbeNameKey.self] }
        set { self[ScrollProbeNameKey.self] = newValue }
    }
}
#endif
