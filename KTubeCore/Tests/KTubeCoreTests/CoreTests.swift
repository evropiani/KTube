import XCTest
@testable import KTubeCore

final class CoreTests: XCTestCase {
    func testHashes() {
        XCTAssertEqual(Hashing.sha1Hex("abc"), "a9993e364706816aba3e25717850c26c9cd0d89d")
        XCTAssertEqual(Hashing.sha256Hex("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(Hashing.sha1Hex(""), "da39a3ee5e6b4b0d3255bfef95601890afd80709")
        let long = String(repeating: "a", count: 1000)
        XCTAssertEqual(Hashing.sha256Hex(long), "41edece42d63e8d9bf515a9ba6932e1c20cbc9f5a5d134645adb5db1b9737ea3")
    }

    func testAuthorization() {
        let session = WebSession(cookies: ["SAPISID": "abc", "__Secure-3PAPISID": "abc", "__Secure-1PAPISID": "abc"])
        let header = session.authorization(now: Date(timeIntervalSince1970: 1_700_000_000))!
        let expected = Hashing.sha1Hex("1700000000 abc https://www.youtube.com")
        XCTAssertTrue(header.hasPrefix("SAPISIDHASH 1700000000_\(expected) SAPISID1PHASH"))
        XCTAssertTrue(header.contains("SAPISID3PHASH 1700000000_\(expected)"))
        var withUser = session
        withUser.userSessionId = "42"
        XCTAssertTrue(withUser.authorization(now: Date(timeIntervalSince1970: 1_700_000_000))!.hasSuffix("_u"))
    }

    func testCookieRefresh() {
        var session = WebSession(cookies: ["SAPISID": "a", "SIDTS": "old"])
        let changed = session.absorb(setCookieHeaders: ["SIDTS=new; Path=/; Secure\nTRACKER=1; Path=/"])
        XCTAssertTrue(changed)
        XCTAssertEqual(session.cookies["SIDTS"], "new")
        XCTAssertNil(session.cookies["TRACKER"])
    }

    func testFormat() {
        XCTAssertEqual(Format.parseDuration("4:04"), 244)
        XCTAssertEqual(Format.parseDuration("1:02:03"), 3723)
        XCTAssertNil(Format.parseDuration("LIVE"))
        XCTAssertEqual(Format.clock(3723), "1:02:03")
        XCTAssertEqual(Format.clock(5), "0:05")
        XCTAssertEqual(Format.compact(1_234_567), "1.2M")
        XCTAssertEqual(Format.compact(12_345), "12.3K")
        XCTAssertEqual(Format.compact(999), "999")
        XCTAssertEqual(Format.parseCount("1.2M views"), 1_200_000)
        XCTAssertEqual(Format.parseCount("1,234 views"), 1234)
        XCTAssertEqual(Format.parseCount("746 replies"), 746)
        XCTAssertEqual(Format.parseTimestamp("1h2m3s"), 3723)
        XCTAssertEqual(Format.parseTimestamp("83"), 83)
        XCTAssertEqual(Format.parseTimestamp("1:23"), 83)
    }

    func testLinks() {
        XCTAssertEqual(Links.parse("https://youtu.be/dQw4w9WgXcQ?si=abc&t=43"), .video("dQw4w9WgXcQ", start: 43, playlist: nil))
        XCTAssertEqual(Links.parse("https://www.youtube.com/watch?v=dQw4w9WgXcQ&list=PL123"), .video("dQw4w9WgXcQ", start: nil, playlist: "PL123"))
        XCTAssertEqual(Links.parse("youtube.com/shorts/dQw4w9WgXcQ"), .video("dQw4w9WgXcQ", start: nil, playlist: nil))
        XCTAssertEqual(Links.parse("https://m.youtube.com/playlist?list=PLx"), .playlist("PLx"))
        XCTAssertEqual(Links.parse("https://www.youtube.com/@RickAstleyYT"), .unresolved("https://www.youtube.com/@RickAstleyYT"))
        XCTAssertEqual(Links.parse("https://www.youtube.com/channel/UCuAXFkgsw1L7xaCfnd5JJOw"), .channel("UCuAXFkgsw1L7xaCfnd5JJOw"))
        XCTAssertNil(Links.parse("hello world"))
        XCTAssertEqual(Links.share(videoId: "dQw4w9WgXcQ", at: 30).absoluteString, "https://youtu.be/dQw4w9WgXcQ?t=30")
        XCTAssertEqual(Links.clean(URL(string: "https://youtu.be/x?si=abc&t=3")!).absoluteString, "https://youtu.be/x?t=3")
    }

    func testSearchParams() {
        XCTAssertNil(SearchFilter().params)
        XCTAssertEqual(SearchFilter(kind: .video).params, "EgIQAQ==")
        XCTAssertEqual(SearchFilter(sort: .uploadDate).params, "CAI=")
        XCTAssertEqual(SearchFilter(live: true).params, "EgJAAQ==")
        XCTAssertEqual(SearchFilter(sort: .uploadDate, kind: .video).params, "CAISAhAB")
    }

    func testStoryboard() {
        let spec = "https://i.ytimg.com/sb/ID/storyboard3_L$L/$N.jpg?sqp=x|48#27#100#10#10#0#default#rs$A|80#45#108#10#10#2000#M$M#rs$B|160#90#108#5#5#2000#M$M#rs$C"
        let board = Storyboard.parse(spec: spec, duration: 213)!
        XCTAssertEqual(board.width, 160)
        XCTAssertEqual(board.columns, 5)
        let frame = board.frame(at: 61)!
        // Frame 30: sheet 1 (25 per sheet), the 6th on it: column 0, row 1.
        XCTAssertEqual(frame.url.absoluteString, "https://i.ytimg.com/sb/ID/storyboard3_L2/M1.jpg?sqp=x&sigh=rs$C")
        XCTAssertEqual(frame.column, 0)
        XCTAssertEqual(frame.row, 1)
    }

    func testVTT() {
        let vtt = """
        WEBVTT
        Kind: captions
        Language: en

        00:00:01.360 --> 00:00:03.040
        [<c>Music</c>]

        00:00:18.640 --> 00:00:21.880 align:start position:0%
        We&#39;re no strangers to love
        """
        let cues = WebVTT.parse(vtt)
        XCTAssertEqual(cues.count, 2)
        XCTAssertEqual(cues[0].text, "[Music]")
        XCTAssertEqual(cues[1].text, "We're no strangers to love")
        XCTAssertEqual(WebVTT.cue(in: cues, at: 20)?.start, 18.64)
        XCTAssertNil(WebVTT.cue(in: cues, at: 10))
    }

    func testDescriptionChapters() {
        let text = "Intro\n0:00 Start\n1:30 - Middle part\n12:05 End\nthanks"
        let chapters = DescriptionChapters.parse(text)
        XCTAssertEqual(chapters.map(\.start), [0, 90, 725])
        XCTAssertEqual(chapters[1].title, "Middle part")
    }

    func testSuggestions() {
        let raw = #"window.google.ac.h(["lofi",[["lofi",0,[512]],["lofi girl",0,[512]]],{"k":1}])"#
        XCTAssertEqual(Suggestions.parse(raw), ["lofi", "lofi girl"])
    }

    func testFeedParse() {
        let xml = """
        <feed><author><name>Rick &amp; Co</name></author>
        <entry><id>yt:video:abcdefghijk</id><yt:videoId>abcdefghijk</yt:videoId><yt:channelId>UCuAXFkgsw1L7xaCfnd5JJOw</yt:channelId><title>Hello &amp; bye</title><link rel="alternate" href="https://www.youtube.com/shorts/abcdefghijk"/><author><name>Rick</name></author><published>2026-12-03T14:32:58+00:00</published><media:statistics views="1234"/></entry>
        </feed>
        """
        let entries = ChannelFeed.parse(xml)
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].video.title, "Hello & bye")
        XCTAssertTrue(entries[0].video.isShort)
        XCTAssertEqual(entries[0].video.viewsText, "1.2K views")
    }

