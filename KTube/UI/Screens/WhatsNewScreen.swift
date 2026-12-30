import SwiftUI
import UIKit

struct WhatsNewItem: Identifiable {
    let icon: String
    let title: String
    let text: String
    var id: String { title }
}

/**
 * What each version brings, shown once on the first start after updating to
 * it. Add an entry with every update; a version without one shows its
 * release notes instead.
 */
@MainActor
enum WhatsNew {
    static let notes: [String: [WhatsNewItem]] = [
        "1.9.3": [
            WhatsNewItem(
                icon: "play.rectangle.fill",
                title: "Tap the video that's playing",
                text: "On Home, in the search results or in any other list, tapping the video in the mini player opens its page now, and it goes on where it is instead of starting over."
            ),
        ],
        "1.9.2": [
            WhatsNewItem(
                icon: "lock.iphone",
                title: "Tap the video, KTube opens",
                text: "Tapping what's playing on the Lock Screen, in the Dynamic Island or in Control Center opens KTube now, on the video's page."
            ),
            WhatsNewItem(
                icon: "play.rectangle.fill",
                title: "Back on the video",
                text: "Whenever you come back to KTube while a video plays, its page is there, and a picture that floated over other apps goes back into it. Swipe the video down to browse, or turn this off in Settings → Playback → Open on the video."
            ),
        ],
        "1.9.1": [
            WhatsNewItem(
                icon: "arrow.down.circle",
                title: "Downloads carry on without you",
                text: "Leave KTube or lock the phone, and iOS fetches the rest. After a lost connection or a restart, a download goes on where it was. If you swipe KTube away in the app switcher, it goes on the next time you open it."
            ),
            WhatsNewItem(
                icon: "list.bullet.rectangle",
                title: "Your own playlists have their menu",
                text: "Open one of your YouTube playlists to remove videos from it, rename it, choose who can see it, or delete it."
            ),
            WhatsNewItem(
                icon: "hand.raised",
                title: "Erase Everything means everything",
                text: "Subscribed channels, groups, saved playlists, linked TVs and the playback log go too. After signing in, KTube keeps only YouTube's part of your Google sign-in."
            ),
            WhatsNewItem(
                icon: "wrench.and.screwdriver",
                title: "Many fixes",
                text: "Downloaded videos no longer show twice their length, a playlist goes on after Play Next, a paused video stays paused after a call, lists can be loaded again after a bad connection, clips play when you tap them, and more."
            ),
        ],
        "1.9.0": [
            WhatsNewItem(
                icon: "folder",
                title: "Channel groups",
                text: "Sort your subscriptions into groups like Music or Tech, each with its own feed. Tap New group at the top of Subscriptions, give it a name and tick its channels. Your groups are on the You tab too."
            ),
            WhatsNewItem(
                icon: "folder.badge.plus",
                title: "Add to group",
                text: "On the page of a channel you subscribe to, Add to group puts it in one or more groups. Hold a group to edit or delete it. Groups stay on this phone."
            ),
            WhatsNewItem(
                icon: "play.square.stack",
                title: "Subscriptions that don't go empty",
                text: "Without an account, Subscriptions came up empty whenever YouTube's feed server was down. KTube now looks at the channels' own pages then."
            ),
        ],
        "1.8.5": [
            WhatsNewItem(
                icon: "sun.max",
                title: "Brightness and volume by swiping",
                text: "In landscape full screen, swipe up or down on the left side of the video for brightness, and on the right side for volume. Your own brightness comes back when you leave full screen or KTube. Swiping down in the middle still leaves full screen."
            ),
            WhatsNewItem(
                icon: "house",
                title: "Home stays where you were",
                text: "After watching a video in landscape full screen, Home is still scrolled to where you left it, instead of showing its top again."
            ),
        ],
        "1.8.3": [
            WhatsNewItem(
                icon: "forward.end",
                title: "Jumps that stay put",
                text: "Jump far ahead, past what has loaded, and the bar stays at the jump. If nothing comes in for a few seconds, KTube opens the video again right there with fresh links, instead of going back to where it was."
            ),
            WhatsNewItem(
                icon: "list.bullet.rectangle",
                title: "Playback log",
                text: "Settings → About KTube → Playback log shows how videos and Shorts started, jumps, and what failed. When something doesn't play, copy it and send it. It holds no addresses and nothing about your account."
            ),
        ],
        "1.8.2": [
            WhatsNewItem(
                icon: "play.square.stack",
                title: "Shorts that start",
                text: "Shorts that used to spin for ever now play. KTube plays them from YouTube's plain video files and switches to YouTube's own stream only when that doesn't work. If a Short still won't load, it says so, with a Try Again button."
            ),
            WhatsNewItem(
                icon: "forward.end",
                title: "Jumping ahead works",
                text: "Skip to minute 10 and KTube fetches just that part of the video. If it doesn't go on, KTube opens it again from there by itself."
            ),
            WhatsNewItem(
                icon: "bolt",
                title: "Faster loading",
                text: "The Short on screen loads first, with the connection to itself; the next ones load once it plays. Videos play in up to 1080p this way. 1440p and 4K, picked in the quality menu, use YouTube's own stream."
            ),
        ],
        "1.8.1": [
            WhatsNewItem(
                icon: "arrow.up.left.and.arrow.down.right",
                title: "Full screen that stays upright",
                text: "Pulling down from a video's title now opens full screen with the phone upright: the video across the screen, nothing turns. Turning the phone itself sideways still turns the video, as before. The full screen button and swiping the video up work as they did."
            ),
        ],
        "1.8.0": [
            WhatsNewItem(
                icon: "arrow.up.left.and.arrow.down.right",
                title: "Pull down for full screen",
                text: "On a video's page, pull down from the title and let go: the video goes full screen, with the phone staying upright. A round sign shows when you've pulled far enough."
            ),
            WhatsNewItem(
                icon: "text.bubble",
                title: "Comments that scroll",
                text: "Scrolling the comments now just scrolls them. To make the comments fill the screen, pull up on the top of the panel. The description works the same way."
            ),
            WhatsNewItem(
                icon: "play.rectangle",
                title: "Controls fade by themselves",
                text: "When a video starts, its controls fade away once it's playing, so you don't have to tap them away."
            ),
            WhatsNewItem(
                icon: "sparkles",
                title: "What's new",
                text: "This page, once after every update. Settings → About KTube → What's new opens it again."
            ),
        ],
    ]

