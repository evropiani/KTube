import Foundation
import Observation
import WebKit

/**
 * The YouTube account, when you sign in.
 *
 * Signing in happens on Google's own sign-in page, in a web view that is
 * Safari in every way Google can see: the same engine, the same user agent,
 * cookies kept like Safari keeps them. To Google it's a sign-in to youtube.com
 * from Safari, and afterwards KTube's requests carry that same session the
 * way the youtube.com page does (same client, same version, same signature).
 * Now and then KTube opens youtube.com in that web view again, out of sight,
 * so Google refreshes the session's cookies exactly as it does in a browser.
 *
 * Playback never uses the account: streams are fetched anonymously, so what
 * you watch isn't sent to your YouTube history.
 */
@MainActor
@Observable
final class AccountStore {
    private(set) var isSignedIn = false
    private(set) var info: AccountInfo?
    /** Channels the account subscribes to, to show Subscribe buttons right. */
    var subscribedIds: Set<String> = []
    private(set) var subscribedChannels: [ChannelItem] = []
    /** Whether YouTube has said what the account subscribes to yet. */
    private(set) var subscriptionsLoaded = false

    private unowned let model: AppModel
    private static let keychainKey = "youtube-session"
    private static let infoKey = "ktube.account.info"
    private static let refreshedKey = "ktube.account.refreshed"
    @ObservationIgnored private var refresher: CookieRefresher?

    init(model: AppModel) {
        self.model = model
    }

    /** Loads the saved session at launch. */
    func restore() {
        guard let raw = Keychain.get(Self.keychainKey),
              let session = try? JSONDecoder().decode(WebSession.self, from: Data(raw.utf8)),
              session.isSignedIn else { return }
        isSignedIn = true
        if let data = UserDefaults.standard.data(forKey: Self.infoKey) {
            info = try? JSONDecoder().decode(AccountInfo.self, from: data)
        }
        Task {
            var restored = session
            restored.gl = model.settings.settings.region
            await model.api.setSession(restored)
            await observe()
            await model.api.bootstrap(force: true)
            await refreshInfo()
            await Self.forgetGoogle()
            refreshCookiesIfDue()
        }
    }

    private func observe() async {
        await model.api.observeSession { session in
            Task { @MainActor in
                // Not one that comes in after signing out.
                guard AppModel.shared.account.isSignedIn else { return }
                AccountStore.persist(session)
            }
        }
    }

    private static func persist(_ session: WebSession) {
        guard session.isSignedIn, let data = try? JSONEncoder().encode(session) else { return }
        Keychain.set(String(decoding: data, as: UTF8.self), for: keychainKey)
    }