    func testParseAgo() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func days(_ text: String) -> Double? { Format.parseAgo(text, now: now).map { now.timeIntervalSince($0) / 86400 } }
        XCTAssertEqual(days("3 days ago"), 3.5)
        XCTAssertEqual(days("Streamed 2 weeks ago"), 17.5)
        XCTAssertEqual(days("1 month ago"), 45)
        XCTAssertEqual(days("12 hours ago"), 12.5 / 24)
        XCTAssertEqual(days("30 minutes ago")!, 30.5 / 1440, accuracy: 0.0001)
        XCTAssertEqual(days("2y ago"), 2.5 * 365)
        XCTAssertNil(days("Premieres 12/24/26"))
        XCTAssertNil(days("Scheduled for 12/24/26, 6:00 PM"))
        XCTAssertNil(days(""))
    }

    func testChannelUploadsMerge() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func at(_ days: Double) -> Date { now.addingTimeInterval(-days * 86400) }
        func video(_ id: String, _ ago: String?, short: Bool = false) -> VideoItem {
            VideoItem(id: id, title: id, durationText: "4:04", publishedText: ago, isShort: short)
        }
        func entry(_ id: String, _ days: Double, short: Bool = false) -> ChannelFeed.Entry {
            ChannelFeed.Entry(video: VideoItem(id: id, title: id, isShort: short), published: at(days))
        }
        let page = [video("premiere", "Premieres 12/24/26"), video("a", "2 days ago"), video("b", "2 days ago"), video("c", "3 weeks ago")]
        // The feed's own dates count; its Shorts stay out, its stream comes in.
        let both = ChannelFeed.merge(page: page, feed: [entry("s", 0.5, short: true), entry("stream", 1), entry("a", 2.2), entry("b", 2.9)], now: now)
        XCTAssertEqual(both.map(\.video.id), ["stream", "premiere", "a", "b", "c"])
        XCTAssertEqual(both[2].published, at(2.2))
        XCTAssertEqual(both[2].video.durationText, "4:04")
        // The page alone, with the feed not answering: its order stays.
        let alone = ChannelFeed.merge(page: page, feed: [], now: now)
        XCTAssertEqual(alone.map(\.video.id), ["premiere", "a", "b", "c"])
        XCTAssertEqual(alone[2].published, at(2.5))
        // The feed alone.
        XCTAssertEqual(ChannelFeed.merge(page: [], feed: [entry("x", 3), entry("y", 1), entry("z", 2, short: true)], now: now).map(\.video.id), ["y", "x"])
        // No dates at all: nothing is lost, and the order stays.
        XCTAssertEqual(ChannelFeed.merge(page: [video("1", nil), video("2", nil)], feed: [], now: now).map(\.video.id), ["1", "2"])
    }

    func testChannelGroups() throws {
        let a = ChannelItem(id: "UCa", title: "A"), b = ChannelItem(id: "UCb", title: "B"), c = ChannelItem(id: "UCc", title: "C")
        var group = ChannelGroup(name: "Music", channels: [a, b])
        group.set(c, true)
        group.set(c, true)
        XCTAssertEqual(group.channels, [a, b, c])
        group.set(a, false)
        XCTAssertFalse(group.contains("UCa"))
        // C isn't among the channels offered, so it stays though it isn't picked.
        group.pick(["UCa"], from: [a, b])
        XCTAssertEqual(group.channels, [c, a])
        XCTAssertEqual(try JSONDecoder().decode(ChannelGroup.self, from: JSONEncoder().encode(group)), group)
        XCTAssertEqual(ChannelGroup.cleanName("  Tech\n"), "Tech")
        XCTAssertTrue(ChannelGroup.isTaken("music", in: [group]))
        XCTAssertFalse(ChannelGroup.isTaken("music", in: [group], except: group.id))
    }

    func testMix() {
        let a = [VideoItem(id: "a1", title: ""), VideoItem(id: "a2", title: "")]
        let b = [VideoItem(id: "b1", title: ""), VideoItem(id: "a1", title: ""), VideoItem(id: "b3", title: "")]
        XCTAssertEqual(LocalRecommendations.mix([a, b], watched: ["b1"]).map(\.id), ["a1", "a2", "b3"])
    }

    func testCommentParams() {
        // As youtube.js encodes them.
        XCTAssertEqual(CommentParams.create(videoId: "dQw4w9WgXcQ"), "EgtkUXc0dzlXZ1hjUSoCCABQBw%3D%3D")
        XCTAssertEqual(CommentParams.reply(videoId: "dQw4w9WgXcQ", commentId: "Ugx"), "EgtkUXc0dzlXZ1hjUSIDVWd4KgIIAFAH")
    }

    func testFeedbackTokensInMenus() throws {
        let raw = """
        {"videoRenderer": {"videoId": "abcdefghijk", "title": {"runs": [{"text": "A video"}]},
          "menu": {"menuRenderer": {"items": [
            {"menuServiceItemRenderer": {"text": {"runs": [{"text": "Kein Interesse"}]}, "icon": {"iconType": "NOT_INTERESTED"},
              "serviceEndpoint": {"feedbackEndpoint": {"feedbackToken": "TOKEN-NI"}}}},
            {"menuServiceItemRenderer": {"text": {"runs": [{"text": "Kanal nicht empfehlen"}]}, "icon": {"iconType": "REMOVE"},
              "serviceEndpoint": {"feedbackEndpoint": {"feedbackToken": "TOKEN-DR"}}}}
          ]}}}}
        """
        let json = try JSON(data: Data(raw.utf8))
        let page = ItemExtractor.extract(json)
        guard case .video(let video) = page.items.first else { return XCTFail("no video") }
        XCTAssertEqual(video.notInterestedToken, "TOKEN-NI")
        XCTAssertEqual(video.dontRecommendToken, "TOKEN-DR")
    }

    func testLiveChatStartsFromItsOwnToken() throws {
        // The header's Top chat / Live chat tokens are short ones InnerTube refuses with a 400;
        // the chat starts from the one in `continuations`, whichever key comes first.
        let raw = """
        {"contents": {"twoColumnWatchNextResults": {"conversationBar": {"liveChatRenderer": {
          "header": {"liveChatHeaderRenderer": {"viewSelector": {"sortFilterSubMenuRenderer": {"subMenuItems": [
            {"title": "Top chat", "selected": true, "continuation": {"reloadContinuationData": {"continuation": "SHORT-TOP"}}},
            {"title": "Live chat", "selected": false, "continuation": {"reloadContinuationData": {"continuation": "SHORT-ALL"}}}
          ]}}}},
          "continuations": [{"reloadContinuationData": {"continuation": "THE-WHOLE-CHAT-TOKEN"}}],
          "showButton": {"buttonRenderer": {"text": {"simpleText": "Show chat"}}}
        }}}}}
        """
        for _ in 0..<20 {
            let details = WatchParser.parse(try JSON(data: Data(raw.utf8)), videoId: "abcdefghijk")
            XCTAssertEqual(details.liveChatToken, "THE-WHOLE-CHAT-TOKEN")
            XCTAssertFalse(details.liveChatIsReplay)
            XCTAssertNil(details.liveChatNotice)
        }
        // Without `continuations`, the longest token there is.
        let bare = try JSON(data: Data(#"{"header": {"a": [{"reloadContinuationData": {"continuation": "SHORT"}}, {"reloadContinuationData": {"continuation": "MUCH-LONGER-TOKEN"}}]}}"#.utf8))
        XCTAssertEqual(LiveChatParser.startToken(bare), "MUCH-LONGER-TOKEN")
    }

    func testLiveChatDisabledNotice() throws {
        let raw = """
        {"contents": {"twoColumnWatchNextResults": {"conversationBar": {"conversationBarRenderer": {"availabilityMessage": {"messageRenderer": {
          "text": {"runs": [{"text": "Chat is disabled for this live stream."}]}}}}}}}}
        """
        let details = WatchParser.parse(try JSON(data: Data(raw.utf8)), videoId: "abcdefghijk")
        XCTAssertNil(details.liveChatToken)
        XCTAssertEqual(details.liveChatNotice, "Chat is disabled for this live stream.")
    }

    func testLiveChatPageModesAndMessages() throws {
        let raw = """
        {"continuationContents": {"liveChatContinuation": {
          "continuations": [{"invalidationContinuationData": {"continuation": "NEXT", "timeoutMs": 10000}}],
          "header": {"liveChatHeaderRenderer": {"viewSelector": {"sortFilterSubMenuRenderer": {"subMenuItems": [
            {"title": "Top chat", "subtitle": "Some messages, such as potential spam, may not be visible", "selected": true,
             "continuation": {"reloadContinuationData": {"continuation": "TOP"}}},
            {"title": "Live chat", "subtitle": "All messages are visible", "selected": false,
             "continuation": {"reloadContinuationData": {"continuation": "ALL"}}}
          ]}}}},
          "actions": [
            {"clickTrackingParams": "x", "addChatItemAction": {"clientId": "c", "item": {"liveChatTextMessageRenderer": {
              "id": "m1", "authorName": {"simpleText": "@someone"}, "message": {"runs": [{"text": "hello "}, {"emoji": {"emojiId": "👋"}}]},
              "authorBadges": [{"liveChatAuthorBadgeRenderer": {"tooltip": "Moderator"}}]}}}},
            {"addChatItemAction": {"item": {"liveChatPaidMessageRenderer": {
              "id": "m2", "authorName": {"simpleText": "@fan"}, "purchaseAmountText": {"simpleText": "€5.00"}}}}}
          ]
        }}}
        """
        let page = LiveChatParser.parse(try JSON(data: Data(raw.utf8)))
        XCTAssertEqual(page.continuation, "NEXT")
        XCTAssertEqual(page.wait, 10)
        XCTAssertEqual(page.modes.map(\.title), ["Top chat", "Live chat"])
        XCTAssertEqual(page.modes.map(\.token), ["TOP", "ALL"])
        XCTAssertEqual(page.modes.first { $0.selected }?.title, "Top chat")
        XCTAssertEqual(page.messages.map(\.id), ["m1", "m2"])
        XCTAssertEqual(page.messages[0].text, "hello 👋")
        XCTAssertEqual(page.messages[0].badge, "Moderator")
        XCTAssertEqual(page.messages[1].amount, "€5.00")
    }

    func testWatchHistoryPings() throws {
        let raw = #"{"playbackTracking": {"videostatsPlaybackUrl": {"baseUrl": "https://s.youtube.com/api/stats/playback?cl=1&docid=abcdefghijk&ei=E&len=212&el=embedded&ver=1"}, "videostatsWatchtimeUrl": {"baseUrl": "https://s.youtube.com/api/stats/watchtime?docid=abcdefghijk&len=212"}}}"#
        let report = try XCTUnwrap(WatchHistoryReport.from(try JSON(data: Data(raw.utf8)), videoId: "abcdefghijk", cpn: "CPNCPNCPNCPNCPN0"))
        func query(_ url: URL?) -> [String: String] {
            let items = URLComponents(url: url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
            return Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { _, last in last })
        }
        let playback = query(report.playbackPing(position: 12.5))
        XCTAssertEqual(playback["ver"], "2")
        XCTAssertEqual(playback["cpn"], "CPNCPNCPNCPNCPN0")
        XCTAssertEqual(playback["cmt"], "12.500")
        XCTAssertEqual(playback["el"], "detailpage")
        XCTAssertEqual(playback["docid"], "abcdefghijk")
        XCTAssertEqual(playback["len"], "212")
        XCTAssertNil(playback["st"])
        let watchtime = query(report.watchtimePing(position: 90))
        XCTAssertEqual(watchtime["st"], "0")
        XCTAssertEqual(watchtime["et"], "90.000")
        XCTAssertEqual(watchtime["cpn"], "CPNCPNCPNCPNCPN0")
        XCTAssertTrue(report.watchtimePing(position: 1)!.absoluteString.hasPrefix("https://s.youtube.com/api/stats/watchtime?"))
        // A fresh nonce is 16 characters of base64url.
        let fresh = try XCTUnwrap(WatchHistoryReport.from(try JSON(data: Data(raw.utf8)), videoId: "abcdefghijk"))
        XCTAssertEqual(fresh.cpn.count, 16)
        // A player answer without the pings (signed out, unplayable) gives none.
        XCTAssertNil(WatchHistoryReport.from(try JSON(data: Data(#"{"playabilityStatus": {"status": "ERROR"}}"#.utf8)), videoId: "x"))
    }

    // ------------------------------------------------- odd input, no crash --

    func testNumbersTooBigAreNoTimes() {
        XCTAssertNil(Format.parseTimestamp("99999999999999999h"))
        XCTAssertNil(Format.parseTimestamp("9223372036854775807"))
        XCTAssertNil(Format.parseTimestamp("9223372036854775807s"))
        XCTAssertNil(Format.parseDuration("9223372036854775807:59"))
        XCTAssertEqual(Format.parseTimestamp("1h2m3s"), 3723)
        XCTAssertNil(Format.parseCount("99999999999999999999999 views"))
        XCTAssertEqual(Format.parseCount("1.2M views"), 1_200_000)
        XCTAssertEqual(Format.clock(1e300), "0:00")
        XCTAssertEqual(Links.parse("https://youtu.be/dQw4w9WgXcQ?t=99999999999999999h"), .video("dQw4w9WgXcQ", start: nil, playlist: nil))
        XCTAssertEqual(Links.parse("https://www.youtube.com/watch?v=dQw4w9WgXcQ&start=9223372036854775807"), .video("dQw4w9WgXcQ", start: nil, playlist: nil))
        XCTAssertEqual(Links.parse("https://www.youtube.com/watch?v=dQw4w9WgXcQ&start=90"), .video("dQw4w9WgXcQ", start: 90, playlist: nil))
    }

    func testJSONNumbersTooBigForAnInt() throws {
        let json = try JSON(data: Data(#"{"a":1e40,"b":12,"c":1.5}"#.utf8))
        XCTAssertNil(json["a"].int)
        XCTAssertNil(json["a"].int64)
        XCTAssertNotNil(json["a"].string)
        XCTAssertEqual(json["b"].int, 12)
        XCTAssertEqual(json["b"].string, "12")
        XCTAssertEqual(json["c"].string, "1.5")
    }

    func testLinksOfTheAppItself() {
        XCTAssertEqual(Links.youtube(fromAppLink: "ktube://watch?v=dQw4w9WgXcQ"), "https://www.youtube.com/watch?v=dQw4w9WgXcQ")
        XCTAssertEqual(Links.youtube(fromAppLink: "ktube://open?url=https%3A%2F%2Fyoutu.be%2FdQw4w9WgXcQ"), "https://youtu.be/dQw4w9WgXcQ")
        XCTAssertEqual(Links.youtube(fromAppLink: "ktube:"), "https://www.youtube.com/")
        XCTAssertEqual(Links.youtube(fromAppLink: "ktube:a"), "https://www.youtube.com/a")
        XCTAssertEqual(Links.youtube(fromAppLink: "https://youtu.be/dQw4w9WgXcQ"), "https://youtu.be/dQw4w9WgXcQ")
    }

    // ------------------------------------------------- the parts of a title --

    func testChannelNamesWithTellingWordsInThem() {
        for name in ["videogamedunkey", "Video Essays", "Review Brah", "The View", "Watching Paint Dry", "Episode One", "Long Ago", "Premiere Pro Tips", "Streamed Music", "Updated Daily", "Lesson Planet", "3Blue1Brown", "1 Minute Views", "Chicago"] {
            XCTAssertEqual(MetadataPart(name), .name, name)
        }
        for views in ["1.2M views", "1,234 views", "No views", "1 view", "12K watching", "853 watching now", "5 waiting"] {
            XCTAssertEqual(MetadataPart(views), .views, views)
        }
        XCTAssertEqual(MetadataPart("1.2M", label: "1.2 million views"), .views)
        for date in ["3 days ago", "1 year ago", "Streamed 2 hours ago", "Premiered 5 months ago", "Updated today", "Updated yesterday", "Updated 4 days ago", "Premieres 12/25/26, 5:00 PM", "Scheduled for 1/2/27, 6:00 PM"] {
            XCTAssertEqual(MetadataPart(date), .date, date)
        }
        for count in ["12 videos", "1 video", "1,024 videos", "30 episodes", "8 lessons"] {
            XCTAssertEqual(MetadataPart(count), .count, count)
        }
        XCTAssertEqual(MetadataPart("View full playlist"), .other)
    }

    func testLockupKeepsItsChannel() throws {
        func lockup(_ parts: String) throws -> VideoItem? {
            let json = try JSON(data: Data(#"{"contentId":"dQw4w9WgXcQ","contentType":"LOCKUP_CONTENT_TYPE_VIDEO","metadata":{"lockupMetadataViewModel":{"title":{"content":"T"},"metadata":{"contentMetadataViewModel":{"metadataRows":[\#(parts)]}}}}}"#.utf8))
            if case .video(let video)? = ItemExtractor.lockup(json) { return video }
            return nil
        }
        let plain = try lockup(#"{"metadataParts":[{"text":{"content":"videogamedunkey"}}]},{"metadataParts":[{"text":{"content":"5.1M views"}},{"text":{"content":"2 days ago"}}]}"#)
        XCTAssertEqual(plain?.channelName, "videogamedunkey")
        XCTAssertEqual(plain?.viewsText, "5.1M views")
        XCTAssertEqual(plain?.publishedText, "2 days ago")
        // A name that reads like a count, but opens a channel.
        let linked = try lockup(#"{"metadataParts":[{"text":{"content":"100 Videos","commandRuns":[{"onTap":{"innertubeCommand":{"browseEndpoint":{"browseId":"UC123"}}}}]}}]},{"metadataParts":[{"text":{"content":"1 view"}}]}"#)
        XCTAssertEqual(linked?.channelName, "100 Videos")
        XCTAssertEqual(linked?.channelId, "UC123")
    }

    // --------------------------------------------------------- the session --

    func testCookiesPastTheirDateGo() {
        XCTAssertTrue(WebSession.isExpired("SID=x; expires=Mon, 01-Jan-1990 00:00:00 GMT; path=/"))
        XCTAssertTrue(WebSession.isExpired("SID=EXPIRED; Expires=Thu, 01 Jan 1970 00:00:01 GMT"))
        XCTAssertTrue(WebSession.isExpired("SID=x; Max-Age=0; Expires=Fri, 01 Jan 2100 00:00:00 GMT"))
        XCTAssertFalse(WebSession.isExpired("SID=x; Expires=Fri, 01 Jan 2100 00:00:00 GMT"))
        XCTAssertFalse(WebSession.isExpired("SID=x; path=/"))
        var session = WebSession(cookies: ["SID": "old", "SAPISID": "s"])
        XCTAssertTrue(session.absorb(setCookieHeaders: ["SID=x; expires=Mon, 01-Jan-1990 00:00:00 GMT"]))
        XCTAssertNil(session.cookies["SID"])
    }

    func testFeedTextIsReadOnce() {
        XCTAssertEqual(ChannelFeed.unescape("Tom &amp; Jerry &lt;3 &amp;lt;"), "Tom & Jerry <3 &lt;")
    }
}
