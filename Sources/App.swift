import SwiftUI
import UIKit
import WebKit
import Combine
import Network
import SafariServices
import AuthenticationServices

@main
struct ChatGPTWrapperApp: App {
    @StateObject private var browser = Browser()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            BrowserScreen(browser: browser, status: browser.status)
                .preferredColorScheme(.dark)
                .onAppear { browser.start() }
                .onChange(of: phase) { value in
                    if value == .active { browser.recover() }
                    else { browser.save() }
                }
        }
    }
}

@MainActor
final class BrowserStatus: ObservableObject {
    @Published var progress: Double?
    @Published var failure: String?
    @Published var download: DownloadedFile?
    @Published var notice: String?
    @Published var isOffline = false
}

struct DownloadedFile: Identifiable {
    let id = UUID()
    let url: URL
}

struct BrowserScreen: View {
    let browser: Browser
    @ObservedObject var status: BrowserStatus

    var body: some View {
        ZStack {
            Color(white: 0.06).ignoresSafeArea()
            WebContainer(browser: browser)
                // Keep the top safe area for the status bar, but let ChatGPT
                // use the bottom Home Indicator inset instead of wasting it as a blank gap.
                // The container-only region keeps keyboard avoidance intact.
                .ignoresSafeArea(.container, edges: .bottom)
                .accessibilityHidden(status.failure != nil)
            if let failure = status.failure {
                VStack(spacing: 16) {
                    Image(systemName: "wifi.exclamationmark")
                        .font(.system(size: 35, weight: .light))
                        .foregroundStyle(.secondary)
                    Text(NSLocalizedString("Unable to load page", comment: ""))
                        .font(.title3.weight(.semibold))
                    Text(failure)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button(NSLocalizedString("Try again", comment: "")) { browser.retry() }
                        .buttonStyle(.borderedProminent)
                        .tint(.white)
                        .foregroundStyle(.black)
                    Button(NSLocalizedString("Open ChatGPT home", comment: "")) { browser.openHome() }
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(28)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(white: 0.06))
            }
        }
        .overlay(alignment: .top) {
            VStack(spacing: 0) {
                if status.isOffline {
                    HStack(spacing: 8) {
                        Image(systemName: "wifi.slash")
                        Text(NSLocalizedString("No internet connection", comment: ""))
                            .font(.footnote.weight(.medium))
                        Spacer(minLength: 8)
                        Button(NSLocalizedString("Retry", comment: "")) { browser.retry() }
                            .font(.footnote.weight(.semibold))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.horizontal, 12)
                    .padding(.top, 6)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
                if let progress = status.progress {
                    GeometryReader { geometry in
                        Capsule()
                            .fill(Color.primary.opacity(0.8))
                            .frame(width: geometry.size.width * max(0.04, min(progress, 1)), height: 2)
                    }
                    .frame(height: 2)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: status.isOffline)
            .animation(.linear(duration: 0.12), value: status.progress)
        }
        .sheet(item: $status.download) { file in
            ShareSheet(url: file.url)
        }
        .alert("ChatGPT Web", isPresented: Binding(
            get: { status.notice != nil },
            set: { if !$0 { status.notice = nil } }
        )) {
            Button("OK", role: .cancel) { status.notice = nil }
        } message: {
            Text(status.notice ?? "")
        }
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in
            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
        }
        return controller
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}

struct WebContainer: UIViewRepresentable {
    let browser: Browser
    func makeUIView(context: Context) -> WKWebView { browser.webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

@MainActor
final class Browser: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate, WKScriptMessageHandler, ASWebAuthenticationPresentationContextProviding {
    let webView: WKWebView
    let status = BrowserStatus()
    private let home = URL(string: "https://chatgpt.com/")!
    private let defaults = UserDefaults.standard
    private let scriptBridge = WeakScriptMessageHandler()
    private let networkMonitor = NWPathMonitor()
    private let networkQueue = DispatchQueue(label: "com.quangtruong.chatgptweb.network")
    private var started = false
    private var terminated = false
    private var restoring: URL?
    private var observation: NSKeyValueObservation?
    private var progressObservation: NSKeyValueObservation?
    private var progressTask: DispatchWorkItem?
    private var activeNavigation: WKNavigation?
    private var failedURL: URL?
    private var recentTerminations: [Date] = []
    private var downloads: [ObjectIdentifier: URL] = [:]
    private var sharedBrowserSession: ASWebAuthenticationSession?
    private static let sharedBrowserCallbackScheme = "chatgptweb-auth"
    private let routeKey = "lastChatGPTRoute"
    private let scrollKey = "lastChatGPTScroll"

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        config.userContentController.add(scriptBridge, name: "chatWrapper")
        config.userContentController.addUserScript(WKUserScript(
            source: Self.pageScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        scriptBridge.target = self
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.isOpaque = false
        webView.backgroundColor = UIColor(white: 0.06, alpha: 1)
        webView.underPageBackgroundColor = webView.backgroundColor
        webView.scrollView.backgroundColor = webView.backgroundColor
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.keyboardDismissMode = .interactive
        webView.scrollView.decelerationRate = .normal
        webView.scrollView.alwaysBounceVertical = true
        let refreshControl = UIRefreshControl()
        refreshControl.tintColor = .secondaryLabel
        refreshControl.addTarget(self, action: #selector(refreshPage), for: .valueChanged)
        webView.scrollView.refreshControl = refreshControl
        webView.allowsBackForwardNavigationGestures = true
        observation = webView.observe(\.url, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async { self?.remember() }
        }
        networkMonitor.pathUpdateHandler = { [weak self] path in
            let offline = path.status != .satisfied
            DispatchQueue.main.async { self?.status.isOffline = offline }
        }
        networkMonitor.start(queue: networkQueue)
        progressObservation = webView.observe(\.estimatedProgress, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async {
                guard let self, let shown = self.status.progress else { return }
                let next = self.webView.estimatedProgress
                if abs(next - shown) >= 0.02 { self.status.progress = next }
            }
        }
    }

    private static func route(_ url: URL?) -> URL? {
        guard let url, url.scheme == "https", url.host?.lowercased() == "chatgpt.com",
              var p = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        // Save only normal ChatGPT routes, never authentication callbacks or query parameters.
        guard !p.path.hasPrefix("/auth"), !p.path.hasPrefix("/api"), !p.path.hasPrefix("/login") else { return nil }
        p.query = nil
        p.fragment = nil
        return p.url
    }
    private func last() -> URL? { Self.route(defaults.string(forKey: routeKey).flatMap(URL.init(string:))) }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "chatWrapper",
              message.frameInfo.isMainFrame,
              message.frameInfo.securityOrigin.host.lowercased() == "chatgpt.com",
              let body = message.body as? [String: Any],
              body["type"] as? String == "scroll",
              let path = body["path"] as? String,
              let y = body["y"] as? NSNumber,
              y.doubleValue.isFinite, y.doubleValue >= 0, y.doubleValue <= 10_000_000,
              let current = Self.route(webView.url), current.path == path else { return }
        defaults.set(y.doubleValue, forKey: scrollKey)
    }

    @objc private func refreshPage() {
        guard !status.isOffline else {
            webView.scrollView.refreshControl?.endRefreshing()
            status.notice = NSLocalizedString("You're offline. Check your connection and try again.", comment: "")
            return
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        webView.reload()
    }

    func start() {
        guard !started else { return }
        started = true
        restoring = last()
        load(restoring ?? home)
    }

    private func load(_ url: URL) {
        status.failure = nil
        failedURL = nil
        webView.load(URLRequest(url: url, cachePolicy: .useProtocolCachePolicy, timeoutInterval: 60))
    }

    func retry() {
        guard !status.isOffline else {
            status.notice = NSLocalizedString("You're offline. Check your connection and try again.", comment: "")
            return
        }
        recentTerminations.removeAll()
        terminated = false
        let url = failedURL ?? Self.route(webView.url) ?? last() ?? home
        restoring = Self.route(url) == last() ? last() : nil
        load(url)
    }

    func openHome() {
        recentTerminations.removeAll()
        terminated = false
        restoring = nil
        defaults.removeObject(forKey: scrollKey)
        defaults.removeObject(forKey: routeKey)
        load(home)
    }

    private func remember() {
        guard let url = Self.route(webView.url) else { return }
        if defaults.string(forKey: routeKey) != url.absoluteString {
            defaults.removeObject(forKey: scrollKey)
            defaults.set(url.absoluteString, forKey: routeKey)
        }
    }

    func save() {
        // No reload, no DOM snapshot of chat content, and no expensive scan while scrolling.
        guard !terminated, restoring == nil, !webView.isLoading,
              let url = Self.route(webView.url) else { return }
        remember()
        webView.evaluateJavaScript("window.__chatWrapper?.position() ?? window.scrollY") { [weak self] value, _ in
            guard let self, Self.route(self.webView.url) == url, let n = value as? NSNumber,
                  n.doubleValue.isFinite else { return }
            self.defaults.set(n.doubleValue, forKey: self.scrollKey)
        }
    }

    func recover() {
        guard started, terminated else { return }
        terminated = false
        let now = Date()
        recentTerminations = recentTerminations.filter { now.timeIntervalSince($0) < 30 }
        if recentTerminations.count >= 2 {
            failedURL = last() ?? home
            status.failure = NSLocalizedString("The web content stopped repeatedly. Try opening it again.", comment: "")
            return
        }
        recentTerminations.append(now)
        let url = Self.route(webView.url) ?? last() ?? home
        restoring = url
        load(url)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        stopProgress()
        activeNavigation = nil
        terminated = true
        if UIApplication.shared.applicationState == .active { recover() }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        activeNavigation = navigation
        status.failure = nil
        stopProgress()
        let task = DispatchWorkItem { [weak self] in
            guard let self, self.webView.isLoading else { return }
            self.status.progress = self.webView.estimatedProgress
        }
        progressTask = task
        // Fast loads need no indicator; avoid a distracting flash.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: task)
    }

    private func stopProgress() {
        progressTask?.cancel()
        progressTask = nil
        status.progress = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard activeNavigation === navigation else { return }
        stopProgress()
        webView.scrollView.refreshControl?.endRefreshing()
        remember()
        guard let url = restoring, Self.route(webView.url) == url else {
            restoring = nil
            return
        }
        restoring = nil
        let y = defaults.double(forKey: scrollKey)
        guard y.isFinite, y > 0 else { return }
        webView.evaluateJavaScript("window.__chatWrapper?.restore(\(y))", completionHandler: nil)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handleFailure(navigation, error)
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        handleFailure(navigation, error)
    }
    private func handleFailure(_ navigation: WKNavigation?, _ error: Error) {
        guard activeNavigation === navigation else { return }
        stopProgress()
        webView.scrollView.refreshControl?.endRefreshing()
        let err = error as NSError
        // User navigation and WebKit's handoff to a download are not page failures.
        if (err.domain == NSURLErrorDomain && err.code == NSURLErrorCancelled)
            || (err.domain == "WebKitErrorDomain" && err.code == 102) { return }
        failedURL = (err.userInfo[NSURLErrorFailingURLErrorKey] as? URL)
            .flatMap { Self.internalURL($0) ? $0 : nil } ?? last() ?? home
        status.failure = err.domain == NSURLErrorDomain && err.code == NSURLErrorNotConnectedToInternet
            ? NSLocalizedString("You're offline. Check your connection and try again.", comment: "")
            : NSLocalizedString("The page could not be loaded. Check your connection or try again.", comment: "")
    }

    private static func internalURL(_ url: URL) -> Bool {
        guard url.scheme == "https", let h = url.host?.lowercased() else { return false }
        return h == "chatgpt.com" || h.hasSuffix(".chatgpt.com")
            || h == "openai.com" || h.hasSuffix(".openai.com")
    }

    private static func usesSharedSafariSession(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        let sharedDomains = [
            "github.com", "facebook.com", "google.com", "appleid.apple.com",
            "microsoftonline.com", "live.com", "linkedin.com", "x.com", "twitter.com"
        ]
        if sharedDomains.contains(where: { host == $0 || host.hasSuffix("." + $0) }) {
            return true
        }

        let path = url.path.lowercased()
        let authPathMarkers = ["/login", "/log-in", "/signin", "/sign-in", "/oauth", "/authorize", "/auth/"]
        return authPathMarkers.contains(where: { path.contains($0) })
    }

    private func openSafariSheet(_ url: URL) {
        guard let root = presenter() else { return }

        let safari = SFSafariViewController(url: url)
        safari.dismissButtonStyle = .close
        safari.preferredBarTintColor = UIColor(white: 0.08, alpha: 1)
        safari.preferredControlTintColor = .white
        safari.modalPresentationStyle = .pageSheet

        if let sheet = safari.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.selectedDetentIdentifier = .large
            sheet.prefersGrabberVisible = true
            sheet.preferredCornerRadius = 22
            sheet.prefersScrollingExpandsWhenScrolledToEdge = true
        }

        root.present(safari, animated: true)
    }

    private func openSharedSafariSession(_ url: URL) {
        guard presenter() != nil else { return }

        let completion: ASWebAuthenticationSession.CompletionHandler = { [weak self] callbackURL, error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.sharedBrowserSession = nil

                if let error {
                    let nsError = error as NSError
                    let wasCancelled = nsError.domain == ASWebAuthenticationSessionError.errorDomain
                        && nsError.code == ASWebAuthenticationSessionError.canceledLogin.rawValue
                    if !wasCancelled {
                        self.status.notice = NSLocalizedString(
                            "The shared Safari session could not be completed.", comment: "")
                    }
                } else if callbackURL != nil {
                    // Never log or persist authentication callback URLs or tokens.
                }
            }
        }

        let session: ASWebAuthenticationSession
        if #available(iOS 17.0, *) {
            session = ASWebAuthenticationSession(
                url: url,
                callback: .customScheme(Self.sharedBrowserCallbackScheme),
                completionHandler: completion
            )
        } else {
            session = ASWebAuthenticationSession(
                url: url,
                callbackURLScheme: Self.sharedBrowserCallbackScheme,
                completionHandler: completion
            )
        }

        session.presentationContextProvider = self
        // Request the normal Safari browser session, not an isolated/private one.
        session.prefersEphemeralWebBrowserSession = false
        sharedBrowserSession = session

        if !session.start() {
            sharedBrowserSession = nil
            status.notice = NSLocalizedString(
                "The shared Safari session could not be started.", comment: "")
            // Preserve access to the link if Authentication Services is unavailable.
            openSafariSheet(url)
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        webView.window ?? presenter()?.view.window ?? UIWindow()
    }

    private func openExternal(_ url: URL) {
        let scheme = url.scheme?.lowercased() ?? ""

        if scheme == "https" || scheme == "http" {
            if Self.usesSharedSafariSession(url) {
                openSharedSafariSession(url)
            } else {
                openSafariSheet(url)
            }
            return
        }

        // Non-web links still use their native iOS handlers.
        if scheme == "mailto" || scheme == "tel" {
            UIApplication.shared.open(url)
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { decisionHandler(.cancel); return }
        if action.shouldPerformDownload {
            decisionHandler(.download)
            return
        }
        // Allow embedded HTTPS resources/frames, but don't display arbitrary top-level
        // websites without an address bar. Official email authentication stays in WebView.
        if action.targetFrame?.isMainFrame == false {
            decisionHandler(["https", "about", "blob", "data"].contains(url.scheme ?? "") ? .allow : .cancel)
            return
        }
        if Self.internalURL(url) || ["about", "blob"].contains(url.scheme ?? "") {
            decisionHandler(.allow)
        } else {
            if action.navigationType == .linkActivated { openExternal(url) }
            decisionHandler(.cancel)
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        let disposition = (response.response as? HTTPURLResponse)?
            .value(forHTTPHeaderField: "Content-Disposition")?.lowercased() ?? ""
        decisionHandler(!response.canShowMIMEType || disposition.hasPrefix("attachment") ? .download : .allow)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard action.targetFrame == nil, let url = action.request.url else { return nil }
        if Self.internalURL(url) { webView.load(action.request) }
        else { openExternal(url) }
        return nil
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        stopProgress()
        download.delegate = self
    }
    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        stopProgress()
        download.delegate = self
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        // A unique temporary directory avoids collisions and untrusted path traversal.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ChatGPTDownload-" + UUID().uuidString, isDirectory: true)
        let name = (suggestedFilename as NSString).lastPathComponent
        let safeName = name.isEmpty || name == "." || name == ".." ? "Download" : name
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent(safeName)
            downloads[ObjectIdentifier(download)] = url
            completionHandler(url)
        } catch {
            status.notice = NSLocalizedString("Could not prepare the download.", comment: "")
            completionHandler(nil)
        }
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let url = downloads.removeValue(forKey: ObjectIdentifier(download)) else { return }
        status.download = DownloadedFile(url: url)
    }
    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        if let url = downloads.removeValue(forKey: ObjectIdentifier(download)) {
            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
        }
        status.notice = NSLocalizedString("Download failed. Please try again.", comment: "")
    }

    private func presenter() -> UIViewController? {
        guard var root = webView.window?.rootViewController else { return nil }
        while let next = root.presentedViewController { root = next }
        return root
    }

    @available(iOS 15.0, *)
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        let host = origin.host.lowercased()
        let trusted = host == "chatgpt.com" || host.hasSuffix(".chatgpt.com")
            || host == "openai.com" || host.hasSuffix(".openai.com")
        decisionHandler(trusted ? .prompt : .deny)
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        guard let root = presenter() else { completionHandler(); return }
        let alert = UIAlertController(title: "ChatGPT Web", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
        root.present(alert, animated: true)
    }
    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        guard let root = presenter() else { completionHandler(false); return }
        let alert = UIAlertController(title: "ChatGPT Web", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(false) })
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
        root.present(alert, animated: true)
    }

    private static let pageScript = """
    (() => {
      if (location.hostname !== 'chatgpt.com') return;
      let scroller = null, touched = false, scrollPath = location.pathname;
      const touch = () => { touched = true; };
      addEventListener('pointerdown', touch, {passive:true, capture:true});
      addEventListener('touchstart', touch, {passive:true, capture:true});
      addEventListener('wheel', touch, {passive:true, capture:true});

      let scrollSaveTimer = null;
      addEventListener('scroll', () => {
        if (scrollSaveTimer !== null) clearTimeout(scrollSaveTimer);
        scrollSaveTimer = setTimeout(() => {
          const el = find();
          const y = el ? el.scrollTop : window.scrollY;
          try {
            window.webkit?.messageHandlers?.chatWrapper?.postMessage({
              type: 'scroll', path: location.pathname, y
            });
          } catch (_) {}
        }, 500);
      }, {passive:true, capture:true});
      addEventListener('scroll', e => {
        const t = e.target;
        if (scrollPath !== location.pathname) { scroller = null; scrollPath = location.pathname; }
        if (t instanceof Element && t.closest('main,[role=main]')) scroller = t;
      }, {passive:true, capture:true});
      const find = () => {
        if (scrollPath === location.pathname && scroller?.isConnected && scroller.scrollHeight > scroller.clientHeight + 1) return scroller;
        const root = document.querySelector('main,[role=main]');
        if (!root) return document.scrollingElement;
        if (root.scrollHeight > root.clientHeight + 1 && /auto|scroll/.test(getComputedStyle(root).overflowY)) return root;
        const nodes = root.querySelectorAll('[class*="overflow-y"],[data-testid*="scroll"]');
        let best = null;
        for (const n of nodes) {
          if (n.clientHeight > 100 && n.scrollHeight > n.clientHeight + 1 &&
              /auto|scroll/.test(getComputedStyle(n).overflowY) &&
              (!best || n.clientHeight > best.clientHeight)) best = n;
        }
        return best || document.scrollingElement;
      };
      window.__chatWrapper = {
        position: () => find()?.scrollTop || 0,
        restore: y => {
          const path = location.pathname;
          let attempts = 0;
          const apply = () => {
            if (touched || path !== location.pathname || attempts++ >= 8) return;
            const el = find();
            if (el && el.scrollHeight - el.clientHeight >= y - 2) {
              el.scrollTop = y;
              return;
            }
            setTimeout(apply, 300);
          };
          apply();
        }
      };

      // Inspect only newly added nodes containing the actual App Store listing.
      // Avoid full-page querySelectorAll + layout reads on each streaming token.
      const selector = 'a[href*="apps.apple.com"][href*="6448311069"],a[href^="itms-apps:"][href*="6448311069"]';
      const hide = a => {
        let n = a;
        for (let i=0;i<5 && n && n!==document.body;i++,n=n.parentElement) {
          const p = getComputedStyle(n).position;
          if (p !== 'fixed' && p !== 'sticky' && n.getAttribute('role') !== 'banner') continue;
          const r = n.getBoundingClientRect();
          if (r.height > 0 && r.height < 180 && r.width > innerWidth*.5) {
            n.style.setProperty('display','none','important'); break;
          }
        }
      };
      const inspect = node => {
        if (!(node instanceof Element)) return;
        if (node.matches(selector)) hide(node);
        else if (node.childElementCount) node.querySelectorAll(selector).forEach(hide);
      };
      const boot = () => {
        if (!document.body) return;
        document.body.querySelectorAll(selector).forEach(hide);
        const pending = new Set();
        let scheduled = false;
        new MutationObserver(records => {
          for (const r of records) {
            for (const n of r.addedNodes) {
              if (n instanceof Element && pending.size < 64) pending.add(n);
            }
          }
          if (!pending.size || scheduled) return;
          scheduled = true;
          setTimeout(() => {
            scheduled = false;
            for (const n of pending) if (n.isConnected) inspect(n);
            pending.clear();
          }, 200);
        }).observe(document.body, {childList:true, subtree:true});
      };
      if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', boot, {once:true});
      else boot();
    })();
    """
}
