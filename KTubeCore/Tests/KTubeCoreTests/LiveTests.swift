import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import KTubeCore

/**
 * Against YouTube itself: run with KTUBE_LIVE=1. They check that the parsers
 * still understand what YouTube sends today.
 */
final class LiveTests: XCTestCase {
    var api: InnerTube!

    override func setUp() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["KTUBE_LIVE"] == "1", "live tests are off")
        api = InnerTube()
    }

    func testBootstrap() async throws {
        await api.bootstrap()
        let session = await api.session
        print("client version", session.clientVersion, "visitor", session.visitorData?.prefix(12) ?? "-")
        XCTAssertNotNil(session.visitorData)
        XCTAssertTrue(session.clientVersion.hasPrefix("2."))
    }

    func testPlayerOthers() async throws {
        for id in ["aqz-KE-bpKQ", "jNQXAC9IVRw", "9bZkp7q19f0"] {
            do {
                let info = try await api.player(id)
                print("player", id, info.client.name, info.status, info.hlsURL != nil, info.formats.count)
            } catch {
                print("player", id, "failed:", error.localizedDescription)
            }
        }
    }

    func testPlayerManifest() async throws {
        let info = try await api.player("dQw4w9WgXcQ")
        let url = try XCTUnwrap(info.hlsURL)
        let (data, _) = try await URLSession.shared.data(from: url)
        let text = try XCTUnwrap(String(data: data, encoding: .utf8))
        let before = HLSMaster.variants(text)
        let after = HLSMaster.variants(HLSMaster.preferring(text, maxShortSide: 1080))
        print("manifest first before", before.first.map { "\($0.width)x\($0.height) \($0.codecs)" } ?? "-", "after", after.first.map { "\($0.width)x\($0.height) \($0.codecs)" } ?? "-")
        XCTAssertEqual(before.count, after.count)
        XCTAssertEqual(after.first?.shortSide, 1080)
        XCTAssertTrue(after.first?.isH264 ?? false)
    }

    func testReelItemAndSound() async throws {
        let page = try await api.shorts()
        var found = false
        for video in page.videos.prefix(4) {
            let info = try await api.reelItem(video.id)
            print("reel", video.id, info.soundTitle ?? "-", info.soundToken != nil, info.reportParams != nil)
            guard let token = info.soundToken else { continue }
            let sound = try await api.soundShorts(token)
            print("sound", sound.title ?? "-", "|", sound.subtitle ?? "-", sound.videos.count, sound.continuation != nil)
            XCTAssertFalse(sound.videos.isEmpty)
            XCTAssertTrue(sound.videos.allSatisfy(\.isShort))
            found = true
            break
        }
        XCTAssertTrue(found)
    }

    func testWatchExtras() async throws {
        let extras = try await api.watchExtras("dQw4w9WgXcQ")
        print("endscreen", extras.endscreen.map { "\($0.style.rawValue) \($0.title.prefix(20)) \($0.start)-\($0.end)" }, "cards", extras.cards.count)
        XCTAssertFalse(extras.endscreen.isEmpty)
        let details = try await api.next(videoId: "dQw4w9WgXcQ")
        print("heatmap", details.heatmap.count, details.heatmap.prefix(2))
        XCTAssertGreaterThan(details.heatmap.count, 10)
    }

    func testSearchFilters() async throws {
        for filter in [SearchFilter(live: true), SearchFilter(uploadDate: .today), SearchFilter(sort: .uploadDate), SearchFilter(kind: .channel)] {
            do {
                let page = try await api.search("live news", filter: filter)
                print("filter", filter.params ?? "-", page.items.count)
                XCTAssertFalse(page.items.isEmpty)
            } catch {
                print("filter", filter.params ?? "-", "failed", error)
                XCTFail("\(filter.params ?? "-"): \(error)")
            }
        }
    }

    func testLiveChat() async throws {
        let results = try await api.search("live news", filter: SearchFilter(live: true))
        var checked = 0
        for item in results.items.prefix(12) {
            guard case .video(let video) = item, video.isLive else { continue }
            let details = try await api.next(videoId: video.id)
            print("live candidate", video.id, details.liveChatToken != nil, details.liveChatNotice ?? "-")
            guard let token = details.liveChatToken else { continue }
            let page = try await api.liveChat(token)
            print("chat", video.id, page.messages.count, page.messages.prefix(2).map { "\($0.author): \($0.text.prefix(30))" }, page.continuation != nil, page.wait, page.modes.map(\.title))
            XCTAssertNotNil(page.continuation)
            // The other mode (Live chat, everything) answers too.
            if let other = page.modes.first(where: { !$0.selected }) {
                let all = try await api.liveChat(other.token)
                print("chat mode", other.title, all.messages.count, all.continuation != nil)
                XCTAssertNotNil(all.continuation)
            }
            checked += 1
            if checked == 3 { break }
        }
        print("live chats checked", checked)
        XCTAssertGreaterThan(checked, 0)
    }

    func testTVLinkBadCode() async throws {
        do {
            _ = try await TVLink().pair(code: "1234 5678 9012")
            XCTFail("a made-up code paired")
        } catch {
            print("tv link bad code:", error)
            XCTAssertEqual(error as? TVLinkError, .badCode)
        }
    }

    func testPostsAndHashtag() async throws {
        let posts = try await api.channelPosts("UCX6OQ3DkcsbYNE6H8uQQuVA")
        print("posts", posts.posts.count, posts.posts.first.map { "\($0.author): \($0.text.prefix(30)) images \($0.images.count) poll \($0.pollChoices.count)" } ?? "-", posts.continuation != nil)
        XCTAssertFalse(posts.posts.isEmpty)
        if let token = posts.continuation {
            let more = try await api.postsContinuation(token)
            print("more posts", more.posts.count)
            XCTAssertFalse(more.posts.isEmpty)
        }
        let tag = try await api.hashtag("gaming")
        print("hashtag", tag.title ?? "-", tag.subtitle ?? "-", tag.feed.items.count, tag.feed.continuation != nil)
        XCTAssertFalse(tag.feed.items.isEmpty)
    }

    func testRestrictedMode() async throws {
        let open = try await api.search("horror movie trailer")
        await api.setRestrictedMode(true)
        let restricted = try await api.search("horror movie trailer")
        await api.setRestrictedMode(false)
        print("restricted mode", open.items.count, restricted.items.count, Set(open.items.map(\.id)).subtracting(restricted.items.map(\.id)).count, "left out")
        XCTAssertFalse(restricted.items.isEmpty)
    }

    func testShorts() async throws {
        let page = try await api.shorts()
        print("shorts", page.videos.count, page.videos.prefix(3).map(\.id), page.continuation != nil)
        XCTAssertGreaterThan(page.videos.count, 3)
        XCTAssertTrue(page.videos.allSatisfy(\.isShort))
        let token = try XCTUnwrap(page.continuation)
        let more = try await api.shortsContinuation(token)
        print("shorts more", more.videos.count)
        XCTAssertFalse(more.videos.isEmpty)
        let seeded = try await api.shorts(seed: page.videos[1].id)
        XCTAssertEqual(seeded.videos.first?.id, page.videos[1].id)
    }

    func testPlayer() async throws {
        let info = try await api.player("dQw4w9WgXcQ")
        print("player", info.client.name, info.hlsURL != nil, info.formats.count, info.captions.count, info.storyboard?.width ?? 0, info.duration)
        XCTAssertNotNil(info.hlsURL)
        XCTAssertGreaterThan(info.duration, 200)
        XCTAssertFalse(info.captions.isEmpty)
        XCTAssertNotNil(info.storyboard)
        let pair = info.downloadPair(maxHeight: 720)
        print("download pair", pair.video?.itag ?? 0, pair.video?.qualityLabel ?? "", pair.audio?.itag ?? 0)
        XCTAssertEqual(pair.video?.height, 720)
        XCTAssertNotNil(pair.audio)
        print("heights", info.downloadHeights)
    }

    func testNext() async throws {
        let d = try await api.next(videoId: "dQw4w9WgXcQ")
        print("title", d.title, "|", d.viewsText ?? "-", "|", d.shortViewsText ?? "-", "|", d.dateText ?? "-", "|", d.relativeDateText ?? "-", "| likes", d.likesText ?? "-")
        print("channel", d.channel?.title ?? "-", d.channel?.id ?? "-", d.channel?.subscribersText ?? "-", d.channel?.handle ?? "-")
        print("related", d.related.count, d.relatedContinuation != nil, "comments token", d.commentsToken != nil, "chapters", d.chapters.count)
        for item in d.related.prefix(4) { print("  ", item.id, item.video?.title ?? "", "|", item.video?.subtitle ?? "", "|", item.video?.durationText ?? "") }
        XCTAssertFalse(d.title.isEmpty)
        XCTAssertNotNil(d.channel)
        XCTAssertGreaterThan(d.related.count, 5)
        XCTAssertNotNil(d.commentsToken)
        XCTAssertFalse(d.description.isEmpty)
        let comments = try await api.comments(d.commentsToken!)
        print("comments", comments.comments.count, comments.countText ?? "-", comments.sortTokens.map(\.title), comments.continuation != nil)
        for c in comments.comments.prefix(3) { print("  ", c.author, c.likesText ?? "-", c.replyCount, c.isHearted, c.text.prefix(60)) }
        XCTAssertGreaterThan(comments.comments.count, 5)
        if let replies = comments.comments.first(where: { $0.repliesToken != nil })?.repliesToken {
            let r = try await api.comments(replies)
            print("replies", r.comments.count, r.continuation != nil)
            XCTAssertGreaterThan(r.comments.count, 0)
        }
        if let token = d.relatedContinuation {
            let more = try await api.nextContinuation(token)
            print("more related", more.items.count)
            XCTAssertGreaterThan(more.items.count, 3)
        }
        if let token = comments.continuation {
            let more = try await api.comments(token)
            print("more comments", more.comments.count)
            XCTAssertGreaterThan(more.comments.count, 3)
        }
    }

    func testChapters() async throws {
        // A video with chapters in its description.
        let d = try await api.next(videoId: "rfscVS0vtbw")
        print("chapters", d.chapters.count, d.chapters.prefix(3).map { "\($0.start) \($0.title)" })
        XCTAssertGreaterThan(d.chapters.count, 3)
    }

    func testSearch() async throws {
        let page = try await api.search("lofi hip hop")
        print("search", page.items.count, page.continuation != nil)
        for item in page.items.prefix(8) {
            switch item {
            case .video(let v): print("  video", v.id, v.title.prefix(40), "|", v.subtitle, "|", v.durationText ?? "-", v.isLive ? "LIVE" : "", v.channelAvatar != nil)
            case .short(let v): print("  short", v.id, v.title.prefix(40), v.viewsText ?? "")
            case .channel(let c): print("  channel", c.id, c.title, c.handle ?? "", c.subscribersText ?? "")
            case .playlist(let p): print("  playlist", p.id, p.title, p.videoCountText ?? "")
            }
        }
        XCTAssertGreaterThan(page.videos.count, 5)
        let more = try await api.searchContinuation(page.continuation!)
        print("search more", more.items.count)
        XCTAssertGreaterThan(more.items.count, 5)
        let channels = try await api.search("rick astley", filter: SearchFilter(kind: .channel))
        print("channel search", channels.items.prefix(3).map(\.id))
        if case .channel(let c) = channels.items.first { print("  ", c.title, c.handle ?? "-", c.subscribersText ?? "-") } else { XCTFail("no channel") }
        let playlists = try await api.search("lofi", filter: SearchFilter(kind: .playlist))
        print("playlist search", playlists.items.prefix(3).map(\.id))
        XCTAssertNotNil(playlists.items.first { if case .playlist = $0 { return true } else { return false } })
        let suggestions = try await api.suggestions("never gonna")
        print("suggestions", suggestions.prefix(4))
        XCTAssertFalse(suggestions.isEmpty)
    }

    func testChannel() async throws {
        let page = try await api.channel("UCuAXFkgsw1L7xaCfnd5JJOw")
        print("channel", page.channel.title, page.channel.handle ?? "-", page.channel.subscribersText ?? "-", page.channel.videoCountText ?? "-", page.banner != nil, page.channel.avatar != nil)
        print("tabs", page.tabs.map { "\($0.title)\($0.selected ? "*" : "")" })
        print("videos", page.feed.items.count, page.feed.continuation != nil, page.feed.videos.first?.subtitle ?? "-")
        XCTAssertGreaterThan(page.feed.videos.count, 10)
        XCTAssertFalse(page.tabs.isEmpty)
        if let shorts = page.tabs.first(where: { $0.title == "Shorts" }) {
            let s = try await api.channel(shorts.browseId, params: shorts.params)
            print("shorts tab", s.feed.items.count, s.feed.items.first.map { "\($0)".prefix(80) } ?? "-")
        }
        if let lists = page.tabs.first(where: { $0.title == "Playlists" }) {
            let s = try await api.channel(lists.browseId, params: lists.params)
            print("playlists tab", s.feed.items.count, s.feed.items.first.map { "\($0)".prefix(120) } ?? "-")
        }
        if let token = page.feed.continuation {
            let more = try await api.browseContinuation(token)
            print("more videos", more.items.count)
            XCTAssertGreaterThan(more.items.count, 5)
        }
    }

    func testPlaylist() async throws {
        let page = try await api.playlist("PLFgquLnL59alCl_2TQvOiD5Vgm1hCaGSI")
        print("playlist", page.playlist.title, page.playlist.channelName ?? "-", page.playlist.videoCountText ?? "-", page.feed.items.count, page.feed.continuation != nil)
        print("  first", page.feed.videos.first?.title ?? "-", page.feed.videos.first?.subtitle ?? "-", page.feed.videos.first?.durationText ?? "-")
        XCTAssertGreaterThan(page.feed.videos.count, 20)
        if let token = page.feed.continuation {
            let more = try await api.browseContinuation(token)
            print("more", more.items.count)
            XCTAssertGreaterThan(more.items.count, 5)
        }
        let watch = try await api.next(videoId: page.feed.videos[2].id, playlistId: page.playlist.id)
        print("queue", watch.playlist?.title ?? "-", watch.playlist?.videos.count ?? 0, watch.playlist?.currentIndex ?? -1)
        XCTAssertNotNil(watch.playlist)
    }

    func testResolveAndFeed() async throws {
        let r = try await api.resolve("https://www.youtube.com/@RickAstleyYT")
        print("resolved", String(describing: r))
        XCTAssertEqual(r, .channel("UCuAXFkgsw1L7xaCfnd5JJOw"))
        let data = try await api.get(ChannelFeed.url(channelId: "UCuAXFkgsw1L7xaCfnd5JJOw"))
        let entries = ChannelFeed.parse(String(decoding: data, as: UTF8.self))
        print("feed", entries.count, entries.first?.video.title ?? "-", entries.first?.video.publishedText ?? "-")
        XCTAssertGreaterThan(entries.count, 5)
    }

    /** What a channel group's feed is made of, from both of its sources and from each alone. */
    func testUploads() async throws {
        for (name, id) in [("Blender", "UCSMOQeBJ2RAnuFungnQOxLg"), ("MrBeast", "UCX6OQ3DkcsbYNE6H8uQQuVA")] {
            let channel = ChannelItem(id: id, title: name)
            let feed = try? await api.publicFeed(channel)
            let page = try? await api.videosPage(channel)
            print("uploads", name, "feed", feed?.count ?? -1, "shorts in it", feed?.filter(\.video.isShort).count ?? -1, "page", page?.count ?? -1, "with length", page?.filter { $0.durationText != nil }.count ?? -1, "with a date", page?.filter { $0.publishedText.flatMap { Format.parseAgo($0) } != nil }.count ?? -1)
            let page30 = page ?? []
            for entry in (feed ?? []).filter({ e in page30.contains { $0.id == e.video.id } }).prefix(4) {
                let text = page30.first { $0.id == entry.video.id }?.publishedText ?? "-"
                let off = Format.parseAgo(text).map { $0.timeIntervalSince(entry.published) / 3600 }
                print("uploads   date", text, "is", Format.ago(entry.published), "off by hours", off.map { Int($0) } ?? -1)
            }
            let all = try await api.uploads(channel, detailed: true)
            let light = try await api.uploads(channel, detailed: false)
            print("uploads", name, "detailed", all.count, "light", light.count, "newest", all.prefix(3).map { "\($0.video.title.prefix(24)) \($0.video.durationText ?? "-") \($0.video.publishedText ?? "-")" })
            XCTAssertGreaterThan(all.count, 10)
            XCTAssertFalse(light.isEmpty)
            XCTAssertFalse(all.contains { $0.video.isShort })
            XCTAssertEqual(all.map(\.published), all.map(\.published).sorted(by: >))
        }
    }

    func testSponsorBlock() async throws {
        // A video with known sponsor segments (Linus Tech Tips).
        let segments = await SponsorBlock.segments(videoId: "4LdIvyfzoGY", categories: Set(SponsorCategory.allCases))
        print("sponsorblock", segments.count, segments.prefix(2).map { "\($0.category) \($0.start)-\($0.end)" })
    }

    func testCaptionsFetch() async throws {
        let info = try await api.player("dQw4w9WgXcQ")
        let track = info.captions.first { !$0.isAutoGenerated }!
        let data = try await api.get(track.vttURL())
        let cues = WebVTT.parse(String(decoding: data, as: UTF8.self))
        print("cues", cues.count, cues.prefix(2).map(\.text))
        XCTAssertGreaterThan(cues.count, 10)
    }
}
