import AppKit
import WebKit

@MainActor
final class SignInWindowController: NSObject, WKNavigationDelegate, WKUIDelegate, NSWindowDelegate {
    nonisolated static let safariUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    private static let sessionCookieName = "WorkosCursorSessionToken"

    private var window: NSWindow?
    private var webView: WKWebView?
    private var pollTimer: Timer?
    private var silentTimeoutTimer: Timer?
    private var onTokenCaptured: ((String) -> Void)?
    private var silentContinuation: CheckedContinuation<String?, Never>?
    private var isSilentMode = false
    private var didCapture = false
    private var isValidating = false
    private var rejectedTokens: Set<String> = []
    private let usageService = UsageService()

    func present(onTokenCaptured: @escaping (String) -> Void) {
        if isSilentMode {
            finishSilentSignIn(token: nil)
        }

        self.onTokenCaptured = onTokenCaptured

        if let existing = window {
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        didCapture = false
        isValidating = false
        rejectedTokens = []

        // Remove only the old session token. The rest of the app's web data is kept,
        // so an existing SSO / identity-provider session can be reused silently.
        removeStaleSessionCookies { [weak self] in
            self?.openWindow()
        }
    }

    /// Attempts to silently obtain a fresh session token in a hidden WKWebView
    /// using any existing SSO/IdP cookies, without showing a window.
    func attemptSilentSignIn(timeout: TimeInterval = 12) async -> String? {
        guard window == nil else { return nil }
        if isSilentMode {
            finishSilentSignIn(token: nil)
        }

        isSilentMode = true
        didCapture = false
        isValidating = false
        rejectedTokens = []

        return await withCheckedContinuation { continuation in
            self.silentContinuation = continuation
            self.removeStaleSessionCookies { [weak self] in
                guard let self, self.isSilentMode else { return }
                self.startSilentWebView(timeout: timeout)
            }
        }
    }

    private func startSilentWebView(timeout: TimeInterval) {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()

        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 520, height: 700), configuration: config)
        webView.customUserAgent = Self.safariUserAgent
        webView.navigationDelegate = self
        webView.uiDelegate = self
        self.webView = webView

        if let url = URL(string: "https://cursor.com/dashboard") {
            webView.load(URLRequest(url: url))
        }

        startPollingForSessionCookie()

        silentTimeoutTimer?.invalidate()
        silentTimeoutTimer = Timer.scheduledTimer(withTimeInterval: timeout, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.finishSilentSignIn(token: nil)
            }
        }
    }

    private func finishSilentSignIn(token: String?) {
        silentTimeoutTimer?.invalidate()
        silentTimeoutTimer = nil
        pollTimer?.invalidate()
        pollTimer = nil
        webView?.stopLoading()
        webView = nil
        isSilentMode = false

        let continuation = silentContinuation
        silentContinuation = nil
        continuation?.resume(returning: token)
    }

    private func openWindow() {
        if window != nil { return }

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()

        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 520, height: 700), configuration: config)
        webView.customUserAgent = Self.safariUserAgent
        webView.navigationDelegate = self
        webView.uiDelegate = self
        self.webView = webView

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 700),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Sign in to Cursor"
        window.contentView = webView
        window.center()
        window.isReleasedWhenClosed = false
        window.delegate = self
        self.window = window

        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)

        if let url = URL(string: "https://cursor.com/dashboard") {
            webView.load(URLRequest(url: url))
        }

        startPollingForSessionCookie()
    }

    func close() {
        pollTimer?.invalidate()
        pollTimer = nil
        window?.close()
        window = nil
        webView = nil
    }

    // Handle SSO popups (target="_blank" / window.open) by loading them in the same WebView
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
            webView.load(URLRequest(url: url))
        }
        return nil
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            self.checkForSessionCookie()
        }
    }

    nonisolated func windowWillClose(_ notification: Notification) {
        Task { @MainActor in
            self.pollTimer?.invalidate()
            self.pollTimer = nil
            self.window = nil
            self.webView = nil
        }
    }

    private func startPollingForSessionCookie() {
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.checkForSessionCookie()
            }
        }
    }

    /// True for cursor.com pages that are not part of the login flow.
    private func isOnCursorAppPage(_ url: URL?) -> Bool {
        guard let url,
              let host = url.host?.lowercased(),
              host == "cursor.com" || host == "www.cursor.com" else {
            return false
        }
        let path = url.path.lowercased()
        return !path.contains("/login") && !path.contains("/auth")
    }

    private func checkForSessionCookie() {
        guard !didCapture, !isValidating, let webView else { return }
        guard isOnCursorAppPage(webView.url) else { return }

        webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
            let candidates = cookies
                .filter { $0.name == Self.sessionCookieName && !$0.value.isEmpty }
                .map { $0.value }
            guard !candidates.isEmpty else { return }

            Task { @MainActor [weak self] in
                await self?.validateCandidates(candidates)
            }
        }
    }

    /// Only a token that the usage API accepts is saved. Anything else keeps the window open.
    private func validateCandidates(_ candidates: [String]) async {
        guard !didCapture, !isValidating else { return }
        isValidating = true
        defer { isValidating = false }

        for token in candidates where !rejectedTokens.contains(token) {
            let isValid = await usageService.validateToken(token)
            guard !didCapture else { return }

            if isValid {
                didCapture = true
                if isSilentMode {
                    finishSilentSignIn(token: token)
                } else {
                    close()
                    onTokenCaptured?(token)
                }
                return
            }
            rejectedTokens.insert(token)
        }
    }

    private func removeStaleSessionCookies(then completion: @escaping () -> Void) {
        let store = WKWebsiteDataStore.default().httpCookieStore
        store.getAllCookies { cookies in
            let stale = cookies.filter { $0.name == Self.sessionCookieName }
            let group = DispatchGroup()
            for cookie in stale {
                group.enter()
                store.delete(cookie) { group.leave() }
            }
            group.notify(queue: .main) {
                Task { @MainActor in
                    completion()
                }
            }
        }
    }

    static func clearWebCookies() {
        let store = WKWebsiteDataStore.default().httpCookieStore
        store.getAllCookies { cookies in
            for cookie in cookies where cookie.domain.contains("cursor.com") {
                store.delete(cookie)
            }
        }
    }
}