    static let version: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"

    private static let seenKey = "ktube.whatsNewSeen"
    private static let lastVersionKey = "ktube.lastVersion"
    /** The last version before this page came in: an update from it or older counts from here. */
    private static let firstWithPage = "1.7.1"

    /** Read once at launch, before anything this launch writes: whether KTube ran on this phone before. */
    private static var ranBefore = false

    /** Call first thing at launch. */
    static func noteLaunch() {
        let defaults = UserDefaults.standard
        let earlierKeys = [lastVersionKey, "ktube.settings", "ktube.home.seen", "ktube.account.info", "ktube.region", "announcements.closed"]
        let library = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("library.json")
        ranBefore = earlierKeys.contains { defaults.object(forKey: $0) != nil } || FileManager.default.fileExists(atPath: library.path)
        defaults.set(version, forKey: lastVersionKey)
    }

    /** The version whose news this person has seen: as recorded; for an update from 1.7.1 or older, 1.7.1; nil when new. */
    static var seen: String? {
        if let seen = UserDefaults.standard.string(forKey: seenKey) { return seen }
        return ranBefore ? firstWithPage : nil
    }

    /** On the first start after an update, opens the page; on a new install, notes this version as seen. */
    static func check() {
        #if DEBUG
        // CI's screenshots open it only for their own "whatsnew" picture.
        if ProcessInfo.processInfo.environment["KTUBE_SCREEN"] != nil { return }
        #endif
        guard let seen else {
            markSeen()
            return
        }
        guard Announcement.compare(seen, version) < 0 else { return }
        if pages(since: seen).isEmpty {
            markSeen()
        } else {
            AppModel.shared.ui.whatsNewOpen = true
        }
    }

    static func markSeen() {
        UserDefaults.standard.set(version, forKey: seenKey)
    }

    static func items(for version: String) -> [WhatsNewItem] { notes[version] ?? [] }

    /**
     * Everything since [seen], newest first: this version's page, then each
     * release in between from its release notes. With [seen] unknown, this
     * version only.
     */
    static func pages(since seen: String?) -> [WhatsNewPage] {
        var out: [WhatsNewPage] = []
        let current = items(for: version)
        if !current.isEmpty {
            out.append(WhatsNewPage(version: version, items: current, notes: nil))
        } else if let entry = RELEASE_LOG.first(where: { $0.version == version }) {
            out.append(WhatsNewPage(version: version, items: [], notes: entry.notes))
        }
        guard let seen else { return out }
        for entry in RELEASE_LOG where entry.version != version
            && Announcement.compare(entry.version, seen) > 0
            && Announcement.compare(entry.version, version) <= 0 {
            out.append(WhatsNewPage(version: entry.version, items: [], notes: entry.notes))
        }
        return out
    }
}

