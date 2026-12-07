import SwiftUI
import UIKit
import WebKit

/**
 * The browser KTube's web views are, to Google: Safari on this iPhone (or,
 * on iPad, Safari on a Mac, as iPads present themselves). Nothing is added
 * to the page: no scripts, no extra headers, the default cookie store.
 */
enum BrowserIdentity {
    static var userAgent: String {
        if UIDevice.current.userInterfaceIdiom == .pad { return ClientProfile.safariUserAgent }
        let parts = UIDevice.current.systemVersion.split(separator: ".").map(String.init)
        let major = parts.first ?? "18"
        let minor = parts.count > 1 ? parts[1] : "0"
        let os = parts.joined(separator: "_")
        return "Mozilla/5.0 (iPhone; CPU iPhone OS \(os) like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(major).\(minor) Mobile/15E148 Safari/604.1"
    }

    /** youtube.com's own Sign in button leads here. */
    static let signInURL = URL(string: "https://accounts.google.com/ServiceLogin?service=youtube&uilel=3&passive=true&continue=https%3A%2F%2Fwww.youtube.com%2Fsignin%3Faction_handle_signin%3Dtrue%26app%3Ddesktop%26hl%3Den%26next%3Dhttps%253A%252F%252Fwww.youtube.com%252F&hl=en&ec=65620")!
}

/** Signing in on Google's own page. */
struct LoginView: View {
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var host = "accounts.google.com"
    @State private var progress: Double = 0
    @State private var finishing = false

    var body: some View {
        let c = theme.colors
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button("Cancel") { dismiss() }
                    .font(KFont.bodyLarge)
                    .foregroundStyle(c.accent)
                Spacer()
                HStack(spacing: 5) {
                    Image(systemName: "lock.fill").font(.system(size: 11, weight: .bold))
                    Text(host).font(KFont.labelLarge).lineLimit(1)
                }
                .foregroundStyle(c.ink2)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(Capsule().fill(c.glassStrong))
                Spacer()
                Color.clear.frame(width: 56, height: 1)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            ProgressView(value: progress)
                .tint(c.accent)
                .opacity(progress > 0 && progress < 1 ? 1 : 0)
            ZStack {
                SignInWebView(host: $host, progress: $progress) { cookies in
                    guard !finishing else { return }
                    finishing = true
                    Task {
                        await AppModel.shared.account.completeSignIn(cookies: cookies)
                        if AppModel.shared.account.isSignedIn {
                            dismiss()
                        } else {
                            finishing = false
                        }
                    }
                }
                if finishing {
                    VStack(spacing: 12) {
                        ProgressView().controlSize(.large)
                        Text("Signing in…").font(KFont.bodyMedium).foregroundStyle(c.ink2)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(c.background)
                }
            }
            Text("This is Google's sign-in page. Your password goes to Google only, never to KTube.")
                .font(KFont.labelSmall)
                .foregroundStyle(c.ink3)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
        }
        .background(c.background)
        .interactiveDismissDisabled(finishing)
    }
}

private struct SignInWebView: UIViewRepresentable {
    @Binding var host: String
    @Binding var progress: Double
    let signedIn: ([HTTPCookie]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = .all
        let view = WKWebView(frame: .zero, configuration: config)
        view.customUserAgent = BrowserIdentity.userAgent
        view.navigationDelegate = context.coordinator
        view.allowsBackForwardNavigationGestures = true
        context.coordinator.observe(view)
        view.load(URLRequest(url: BrowserIdentity.signInURL))
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        context.coordinator.parent = self
    }

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        view.stopLoading()
        view.navigationDelegate = nil
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var parent: SignInWebView
        private var observations: [NSKeyValueObservation] = []
        private var done = false

        init(_ parent: SignInWebView) {
            self.parent = parent
        }

        func observe(_ view: WKWebView) {
            observations = [
                view.observe(\.estimatedProgress, options: [.new]) { [weak self] view, _ in
                    let value = view.estimatedProgress
                    DispatchQueue.main.async { self?.parent.progress = value }
                },
                view.observe(\.url, options: [.new]) { [weak self] view, _ in
                    let host = view.url?.host ?? ""
                    DispatchQueue.main.async { if !host.isEmpty { self?.parent.host = host } }
                },
            ]
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = action.request.url, let scheme = url.scheme?.lowercased() else {
                decisionHandler(.cancel)
                return
            }
            // Pages that try to hand off to an app (intent:, vnd.youtube:) stay here.
            decisionHandler(scheme == "https" || scheme == "http" || scheme == "about" || scheme == "blob" ? .allow : .cancel)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            check(webView)
        }

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            check(webView)
        }

        /** Once youtube.com has the session's cookies, the sign-in is done. */
        private func check(_ webView: WKWebView) {
            guard !done, let host = webView.url?.host?.lowercased(), host.hasSuffix("youtube.com") else { return }
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
                guard let self, !self.done else { return }
                let youtube = cookies.filter { $0.domain.hasSuffix("youtube.com") }
                let names = Set(youtube.map(\.name))
                guard names.contains("SAPISID") || names.contains("__Secure-3PAPISID") else { return }
                self.done = true
                DispatchQueue.main.async { self.parent.signedIn(cookies) }
            }
        }
    }
}
