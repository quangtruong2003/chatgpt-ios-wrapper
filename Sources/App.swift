import SwiftUI
import UIKit
import WebKit
import Combine

@main
struct ChatGPTWrapperApp: App {
    @StateObject private var browser = Browser()
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup {
            ZStack {
                Color(white: 0.06).ignoresSafeArea()
                WebContainer(browser: browser)
            }
            .preferredColorScheme(.dark)
            .onAppear { browser.start() }
            .onChange(of: phase) { value in
                if value == .active { browser.recover() }
                else { browser.save() }
            }
        }
    }
}
struct WebContainer: UIViewRepresentable {
    let browser: Browser
    func makeUIView(context: Context) -> WKWebView { browser.webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
@MainActor
final class Browser: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    let webView: WKWebView
    private let home = URL(string: "https://chatgpt.com/")!
    private let defaults = UserDefaults.standard
    private var started = false
    private var terminated = false
    private var restoring: URL?
    private var observation: NSKeyValueObservation?
    private let routeKey = "lastChatGPTRoute"
    private let scrollKey = "lastChatGPTScroll"
    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        config.userContentController.addUserScript(WKUserScript(source: Self.banner, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.isOpaque = false
        webView.backgroundColor = UIColor(white: 0.06, alpha: 1)
        webView.scrollView.backgroundColor = webView.backgroundColor
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.keyboardDismissMode = .interactive
        webView.allowsBackForwardNavigationGestures = true
        observation = webView.observe(\.url, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async { self?.remember() }
        }
    }
    private static func route(_ url: URL?) -> URL? {
        guard let url, url.scheme == "https", url.host?.lowercased() == "chatgpt.com",
              var p = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        guard !p.path.hasPrefix("/auth"), !p.path.hasPrefix("/api"), !p.path.hasPrefix("/login") else { return nil }
        p.query = nil
        p.fragment = nil
        return p.url
    }
    private func last() -> URL? { Self.route(defaults.string(forKey: routeKey).flatMap(URL.init(string:))) }
    func start() {
        guard !started else { return }
        started = true
        restoring = last()
        webView.load(URLRequest(url: restoring ?? home))
    }
    private func remember() {
        guard let url = Self.route(webView.url) else { return }
        if defaults.string(forKey: routeKey) != url.absoluteString {
            defaults.removeObject(forKey: scrollKey)
            defaults.set(url.absoluteString, forKey: routeKey)
        }
    }
    func save() {
        guard let url = Self.route(webView.url) else { return }
        remember()
        webView.evaluateJavaScript(Self.scroller + "return s ? s.scrollTop : window.scrollY; })()") { [weak self] value, _ in
            guard let self, Self.route(self.webView.url) == url, let n = value as? NSNumber else { return }
            self.defaults.set(n.doubleValue, forKey: self.scrollKey)
        }
    }
    func recover() {
        guard started, terminated else { return }
        terminated = false
        let url = Self.route(webView.url) ?? last() ?? home
        restoring = url
        webView.load(URLRequest(url: url))
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        terminated = true
        if UIApplication.shared.applicationState == .active { recover() }
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        remember()
        guard let url = restoring, Self.route(webView.url) == url else { return }
        restoring = nil
        let y = defaults.double(forKey: scrollKey)
        guard y.isFinite, y > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard let self, Self.route(self.webView.url) == url else { return }
            self.webView.evaluateJavaScript(Self.scroller + "if(s) s.scrollTop=\(y); else window.scrollTo(0,\(y)); })()", completionHandler: nil)
        }
    }
    private static func internalURL(_ url: URL) -> Bool {
        guard url.scheme == "https", let h = url.host?.lowercased() else { return false }
        return h == "chatgpt.com" || h.hasSuffix(".chatgpt.com") || h == "openai.com" || h.hasSuffix(".openai.com")
    }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { decisionHandler(.cancel); return }
        if action.navigationType == .linkActivated && !Self.internalURL(url) {
            if ["https", "http", "mailto", "tel"].contains(url.scheme ?? "") { UIApplication.shared.open(url) }
            decisionHandler(.cancel); return
        }
        decisionHandler(["https", "http", "about", "blob", "data"].contains(url.scheme ?? "") ? .allow : .cancel)
    }
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard action.targetFrame == nil, let url = action.request.url else { return nil }
        if Self.internalURL(url) { webView.load(action.request) }
        else if ["https", "http", "mailto", "tel"].contains(url.scheme ?? "") { UIApplication.shared.open(url) }
        return nil
    }
    private static let scroller = """
    (() => {
      const s = Array.from(document.querySelectorAll('main,[role=main],main div,[role=main] div'))
        .filter(e=>e.clientHeight>100 && e.scrollHeight>e.clientHeight+50 && /auto|scroll/.test(getComputedStyle(e).overflowY))
        .sort((a,b)=>b.clientHeight-a.clientHeight)[0];
    """
    private static let banner = """
    (() => {
      const hide=()=>{
        for(const a of document.querySelectorAll('a[href*="apps.apple.com"],a[href^="itms-apps:"]')){
          if(!(a.getAttribute('href')||'').includes('6448311069'))continue;
          let n=a;
          for(let i=0;i<5&&n&&n!==document.body;i++,n=n.parentElement){
            const r=n.getBoundingClientRect(), p=getComputedStyle(n).position;
            if((p==='fixed'||p==='sticky'||n.getAttribute('role')==='banner')&&r.height>0&&r.height<180&&r.width>innerWidth*.5){
              n.style.setProperty('display','none','important');break;
            }
          }
        }
      };
      let pending=false;
      if(document.body) new MutationObserver(()=>{if(!pending){pending=true;requestAnimationFrame(()=>{pending=false;hide()})}}).observe(document.body,{childList:true,subtree:true});
      hide();
    })();
    """
}