    /** Called by the sign-in page once youtube.com has the session cookies. */
    func completeSignIn(cookies: [HTTPCookie]) async {
        let youtube = cookies.filter { $0.domain.hasSuffix("youtube.com") }
        var jar: [String: String] = [:]
        for cookie in youtube { jar[cookie.name] = cookie.value }
        var session = WebSession(gl: model.settings.settings.region)
        session.cookies = jar
        guard session.isSignedIn else { return }
        await model.api.setSession(session)
        await observe()
        await model.api.bootstrap(force: true)
        Self.persist(await model.api.session)
        isSignedIn = true
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.refreshedKey)
        await refreshInfo()
        model.messages.success(info.map { "Signed in as \($0.name)" } ?? "Signed in to YouTube")
        // Once the sign-in page has closed.
        Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            await Self.forgetGoogle()
        }
    }

    /**
     * Signing in at Google leaves the whole Google account signed in in
     * KTube's web view. KTube only ever needs youtube.com's part of it, so
     * everything else is forgotten.
     */
    private static func forgetGoogle() async {
        let store = WKWebsiteDataStore.default()
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        let others = await store.dataRecords(ofTypes: types).filter { !$0.displayName.contains("youtube.com") }
        if !others.isEmpty { await store.removeData(ofTypes: types, for: others) }
        for cookie in await store.httpCookieStore.allCookies() where !cookie.domain.hasSuffix("youtube.com") {
            await store.httpCookieStore.deleteCookie(cookie)
        }
    }

    func refreshInfo() async {
        guard isSignedIn else { return }
        do {
            if let account = try await model.api.accountInfo() {
                info = account
                UserDefaults.standard.set(try? JSONEncoder().encode(account), forKey: Self.infoKey)
            }
        } catch InnerTubeError.http(let code) where code == 401 || code == 403 {
            model.messages.error("Your YouTube session ended. Sign in again in Settings.")
            await signOut(quietly: true)
            return
        } catch {}
        await loadSubscriptions()
        await refreshNotifications()
    }

    /** Notifications not seen yet, for the bell. */
    private(set) var unseenNotifications = 0

    func refreshNotifications() async {
        guard isSignedIn, let count = try? await model.api.unseenNotifications() else { return }
        unseenNotifications = count
    }

    func markNotificationsSeen() {
        unseenNotifications = 0
    }

    /** How often another channel was switched to: what's on screen for the one before reloads. */
    private(set) var switches = 0

    /** Acts as another of the account's channels (nil: its own), and reloads what depends on it. */
    func switchChannel(pageId: String?) async {
        await model.api.switchAccount(pageId: pageId)
        subscribedIds = []
        subscribedChannels = []
        subscriptionsLoaded = false
        switches += 1
        await refreshInfo()
        await refreshNotifications()
    }

    func loadSubscriptions() async {
        guard isSignedIn, let channels = try? await model.api.subscribedChannels() else { return }
        subscribedChannels = channels
        subscribedIds = Set(channels.map(\.id))
        subscriptionsLoaded = true
    }

    /** Subscribed to in KTube just now: listed without asking YouTube again. */
    func noteSubscribed(_ channel: ChannelItem) {
        subscribedIds.insert(channel.id)
        guard subscriptionsLoaded, !subscribedChannels.contains(where: { $0.id == channel.id }) else { return }
        subscribedChannels.append(channel)
        subscribedChannels.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    func signOut(quietly: Bool = false) async {
        Keychain.delete(Self.keychainKey)
        UserDefaults.standard.removeObject(forKey: Self.infoKey)
        UserDefaults.standard.removeObject(forKey: Self.refreshedKey)
        refresher?.stop()
        isSignedIn = false
        info = nil
        unseenNotifications = 0
        subscribedIds = []
        subscribedChannels = []
        subscriptionsLoaded = false
        await model.api.setSession(WebSession(gl: model.settings.settings.region))
        // Forget Google's cookies in the web view too.
        let store = WKWebsiteDataStore.default()
        await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
        if !quietly { model.messages.show("Signed out") }
    }

    // ------------------------------------------------------ cookie refresh --

    /** Once every twelve hours, let youtube.com refresh the session in the hidden web view. */
    func refreshCookiesIfDue() {
        guard isSignedIn, refresher == nil else { return }
        let last = UserDefaults.standard.double(forKey: Self.refreshedKey)
        guard Date().timeIntervalSince1970 - last > 12 * 3600 else { return }
        Task {
            let session = await model.api.session
            let refresher = CookieRefresher()
            self.refresher = refresher
            let cookies = await refresher.refresh(with: session)
            self.refresher = nil
            await Self.forgetGoogle()
            guard let cookies else { return }
            var updated = await model.api.session
            // Signed out, or in as someone else, while the page was loading.
            guard isSignedIn, updated.isSignedIn, updated.sameAccount(as: session) else { return }
            var changed = false
            for cookie in cookies where cookie.domain.hasSuffix("youtube.com") {
                if updated.cookies[cookie.name] != cookie.value, updated.cookies[cookie.name] != nil || cookie.name.contains("PSID") || cookie.name.contains("SID") {
                    updated.cookies[cookie.name] = cookie.value
                    changed = true
                }
            }
            if changed, updated.isSignedIn {
                await model.api.updateCookies(updated.cookies)
                Self.persist(await model.api.session)
            }
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.refreshedKey)
        }
    }
}

/** Opens youtube.com in an invisible web view, as Safari would, and reads the cookies back. */
@MainActor
final class CookieRefresher: NSObject, WKNavigationDelegate {
    private var webView: WKWebView?
    private var continuation: CheckedContinuation<[HTTPCookie]?, Never>?

    func refresh(with session: WebSession) async -> [HTTPCookie]? {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.mediaTypesRequiringUserActionForPlayback = .all
        let store = config.websiteDataStore.httpCookieStore
        // Hand the web view the newest cookies KTube has, so both agree.
        for (name, value) in session.cookies {
            let props: [HTTPCookiePropertyKey: Any] = [
                .name: name, .value: value, .domain: ".youtube.com", .path: "/",
                .expires: Date().addingTimeInterval(400 * 86400), .secure: "TRUE",
            ]
            if let cookie = HTTPCookie(properties: props) { await store.setCookie(cookie) }
        }
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: config)
        view.customUserAgent = BrowserIdentity.userAgent
        view.navigationDelegate = self
        webView = view
        view.load(URLRequest(url: URL(string: "https://www.youtube.com/")!))
        let result = await withCheckedContinuation { (c: CheckedContinuation<[HTTPCookie]?, Never>) in
            continuation = c
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                self.finish(nil)
            }
        }
        webView?.stopLoading()
        webView = nil
        return result
    }

    /** Signed out meanwhile: nothing to bring back. */
    func stop() {
        webView?.stopLoading()
        finish(nil)
    }

    private func finish(_ cookies: [HTTPCookie]?) {
        continuation?.resume(returning: cookies)
        continuation = nil
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            // Give the page's scripts a moment to rotate the cookies.
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            let cookies = await webView.configuration.websiteDataStore.httpCookieStore.allCookies()
            self.finish(cookies)
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in self.finish(nil) }
    }

    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in self.finish(nil) }
    }
}