/** One version on the What's new page. */
struct WhatsNewPage: Identifiable {
    let version: String
    /** The rows with icons, for a version that has them. */
    let items: [WhatsNewItem]
    /** Otherwise its release notes. */
    let notes: String?
    var id: String { version }
}

/**
 * The page itself: this version's changes, then those of every release since
 * the one you last saw, and one button.
 */
struct WhatsNewScreen: View {
    @Environment(\.theme) private var theme
    let onDone: () -> Void

    var body: some View {
        let c = theme.colors
        let pages = WhatsNew.pages(since: WhatsNew.seen)
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("What's new in KTube")
                        .font(KFont.headlineLarge)
                        .foregroundStyle(c.ink)
                    Text(pages.count > 1 ? "Version \(WhatsNew.version), and everything since \(pages.last?.version ?? WhatsNew.version)" : "Version \(WhatsNew.version)")
                        .font(KFont.bodyMedium)
                        .foregroundStyle(c.ink3)
                }
                .padding(.top, 32)
                ForEach(Array(pages.enumerated()), id: \.element.id) { index, page in
                    if index > 0 {
                        VStack(alignment: .leading, spacing: 2) {
                            if index == 1 {
                                Text("Also new since you last updated")
                                    .font(KFont.labelMedium)
                                    .foregroundStyle(c.accent)
                            }
                            Text("KTube \(page.version)")
                                .font(KFont.headlineSmall)
                                .foregroundStyle(c.ink)
                        }
                        .padding(.top, 8)
                    }
                    ForEach(page.items) { item in
                        HStack(alignment: .top, spacing: 16) {
                            Image(systemName: item.icon)
                                .font(.title2)
                                .foregroundStyle(c.accent)
                                .frame(width: 36)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.title)
                                    .font(KFont.titleMedium)
                                    .foregroundStyle(c.ink)
                                Text(item.text)
                                    .font(KFont.bodyMedium)
                                    .foregroundStyle(c.ink2)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                    if let notes = page.notes {
                        ReleaseNotesText(markdown: notes)
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
            .frame(maxWidth: 560, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            WideButton(title: "Continue", icon: "checkmark", prominent: true, action: onDone)
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
                .background(c.background)
        }
        .background(c.background)
    }
}

/**
 * A release's notes from GitHub, drawn as text: headings, bullets (indented
 * ones too) and paragraphs, with bold and links. The install steps at the
 * end are left out: they're for GitHub, not for someone who already has it.
 */
private struct ReleaseNotesText: View {
    @Environment(\.theme) private var theme
    let markdown: String

    enum Block {
        case heading(String)
        case bullet(Int, String)
        case paragraph(String)
    }

    static func blocks(_ markdown: String) -> [Block] {
        var out: [Block] = []
        for raw in markdown.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("#") {
                let title = line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)
                if title.caseInsensitiveCompare("Install") == .orderedSame { break }
                out.append(.heading(title))
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                let indent = raw.prefix { $0 == " " }.count
                out.append(.bullet(indent >= 2 ? 1 : 0, String(line.dropFirst(2))))
            } else {
                out.append(.paragraph(line))
            }
        }
        return out
    }

    var body: some View {
        let c = theme.colors
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(Self.blocks(markdown).enumerated()), id: \.offset) { _, block in
                switch block {
                case .heading(let text):
                    Text(inline(text))
                        .font(KFont.titleMedium)
                        .foregroundStyle(c.ink)
                        .padding(.top, 6)
                case .bullet(let level, let text):
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(level == 0 ? "•" : "◦").foregroundStyle(c.accent)
                        Text(inline(text)).foregroundStyle(c.ink2)
                    }
                    .font(KFont.bodyMedium)
                    .padding(.leading, CGFloat(level) * 18)
                case .paragraph(let text):
                    Text(inline(text))
                        .font(KFont.bodyMedium)
                        .foregroundStyle(c.ink2)
                }
            }
        }
        .tint(c.accent)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func inline(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }
}
