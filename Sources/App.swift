import SwiftUI
import UIKit
import WebKit
import Combine
import Network
import SafariServices
import AVFoundation
import QuickLook
import UniformTypeIdentifiers
import ImageIO
import OSLog
import CoreImage
import CoreVideo
import PhotosUI

@main
struct ChatGPTWrapperApp: App {
    @StateObject private var browser = Browser()
    @Environment(\.scenePhase) private var phase

    private static var toolbarUITest: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("--toolbar-ui-test")
        #else
        return false
        #endif
    }

    var body: some Scene {
        WindowGroup {
            BrowserScreen(browser: browser, status: browser.status)
                .preferredColorScheme(.dark)
                .onAppear {
                    #if DEBUG
                    if Self.toolbarUITest {
                        browser.loadToolbarUITestFixture()
                        return
                    }
                    #endif
                    browser.start()
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                    browser.releaseIdleResources()
                }
                .onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification).receive(on: RunLoop.main)) { _ in
                    browser.handleMediaPowerChange()
                }
                .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange).receive(on: RunLoop.main)) { _ in
                    browser.handleMediaPowerChange()
                }
                .onChange(of: phase) { value in
                    guard !Self.toolbarUITest else { return }
                    switch value {
                    case .active:
                        browser.recover()
                    case .inactive:
                        browser.handleSceneInactive()
                    case .background:
                        browser.handleSceneBackground()
                    @unknown default:
                        browser.save()
                    }
                }
        }
    }
}

struct BrowserNotice: Identifiable, Equatable {
    enum Kind: Equatable { case info, warning, error }
    let id = UUID()
    let text: String
    let kind: Kind
}

@MainActor
final class BrowserStatus: ObservableObject {
    @Published var progress: Double?
    @Published var failure: String?
    @Published var download: DownloadedFile?
    @Published var showDownloads = false
    @Published var showSettings = false
    @Published var toolbarSettings = ToolbarConfiguration()
    @Published var checkingForUpdates = false
    @Published var downloadCount = 0
    @Published var downloadProgress: Double?
    @Published var imageLoading = false
    @Published var canGoBack = false
    @Published var canGoForward = false
    @Published var capturingScreenshot = false
    @Published var pasting = false
    @Published var canCancelDownloads = false
    @Published var notice: BrowserNotice?
    @Published var isOffline = false
}

struct DownloadedFile: Identifiable {
    let id = UUID()
    let url: URL
}

struct BrowserScreen: View {
    let browser: Browser
    @ObservedObject var status: BrowserStatus
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func noticeSymbol(_ kind: BrowserNotice.Kind) -> String {
        switch kind {
        case .info: return "info.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.circle.fill"
        }
    }

    private func noticeTint(_ kind: BrowserNotice.Kind) -> Color {
        switch kind {
        case .info: return .secondary
        case .warning: return .yellow
        case .error: return .red
        }
    }

    private var bannerTransition: AnyTransition {
        reduceMotion
            ? .opacity
            : .asymmetric(
                insertion: .move(edge: .top).combined(with: .opacity),
                removal: .move(edge: .top).combined(with: .opacity)
            )
    }

    private var bannerAnimation: Animation {
        reduceMotion ? .easeOut(duration: 0.14) : .spring(response: 0.30, dampingFraction: 0.92)
    }

    var body: some View {
        ZStack {
            Color(white: 0.06).ignoresSafeArea()
            WebContainer(browser: browser, canBack: status.canGoBack, canForward: status.canGoForward, capturing: status.capturingScreenshot, pasting: status.pasting, toolbarSettings: status.toolbarSettings)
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
                    Button(NSLocalizedString("New chat", comment: "")) { browser.openHome() }
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(28)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(white: 0.06))
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: reduceMotion ? 0.12 : 0.18), value: status.failure != nil)
        .overlay(alignment: .top) {
            if status.progress != nil || status.isOffline || status.imageLoading ||
                status.downloadCount > 0 || status.download != nil || status.notice != nil {
            VStack(spacing: 0) {
                if let progress = status.progress {
                    GeometryReader { geometry in
                        Capsule()
                            .fill(Color.primary.opacity(0.85))
                            .frame(width: geometry.size.width * max(0.04, min(progress, 1)), height: 2)
                    }
                    .frame(height: 2)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .transition(.opacity)
                }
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
                    .shadow(color: .black.opacity(0.26), radius: 10, y: 4)
                    .padding(.horizontal, 12)
                    .padding(.top, 6)
                    .transition(bannerTransition)
                }
                if let notice = status.notice {
                    HStack(spacing: 10) {
                        Image(systemName: noticeSymbol(notice.kind))
                            .foregroundStyle(noticeTint(notice.kind))
                        Text(notice.text)
                            .font(.footnote.weight(.medium))
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        Button { browser.dismissNotice() } label: {
                            Image(systemName: "xmark")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(6)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(NSLocalizedString("Dismiss", comment: "")))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .shadow(color: .black.opacity(0.28), radius: 12, y: 4)
                    .padding(.horizontal, 12)
                    .padding(.top, 6)
                    .gesture(
                        DragGesture(minimumDistance: 12)
                            .onEnded { value in
                                if value.translation.height < -14 && abs(value.translation.height) > abs(value.translation.width) {
                                    browser.dismissNotice()
                                }
                            }
                    )
                    .transition(bannerTransition)
                }
                if status.imageLoading {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(NSLocalizedString("Opening image…", comment: "")).font(.footnote.weight(.medium))
                    }
                    .padding(12)
                    .background(.regularMaterial, in: Capsule())
                    .shadow(color: .black.opacity(0.24), radius: 10, y: 4)
                    .padding(.top, 6)
                    .allowsHitTesting(false)
                    .transition(bannerTransition)
                }
                if status.downloadCount > 0 {
                    HStack(spacing: 10) {
                        if let fraction = status.downloadProgress {
                            ProgressView(value: fraction)
                                .frame(width: 72)
                        } else {
                            ProgressView()
                        }
                        Text(NSLocalizedString("Downloading file…", comment: ""))
                            .font(.footnote.weight(.medium))
                        Spacer(minLength: 4)
                        if let fraction = status.downloadProgress {
                            Text(fraction, format: .percent.precision(.fractionLength(0)))
                                .font(.caption.monospacedDigit())
                        }
                        if status.canCancelDownloads {
                            Button { browser.cancelActiveDownloads() } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 21))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text(NSLocalizedString("Cancel downloads", comment: "")))
                        }
                    }
                    .padding(12)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .shadow(color: .black.opacity(0.28), radius: 12, y: 4)
                    .padding(.horizontal, 12)
                    .padding(.top, 6)
                    .transition(bannerTransition)
                }
                if let file = status.download {
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(NSLocalizedString("Download complete", comment: ""))
                                .font(.footnote.weight(.semibold))
                            Text(file.url.lastPathComponent)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Button(NSLocalizedString("Open", comment: "")) {
                            browser.openDownloadedFile(file)
                        }
                        .font(.footnote.weight(.semibold))
                        Button {
                            browser.shareDownloadedFile(file)
                        } label: {
                            Image(systemName: "square.and.arrow.up")
                                .font(.footnote.weight(.semibold))
                                .padding(6)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(NSLocalizedString("Share", comment: "")))
                        Button { status.download = nil } label: {
                            Image(systemName: "xmark")
                                .font(.caption.weight(.semibold))
                                .padding(6)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(NSLocalizedString("Dismiss", comment: "")))
                    }
                    .padding(12)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .shadow(color: .black.opacity(0.28), radius: 12, y: 4)
                    .padding(.horizontal, 12)
                    .padding(.top, 6)
                    .gesture(
                        DragGesture(minimumDistance: 12)
                            .onEnded { value in
                                if value.translation.height < -14 && abs(value.translation.height) > abs(value.translation.width) {
                                    status.download = nil
                                }
                            }
                    )
                    .transition(bannerTransition)
                }
            }
            .animation(bannerAnimation, value: status.isOffline)
            .animation(bannerAnimation, value: status.notice)
            .animation(bannerAnimation, value: status.imageLoading)
            .animation(bannerAnimation, value: status.downloadCount > 0)
            .animation(bannerAnimation, value: status.download?.id)
            .animation(.linear(duration: 0.12), value: status.progress)
            .allowsHitTesting(status.isOffline || status.download != nil || status.canCancelDownloads || status.notice != nil)
            }
        }
        .sheet(isPresented: $status.showDownloads) {
            DownloadsScreen(browser: browser, latestDownload: status.download?.id)
        }
        .sheet(isPresented: $status.showSettings) {
            ToolbarSettingsScreen(browser: browser, status: status)
        }
    }
}

private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}

private final class DialogCompletion<Value> {
    private let lock = NSLock()
    private var handler: ((Value) -> Void)?
    private let fallback: Value

    init(fallback: Value, handler: @escaping (Value) -> Void) {
        self.fallback = fallback
        self.handler = handler
    }

    func complete(_ value: Value) {
        lock.lock()
        let callback = handler
        handler = nil
        lock.unlock()
        callback?(value)
    }

    deinit {
        if let callback = handler {
            let value = fallback
            if Thread.isMainThread {
                callback(value)
            } else {
                DispatchQueue.main.async { callback(value) }
            }
        }
    }
}

struct WebContainer: UIViewRepresentable {
    let browser: Browser
    let canBack: Bool
    let canForward: Bool
    let capturing: Bool
    let pasting: Bool
    let toolbarSettings: ToolbarConfiguration

    func makeUIView(context: Context) -> BrowserSurfaceView {
        let surface = BrowserSurfaceView(webView: browser.webView, configuration: toolbarSettings)
        surface.reload = { [weak browser] in browser?.reloadFromControl() }
        surface.back = { [weak browser] in browser?.goBackFromControl() }
        surface.forward = { [weak browser] in browser?.goForwardFromControl() }
        surface.screenshot = { [weak browser, weak surface] in
            browser?.captureFromControl(sourceRect: surface?.screenshotAnchorRect)
        }
        surface.pickPhotos = { [weak browser, weak surface] in
            browser?.openPhotoPickerFromControl(on: surface)
        }
        surface.findOnPage = { [weak browser] in browser?.findOnPageFromControl() }
        surface.openDownloads = { [weak browser] in browser?.openDownloadsHub() }
        surface.openHome = { [weak browser] in browser?.openHome() }
        surface.openTemporaryChat = { [weak browser] in browser?.openTemporaryChat() }
        surface.scrollToEdge = { [weak browser] edge in browser?.scrollConversation(to: edge) }
        surface.openResponseList = { [weak browser] in browser?.openResponseList() }
        surface.copyChatLink = { [weak browser] in browser?.copyCurrentChatLink() }
        surface.openSettings = { [weak browser] in browser?.openSettings() }
        surface.dockedModeChanged = { [weak browser] docked in browser?.syncDockedModeFromControl(docked) }
        surface.paste = { [weak browser, weak surface] in
            surface?.revealComposerForAttachment()
            browser?.pasteFromControl()
        }
        surface.composerVisibilityChanged = { [weak browser] hidden in browser?.setComposerHidden(hidden) }
        surface.clipboardBegin = { [weak browser, weak surface] in
            guard let surface else { return false }
            return browser?.beginClipboardPicker(on: surface) ?? false
        }
        surface.clipboardEnd = { [weak browser, weak surface] index in
            if index != nil { surface?.revealComposerForAttachment() }
            browser?.finishClipboardPicker(index: index)
        }
        surface.cameraPrewarm = { [weak browser] in browser?.prewarmQuickCameraIfAuthorized() }
        surface.cameraZoom = { [weak browser] factor in browser?.zoomQuickCamera(factor) }
        surface.cameraBegin = { [weak browser, weak surface] in
            guard let surface else { return false }
            return browser?.beginQuickCamera(on: surface) ?? false
        }
        surface.cameraEnd = { [weak browser] capture in browser?.finishQuickCamera(capture: capture) }
        surface.cameraPreviewLiveChanged = { [weak browser] live in browser?.handleCameraPreviewLiveChanged(live) }
        browser.toolbarSurface = surface
        surface.syncDockGeometry()
        return surface
    }

    func updateUIView(_ surface: BrowserSurfaceView, context: Context) {
        surface.applyConfiguration(toolbarSettings)
        surface.updateAvailability(canBack: canBack, canForward: canForward, capturing: capturing, pasting: pasting)
    }
}

@MainActor
final class Browser: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate, WKScriptMessageHandler, PHPickerViewControllerDelegate, UIAdaptivePresentationControllerDelegate {
    let webView: WKWebView
    let status = BrowserStatus()
    private let toolbarSettingsStore = ToolbarSettingsPersistence()
    let home = URL(string: "https://chatgpt.com/")!
    private let temporaryChatHome = URL(string: "https://chatgpt.com/?temporary-chat=true")!
    private let session = ConversationSession(defaults: .standard)
    private let scriptBridge = WeakScriptMessageHandler()
    private var composerHidden = false
    weak var toolbarSurface: BrowserSurfaceView?

    func setComposerHidden(_ hidden: Bool) {
        composerHidden = hidden
        if hidden { webView.endEditing(true) }
        webView.evaluateJavaScript("window.__nativeComposerVisibility?.(\(hidden ? "true" : "false"))", completionHandler: nil)
    }
    private let networkMonitor = NWPathMonitor()
    private let networkQueue = DispatchQueue(label: "com.quangtruong.chatgptweb.network")
    private var reconnectPending = false
    var started = false
    private var terminated = false
    private var restoring: URL?
    private var navigationRevision = 0
    private var pendingHomeRequest: UUID?
    private var observation: NSKeyValueObservation?
    private var progressObservation: NSKeyValueObservation?
    private var backObservation: NSKeyValueObservation?
    private var forwardObservation: NSKeyValueObservation?
    #if DEBUG
    var navigationFixtureDirectory: URL?
    var downloadsFixtureDirectory: URL?
    #endif
    private var progressTask: DispatchWorkItem?
    private var activeNavigation: WKNavigation?
    private var failedURL: URL?
    private var recentTerminations: [Date] = []
    private var downloads: [ObjectIdentifier: URL] = [:]
    private var activeDownloads: [ObjectIdentifier: WKDownload] = [:]
    private var downloadObservers: [ObjectIdentifier: NSKeyValueObservation] = [:]
    private var downloadProgressUpdatePending = false
    private var startingDownloads = 0
    private var cancellingDownloads: Set<ObjectIdentifier> = []
    private var recentDownloadRequests: [URL: Date] = [:]
    private var lastExternalURL: URL?
    private var pendingImageID: String?
    private var lastExternalOpenAt = Date.distantPast
    private var noticeDismissTask: Task<Void, Never>?
    private let tapFeedback = UIImpactFeedbackGenerator(style: .light)
    private let performanceLogger = Logger(subsystem: "com.quangtruong.chatgptweb", category: "Performance")
    private var lastHapticAt = Date.distantPast
    private var pendingMediaRequests: [AVMediaType: Task<Bool, Never>] = [:]
    private var isAwaitingMediaPermission: Bool { !pendingMediaRequests.isEmpty }

    func showNotice(_ key: String, kind: BrowserNotice.Kind = .error) {
        let text = NSLocalizedString(key, comment: "")
        noticeDismissTask?.cancel()
        let notice = BrowserNotice(text: text, kind: kind)
        status.notice = notice
        if UIAccessibility.isVoiceOverRunning {
            UIAccessibility.post(notification: .announcement, argument: text)
        }
        let duration: UInt64 = UIAccessibility.isVoiceOverRunning ? 5_500_000_000 : 3_600_000_000
        let id = notice.id
        noticeDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: duration)
            guard !Task.isCancelled, let self, self.status.notice?.id == id else { return }
            self.status.notice = nil
        }
    }

    func dismissNotice() {
        noticeDismissTask?.cancel()
        noticeDismissTask = nil
        status.notice = nil
    }

    func handleSceneInactive() {
        // System TCC ("Allow Camera") and pasteboard ("Allow Paste") prompts
        // temporarily transition scenePhase to .inactive; keep in-flight paste
        // and permission requests alive, while releasing an active camera stream.
        if !isAwaitingMediaPermission {
            cancelQuickCamera()
        }
        releaseIdleResources()
        save()
    }

    func handleSceneBackground() {
        cancelClipboardPicker()
        cancelQuickCamera()
        cancelScreenshot()
        cancelPaste()
        save()
        releaseIdleResources()
    }

    override init() {
        let config = WKWebViewConfiguration()
        #if DEBUG
        // Isolate simulator fixtures from previous WebKit tests and real logins.
        config.websiteDataStore = ProcessInfo.processInfo.arguments.contains("--toolbar-ui-test") ? .nonPersistent() : .default()
        #else
        config.websiteDataStore = .default()
        #endif
        config.allowsInlineMediaPlayback = true
        config.allowsAirPlayForMediaPlayback = true
        config.allowsPictureInPictureMediaPlayback = true
        config.userContentController.add(scriptBridge, name: "chatWrapper")
        config.userContentController.addUserScript(WKUserScript(
            source: WebScripts.page, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        config.userContentController.addUserScript(WKUserScript(
            source: WebScripts.composerVisibility, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        config.userContentController.addUserScript(WKUserScript(
            source: WebScripts.dockGeometry, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        var initialSettings = toolbarSettingsStore.load()
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--toolbar-ui-test") &&
           !ProcessInfo.processInfo.arguments.contains("--toolbar-layout-ui-test") &&
           !ProcessInfo.processInfo.arguments.contains("--toolbar-settings-ui-test") {
            initialSettings.docked = false
        }
        #endif
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--response-navigation-ui-test") {
            initialSettings = ToolbarConfiguration(actions: [.previousResponse, .scrollBottom], docked: true)
        }
        #endif
        status.toolbarSettings = initialSettings
        scriptBridge.target = self
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.isFindInteractionEnabled = true
        #if DEBUG
        if #available(iOS 16.4, *) { webView.isInspectable = true }
        #endif
        // The wrapper has an opaque dark backing. Avoid alpha-compositing an
        // otherwise full-screen WebKit surface over the SwiftUI background.
        webView.isOpaque = true
        webView.backgroundColor = UIColor(white: 0.06, alpha: 1)
        webView.underPageBackgroundColor = webView.backgroundColor
        webView.scrollView.backgroundColor = webView.backgroundColor
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.keyboardDismissMode = .interactive
        webView.scrollView.decelerationRate = .normal
        // ChatGPT is a SPA with nested scroll containers. A root refresh
        // control and forced bounce compete with WebKit's inner pan gestures.
        // Keep WebKit's normal scroll arbitration; reload remains in the toolbar.
        webView.scrollView.alwaysBounceVertical = false
        webView.scrollView.refreshControl = nil
        webView.allowsBackForwardNavigationGestures = true
        observation = webView.observe(\.url, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.navigationRevision &+= 1
                self.remember()
                self.refreshHistoryAvailability()
                if let route = self.clipboardRoute, Self.attachmentRoute(self.webView.url) != route {
                    self.cancelClipboardPicker()
                }
                if let route = self.cameraRoute, Self.attachmentRoute(self.webView.url) != route {
                    self.cancelQuickCamera()
                }
            }
        }
        backObservation = webView.observe(\.canGoBack, options: [.initial, .new]) { [weak self] _, _ in
            DispatchQueue.main.async {
                self?.refreshHistoryAvailability()
            }
        }
        forwardObservation = webView.observe(\.canGoForward, options: [.initial, .new]) { [weak self] _, _ in
            DispatchQueue.main.async {
                self?.refreshHistoryAvailability()
            }
        }
        networkMonitor.pathUpdateHandler = { [weak self] path in
            let offline = path.status != .satisfied
            DispatchQueue.main.async {
                guard let self, self.status.isOffline != offline else { return }
                let wasOffline = self.status.isOffline
                self.status.isOffline = offline
                // Automatically recover from the full-screen failure state when connectivity
                // returns; never reload an already-loaded live conversation.
                if wasOffline && !offline && self.status.failure != nil {
                    if UIApplication.shared.applicationState == .active {
                        self.retry()
                    } else {
                        self.reconnectPending = true
                    }
                }
            }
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

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        let origin = message.frameInfo.securityOrigin
        guard message.name == "chatWrapper",
              message.frameInfo.isMainFrame,
              origin.protocol == "https",
              origin.host.lowercased() == "chatgpt.com",
              let body = message.body as? [String: Any],
              let type = body["type"] as? String else { return }

        switch type {
        case "composerGeometry":
            guard let x = body["x"] as? NSNumber, let width = body["width"] as? NSNumber,
                  let viewportWidth = body["viewportWidth"] as? NSNumber,
                  let viewportHeight = body["viewportHeight"] as? NSNumber,
                  let trailingSpace = body["trailingSpace"] as? NSNumber else { return }
            toolbarSurface?.receiveComposerGeometry(x: x.doubleValue, width: width.doubleValue,
                viewportWidth: viewportWidth.doubleValue, viewportHeight: viewportHeight.doubleValue,
                trailingSpace: trailingSpace.doubleValue)

        case "scroll":
            guard !webView.isLoading, !terminated, restoring == nil,
                  let current = ConversationSession.route(webView.url) else { return }
            recordScrollSnapshot(body, for: current)

        case "download":
            guard let raw = body["url"] as? String, raw.utf8.count <= 16_384,
                  let url = URL(string: raw), Self.directDownloadURL(url) else { return }
            startFileDownload(URLRequest(url: url))

        case "openURL":
            guard let raw = body["url"] as? String, raw.utf8.count <= 16_384,
                  let url = URL(string: raw), ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
                  url.host != nil, url.user == nil, url.password == nil,
                  !Self.internalURL(url) else { return }
            if Self.oauthNavigationURL(url, from: webView.url) {
                webView.load(URLRequest(url: url))
            } else if Self.directDownloadURL(url) {
                startFileDownload(URLRequest(url: url))
            } else {
                openExternal(url)
            }

        case "imageLoading":
            guard let id = body["id"] as? String, id.count <= 80 else { return }
            pendingImageID = id
            status.imageLoading = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
                guard let self, self.pendingImageID == id else { return }
                self.pendingImageID = nil
                self.status.imageLoading = false
            }

        case "imageFailed":
            guard let id = body["id"] as? String, pendingImageID == id else { return }
            pendingImageID = nil
            status.imageLoading = false

        case "imagePreview":
            guard let id = body["id"] as? String, pendingImageID == id else { return }
            pendingImageID = nil
            status.imageLoading = false
            guard let encoded = body["base64"] as? String, encoded.utf8.count <= 22_369_624 else {
                showNotice("Unable to preview this image.")
                return
            }
            Task { @MainActor [weak self] in
                guard let self else { return }
                do {
                    let file = try await Task.detached(priority: .userInitiated) {
                        try ImagePreviewFile.create(base64: encoded)
                    }.value
                    guard let root = self.presenter(), root.viewIfLoaded?.window != nil,
                          !(root is QLPreviewController), !root.isBeingDismissed else {
                        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
                        self.showNotice("Unable to preview this image.")
                        return
                    }
                    guard QLPreviewController.canPreview(file as NSURL) else {
                        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
                        self.showNotice("Unable to preview this image.")
                        return
                    }
                    let preview = NativeImagePreviewController(file: file)
                    preview.modalPresentationStyle = .fullScreen
                    root.present(preview, animated: true)
                    self.playTapFeedback()
                } catch {
                    self.showNotice("Unable to preview this image.")
                }
            }

        case "haptic":
            playTapFeedback()

        case "copyImage":
            guard let encoded = body["base64"] as? String, encoded.utf8.count <= 22_369_624 else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                let validated: (Data, String)? = await Task.detached(priority: .userInitiated) {
                    guard let data = Data(base64Encoded: encoded),
                          let type = ImagePreviewFile.validatedType(for: data) else { return nil }
                    return (data, type.identifier)
                }.value
                guard let validated else { return }
                UIPasteboard.general.setItems([[validated.1: validated.0]])
                self.playTapFeedback()
            }

        case "copy":
            guard let text = body["text"] as? String,
                  !text.isEmpty, text.utf8.count <= 1_000_000 else { return }
            if let html = body["html"] as? String,
               !html.isEmpty, html.utf8.count <= 1_000_000 {
                UIPasteboard.general.setItems([[
                    UTType.utf8PlainText.identifier: Data(text.utf8),
                    UTType.html.identifier: Data(html.utf8)
                ]])
            } else {
                UIPasteboard.general.string = text
            }
            playTapFeedback()

        case "share":
            var textItems: [Any] = []
            if let text = body["text"] as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               text.utf8.count <= 1_000_000 {
                textItems.append(text)
            }
            if let rawURL = body["url"] as? String, rawURL.utf8.count <= 16_384,
               let url = URL(string: rawURL),
               ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
               url.host != nil {
                textItems.append(url)
            }
            if textItems.isEmpty,
               let title = body["title"] as? String,
               !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               title.utf8.count <= 4_096 {
                textItems.append(title)
            }
            if let rawFiles = body["files"] as? [[String: Any]], !rawFiles.isEmpty {
                guard rawFiles.count <= 4 else {
                    showNotice("Unable to open the share menu. Please try again.")
                    return
                }
                let specs: [ImagePreviewFile.SharedFilePayload] = rawFiles.compactMap { item in
                    guard let base64 = item["base64"] as? String else { return nil }
                    let name = (item["name"] as? String) ?? "Shared"
                    let mime = (item["mime"] as? String) ?? "application/octet-stream"
                    return ImagePreviewFile.SharedFilePayload(name: name, mime: mime, base64: base64)
                }
                guard specs.count == rawFiles.count else {
                    showNotice("Unable to open the share menu. Please try again.")
                    return
                }
                let baseItems = textItems
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    guard let staged = await Task.detached(priority: .userInitiated, operation: {
                        ImagePreviewFile.stageSharedFiles(specs)
                    }).value else {
                        self.showNotice("Unable to open the share menu. Please try again.")
                        return
                    }
                    self.presentShareSheet(items: staged.urls + baseItems, cleanupFolder: staged.folder)
                }
                return
            }
            guard !textItems.isEmpty else { return }
            presentShareSheet(items: textItems)

        default:
            return
        }
    }

    private func presentShareSheet(items: [Any], sourceRect: CGRect? = nil, cleanupFolder: URL? = nil) {
        guard !items.isEmpty else {
            if let cleanupFolder { try? FileManager.default.removeItem(at: cleanupFolder) }
            return
        }
        DispatchQueue.main.async { [weak self] in
            guard let self else {
                if let cleanupFolder { try? FileManager.default.removeItem(at: cleanupFolder) }
                return
            }
            guard let root = self.presenter(), root.viewIfLoaded?.window != nil else {
                if let cleanupFolder { try? FileManager.default.removeItem(at: cleanupFolder) }
                self.showNotice("Unable to open the share menu. Please try again.")
                return
            }

            let activity = UIActivityViewController(activityItems: items, applicationActivities: nil)
            if let popover = activity.popoverPresentationController {
                if let sourceRect, !sourceRect.isEmpty, self.webView.bounds.intersects(sourceRect),
                   self.webView.window === root.view.window, root.presentingViewController == nil {
                    popover.sourceView = self.webView
                    popover.sourceRect = sourceRect
                    popover.permittedArrowDirections = .any
                } else {
                    popover.sourceView = root.view
                    popover.sourceRect = CGRect(
                        x: root.view.bounds.midX,
                        y: root.view.bounds.midY,
                        width: 1,
                        height: 1
                    )
                    popover.permittedArrowDirections = []
                }
            }
            activity.completionWithItemsHandler = { [weak self] _, _, _, error in
                if let cleanupFolder { try? FileManager.default.removeItem(at: cleanupFolder) }
                guard error != nil else { return }
                DispatchQueue.main.async {
                    self?.showNotice("Unable to complete sharing. Please try again.")
                }
            }
            root.present(activity, animated: true)
        }
    }

    private func playTapFeedback() {
        guard status.toolbarSettings.hapticsEnabled else { return }
        let now = Date()
        guard now.timeIntervalSince(lastHapticAt) >= 0.08 else { return }
        lastHapticAt = now
        tapFeedback.impactOccurred()
        tapFeedback.prepare()
    }

    var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
    }

    func openSettings() {
        guard !status.pasting, !status.capturingScreenshot,
              cameraToken == nil, clipboardToken == nil, photoPickerToken == nil else { return }
        status.showSettings = true
    }

    func updateToolbarSettings(_ mutate: (inout ToolbarConfiguration) -> Void) {
        var next = status.toolbarSettings
        mutate(&next)
        next = ToolbarConfiguration(
            actions: next.actions,
            docked: next.docked,
            dockedComposerGap: next.dockedComposerGap,
            panelOpacity: next.panelOpacity,
            hapticsEnabled: next.hapticsEnabled,
            fastCameraCapture: next.fastCameraCapture
        )
        guard next != status.toolbarSettings else { return }
        status.toolbarSettings = next
        toolbarSettingsStore.save(next)
        if cameraToken == nil { releaseIdleResources() }
    }

    func syncDockedModeFromControl(_ docked: Bool) {
        guard status.toolbarSettings.docked != docked else { return }
        var next = status.toolbarSettings
        next.docked = docked
        status.toolbarSettings = next
        toolbarSettingsStore.save(next)
    }

    func openTemporaryChat() {
        recentTerminations.removeAll()
        terminated = false
        restoring = nil
        webView.endEditing(true)
        load(temporaryChatHome)
    }

    func scrollConversation(to edge: String) {
        guard status.failure == nil, !terminated,
              ["top", "bottom", "previousResponse"].contains(edge) else { return }
        if edge == "previousResponse" {
            let revision = navigationRevision
            webView.evaluateJavaScript("window.__chatWrapper?.previousResponse?.()") { [weak self] result, error in
                guard let self, self.navigationRevision == revision else { return }
                if let error {
                    self.performanceLogger.error("Sent message bridge error: \(error.localizedDescription, privacy: .private)")
                    self.showNotice("Unable to locate a sent message. Please try again.", kind: .warning)
                } else if let result = result as? String {
                    self.performanceLogger.info("Sent message result: \(result, privacy: .public)")
                    if result == "not-found" || result == "blocked" {
                        self.showNotice("Unable to locate a sent message. Please try again.", kind: .warning)
                    }
                } else {
                    self.showNotice("Unable to locate a sent message. Please try again.", kind: .warning)
                }
            }
        } else {
            webView.evaluateJavaScript("window.__chatWrapper?.scrollToEdge?.('\(edge)')", completionHandler: nil)
        }
    }

    func openResponseList() {
        guard status.failure == nil, !terminated, interaction.isIdle,
              let route = webView.url, Self.internalURL(route),
              let root = presenter(), root.presentedViewController == nil else { return }
        let revision = navigationRevision
        webView.evaluateJavaScript("window.__chatWrapper?.responseList?.()") { [weak self, weak root] result, error in
            guard let self, let root, self.navigationRevision == revision,
                  self.webView.url == route, self.interaction.isIdle,
                  root.viewIfLoaded?.window != nil, root.presentedViewController == nil,
                  !root.isBeingDismissed else { return }
            guard error == nil, let payload = result as? [String: Any],
                  let ticket = payload["ticket"] as? String,
                  let items = payload["items"] as? [[String: Any]], !items.isEmpty else {
                self.showNotice("Unable to locate a sent message. Please try again.", kind: .warning)
                return
            }
            let entries = items.compactMap { item -> ResponseListEntry? in
                guard let index = item["index"] as? Int, let preview = item["preview"] as? String else { return nil }
                return ResponseListEntry(index: index, preview: String(preview.prefix(241)),
                                         hasAttachment: item["hasAttachment"] as? Bool ?? false)
            }
            guard !entries.isEmpty else { return }
            let picker = ResponseListController(entries: entries, choose: { [weak self] index in
                guard let self, self.navigationRevision == revision, self.webView.url == route else { return }
                self.webView.callAsyncJavaScript(
                    "return window.__chatWrapper?.selectResponse?.(ticket,index)",
                    arguments: ["ticket": ticket, "index": index], in: nil, in: .page
                ) { [weak self] result in
                    guard let self, self.navigationRevision == revision else { return }
                    if case .success(let value) = result, value as? String == "jumped" { return }
                    self.showNotice("Unable to locate a sent message. Please try again.", kind: .warning)
                }
            }, clear: { [weak self] in
                guard let self, self.navigationRevision == revision, self.webView.url == route else { return }
                self.webView.callAsyncJavaScript("return window.__chatWrapper?.clearResponseList?.(ticket)",
                    arguments: ["ticket": ticket], in: nil, in: .page, completionHandler: nil)
            })
            let nav = UINavigationController(rootViewController: picker)
            nav.modalPresentationStyle = .pageSheet
            if let sheet = nav.sheetPresentationController {
                let count = entries.count
                if count < 8 && !root.traitCollection.preferredContentSizeCategory.isAccessibilityCategory {
                    let compact = UISheetPresentationController.Detent.Identifier("sentMessagesCompact")
                    sheet.detents = [.custom(identifier: compact) { context in
                        min(context.maximumDetentValue * 0.85, max(180, 90 + CGFloat(count) * 70))
                    }, .large()]
                    sheet.selectedDetentIdentifier = compact
                } else {
                    sheet.detents = [.medium(), .large()]
                    sheet.selectedDetentIdentifier = .large
                }
                sheet.prefersGrabberVisible = true
            }
            root.present(nav, animated: true)
        }
    }

    func copyCurrentChatLink() {
        guard let url = webView.url, ["https", "http"].contains(url.scheme?.lowercased() ?? "") else {
            showNotice("Unable to copy chat link.", kind: .warning)
            return
        }
        UIPasteboard.general.string = url.absoluteString
        if status.toolbarSettings.hapticsEnabled {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
        showNotice("Chat link copied.", kind: .info)
    }

    func checkForUpdates() async {
        guard !status.checkingForUpdates else { return }
        status.checkingForUpdates = true
        defer { status.checkingForUpdates = false }
        let currentVersion = appVersion
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--update-available-ui-test") {
            let demoUpdate = AppReleaseUpdate(
                version: "9.9.9",
                tagName: "v9.9.9",
                releaseNotes: "Performance and toolbar improvements.",
                releasePageURL: URL(string: "https://github.com/quangtruong2003/chatgpt-ios-wrapper/releases/tag/v9.9.9")!,
                ipaDownloadURL: URL(string: "https://github.com/quangtruong2003/chatgpt-ios-wrapper/releases/download/v9.9.9/ChatGPTWeb-unsigned.ipa")!
            )
            presentNativeUpdateAlert(outcome: .updateAvailable(demoUpdate))
            return
        }
        #endif
        var request = URLRequest(url: AppUpdateChecker.latestReleaseAPIURL,
                                 cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: 12)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("ChatGPTWeb/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                presentUpdateCheckErrorAlert()
                return
            }
            let outcome = try AppUpdateChecker.parseLatestRelease(data: data, currentVersion: currentVersion)
            presentNativeUpdateAlert(outcome: outcome)
        } catch {
            presentUpdateCheckErrorAlert()
        }
    }

    private func presentNativeUpdateAlert(outcome: UpdateCheckOutcome) {
        guard let root = presenter(), root.viewIfLoaded?.window != nil, !root.isBeingDismissed else { return }
        switch outcome {
        case .updateAvailable(let update):
            let header = String(format: NSLocalizedString("Version %@ is available (you have %@).", comment: ""),
                                update.version, appVersion)
            let message = update.releaseNotes.isEmpty ? header : "\(header)\n\n\(update.releaseNotes)"
            let alert = UIAlertController(
                title: NSLocalizedString("Update Available", comment: ""),
                message: message,
                preferredStyle: .alert
            )
            alert.addAction(UIAlertAction(title: NSLocalizedString("Later", comment: ""), style: .cancel))
            let downloadAction = UIAlertAction(title: NSLocalizedString("Download", comment: ""), style: .default) { [weak self] _ in
                guard let self else { return }
                self.status.showSettings = false
                if let ipaURL = update.ipaDownloadURL {
                    self.startFileDownload(URLRequest(url: ipaURL))
                } else {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                        self?.openExternal(update.releasePageURL)
                    }
                }
            }
            alert.addAction(downloadAction)
            alert.preferredAction = downloadAction
            root.present(alert, animated: true)

        case .upToDate(let current, _):
            let alert = UIAlertController(
                title: NSLocalizedString("You're Up to Date", comment: ""),
                message: String(format: NSLocalizedString("ChatGPT Web %@ is the latest version.", comment: ""), current),
                preferredStyle: .alert
            )
            alert.addAction(UIAlertAction(title: NSLocalizedString("OK", comment: ""), style: .default))
            root.present(alert, animated: true)
        }
    }

    private func presentUpdateCheckErrorAlert() {
        guard let root = presenter(), root.viewIfLoaded?.window != nil, !root.isBeingDismissed else { return }
        let alert = UIAlertController(
            title: NSLocalizedString("Update Check Failed", comment: ""),
            message: NSLocalizedString("Could not check for updates. Check your connection and try again.", comment: ""),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: NSLocalizedString("OK", comment: ""), style: .default))
        root.present(alert, animated: true)
    }

    private func refreshHistoryAvailability() {
        let back = webView.canGoBack
        let forward = webView.canGoForward
        if status.canGoBack != back { status.canGoBack = back }
        if status.canGoForward != forward { status.canGoForward = forward }
    }

    func goBackFromControl() {
        guard webView.canGoBack else { return }
        webView.endEditing(true)
        _ = webView.goBack()
    }

    func goForwardFromControl() {
        guard webView.canGoForward else { return }
        webView.endEditing(true)
        _ = webView.goForward()
    }

    func findOnPageFromControl() {
        guard status.failure == nil, !terminated, webView.window != nil else { return }
        webView.findInteraction?.presentFindNavigator(showingReplace: false)
    }

    // Attachment operations use a canonical web route, including temporary-chat
    // mode. Do not compare decoded URL.path to an encoded JS pathname.
    private static func attachmentRoute(_ url: URL?) -> URL? {
        guard let route = ConversationSession.route(url),
              var components = URLComponents(url: route, resolvingAgainstBaseURL: false) else { return nil }
        if components.percentEncodedPath.isEmpty { components.percentEncodedPath = "/" }
        if let url, let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
           let temporary = items.first(where: { $0.name == "temporary-chat" }) {
            components.queryItems = [temporary]
        }
        return components.url
    }

    private var interaction = ToolbarInteractionState()
    private var screenshotToken: UUID?
    private var clipboardRoute: URL?
    private weak var clipboardSurface: BrowserSurfaceView?
    private var clipboardProviders: [NSItemProvider] = []
    private var clipboardToken: UUID?
    private var clipboardChangeCount = 0
    private var clipboardPreviewTask: Task<Void, Never>?
    private var pasteTask: Task<Void, Never>?
    private var pasteToken: UUID?
    private var photoPickerToken: UUID?
    private var photoPickerRoute: URL?
    private weak var photoPickerSurface: BrowserSurfaceView?
    private weak var activePhotoPicker: PHPickerViewController?
    private var cameraIdleReleaseTask: Task<Void, Never>?

    private enum AttachmentSource { case clipboard, photos }

    private func makePhotoPicker() -> PHPickerViewController {
        var configuration = PHPickerConfiguration()
        configuration.filter = .images
        configuration.selectionLimit = 12
        configuration.preferredAssetRepresentationMode = .compatible
        let picker = PHPickerViewController(configuration: configuration)
        picker.modalPresentationStyle = .pageSheet
        return picker
    }

    func openPhotoPickerFromControl(on surface: BrowserSurfaceView?) {
        guard interaction.isIdle, !status.pasting, cameraToken == nil, clipboardToken == nil,
              photoPickerToken == nil else { return }
        guard let route = Self.attachmentRoute(webView.url), status.failure == nil, !terminated else {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            showNotice("Unable to attach photos right now.")
            return
        }
        guard let root = presenter(), root.viewIfLoaded?.window != nil, !root.isBeingDismissed,
              !root.isBeingPresented, root.presentedViewController == nil else {
            showNotice("Unable to open Photos. Please try again.")
            return
        }
        let token = UUID()
        guard interaction.beginPhotoPicker(token: token) else { return }
        photoPickerToken = token
        photoPickerRoute = route
        photoPickerSurface = surface
        let began = ProcessInfo.processInfo.systemUptime
        // On-demand only: loading a hidden picker can launch the Photos
        // remote service and retain its resources while the user is chatting.
        releaseIdleResources()
        let picker = makePhotoPicker()
        activePhotoPicker = picker
        picker.delegate = self
        picker.presentationController?.delegate = self
        root.present(picker, animated: true) { [weak self, weak picker] in
            guard let self, let picker, self.activePhotoPicker === picker else { return }
            picker.presentationController?.delegate = self
            let elapsed = Int((ProcessInfo.processInfo.systemUptime - began) * 1000)
            self.performanceLogger.info("Photos presentation=\(elapsed, privacy: .public) ms")
        }
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        guard activePhotoPicker === picker, let token = photoPickerToken, let route = photoPickerRoute else { return }
        activePhotoPicker = nil
        picker.dismiss(animated: true)
        let surface = photoPickerSurface
        photoPickerToken = nil
        photoPickerRoute = nil
        photoPickerSurface = nil
        guard !results.isEmpty else {
            interaction.finish(token: token)
            return
        }
        guard Self.attachmentRoute(webView.url) == route, !terminated, status.failure == nil else {
            interaction.finish(token: token)
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            showNotice("Page changed. Paste again in the intended chat.", kind: .warning)
            return
        }
        let pasteToken = UUID()
        guard interaction.transitionPhotoPickerToPaste(pickerToken: token, pasteToken: pasteToken) else {
            interaction.finish(token: token)
            return
        }
        surface?.revealComposerForAttachment()
        let providers = results.map(\.itemProvider)
        runAttachmentDelivery(providers: providers, route: route, pasteToken: pasteToken, source: .photos)
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        if let picker = presentationController.presentedViewController as? PHPickerViewController,
           activePhotoPicker === picker {
            cancelPhotoPicker()
        }
    }

    func cancelPhotoPicker() {
        guard let token = photoPickerToken else { return }
        let picker = activePhotoPicker
        activePhotoPicker = nil
        photoPickerToken = nil
        photoPickerRoute = nil
        photoPickerSurface = nil
        interaction.finish(token: token)
        if let picker, picker.presentingViewController != nil, !picker.isBeingDismissed {
            picker.dismiss(animated: true)
        }
    }

    func beginClipboardPicker(on surface: BrowserSurfaceView) -> Bool {
        guard !status.pasting, cameraToken == nil, clipboardToken == nil,
              let route = Self.attachmentRoute(webView.url), status.failure == nil, !terminated else {
            surface.hideClipboardPicker()
            return false
        }
        let token = UUID()
        guard interaction.beginClipboard(token: token) else {
            surface.hideClipboardPicker()
            return false
        }
        clipboardToken = token
        clipboardSurface = surface
        clipboardRoute = route
        let preparationStartedAt = ProcessInfo.processInfo.systemUptime
        let board = UIPasteboard.general
        let providers = ClipboardPayload.providersForPasteboard(board)
        clipboardChangeCount = board.changeCount
        let preparationMS = Int((ProcessInfo.processInfo.systemUptime - preparationStartedAt) * 1000)
        performanceLogger.info("Clipboard picker preparation=\(preparationMS, privacy: .public) ms items=\(providers.count, privacy: .public)")
        // An iOS paste permission alert may cancel the gesture during access.
        guard clipboardToken == token, interaction.owns(token) else {
            cancelClipboardPicker()
            return false
        }
        clipboardProviders = providers
        let choices = providers.enumerated().map { ClipboardPayload.describe($0.element, index: $0.offset) }
        surface.showClipboardPicker(choices)
        guard clipboardToken == token,
              interaction.markClipboardPickerReady(token: token) else {
            cancelClipboardPicker()
            return false
        }
        clipboardPreviewTask = Task { @MainActor [weak self] in
            let previewStartedAt = ProcessInfo.processInfo.systemUptime
            // Load previews sequentially, rather than decoding all images at
            // once. Selection does not depend on previews being ready.
            for (index, provider) in providers.enumerated() {
                guard !Task.isCancelled, let self, self.clipboardToken == token,
                      self.interaction.owns(token) else { return }
                let choice = await ClipboardPayload.preview(provider, choice: choices[index])
                guard !Task.isCancelled, self.clipboardToken == token,
                      self.interaction.owns(token) else { return }
                self.clipboardSurface?.updateClipboardChoice(index, choice: choice)
            }
            guard let self, self.clipboardToken == token else { return }
            let elapsed = Int((ProcessInfo.processInfo.systemUptime - previewStartedAt) * 1000)
            self.performanceLogger.info("Clipboard previews prepared=\(elapsed, privacy: .public) ms items=\(providers.count, privacy: .public)")
        }
        return true
    }

    func finishClipboardPicker(index: Int?) {
        guard let token = clipboardToken,
              interaction.current == .clipboardPicking(token),
              let index, clipboardProviders.indices.contains(index),
              let route = clipboardRoute,
              Self.attachmentRoute(webView.url) == route,
              UIPasteboard.general.changeCount == clipboardChangeCount,
              UIApplication.shared.applicationState == .active,
              !status.pasting, cameraToken == nil, !terminated, status.failure == nil else {
            cancelClipboardPicker()
            return
        }
        let provider = clipboardProviders[index]
        cancelClipboardPicker()
        pasteProviders([provider], route: route)
    }

    func cancelClipboardPicker() {
        let token = clipboardToken
        clipboardToken = nil
        clipboardRoute = nil
        clipboardPreviewTask?.cancel()
        clipboardPreviewTask = nil
        clipboardProviders.removeAll()
        clipboardSurface?.hideClipboardPicker()
        clipboardSurface = nil
        if let token { interaction.finish(token: token) }
    }

    func pasteFromControl() {
        guard interaction.isIdle, !status.pasting, cameraToken == nil, clipboardToken == nil else { return }
        guard let route = Self.attachmentRoute(webView.url), status.failure == nil, !terminated else {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            showNotice("Unable to paste into the message field.")
            return
        }
        // Access the clipboard only in response to this button press.
        pasteProviders(ClipboardPayload.providersForPasteboard(UIPasteboard.general), route: route)
    }

    private func pasteProviders(_ providers: [NSItemProvider], route: URL, source: AttachmentSource = .clipboard) {
        guard interaction.isIdle, !status.pasting,
              Self.attachmentRoute(webView.url) == route, !terminated, status.failure == nil else { return }
        let token = UUID()
        guard interaction.beginPaste(token: token) else { return }
        runAttachmentDelivery(providers: providers, route: route, pasteToken: token, source: source)
    }

    private func runAttachmentDelivery(providers: [NSItemProvider], route: URL, pasteToken token: UUID, source: AttachmentSource) {
        pasteToken = token
        status.pasting = true
        pasteTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.pasteToken == token {
                    self.pasteToken = nil
                    self.pasteTask = nil
                    self.status.pasting = false
                    self.interaction.finish(token: token)
                }
            }
            do {
                let payload = try await ClipboardPayload.read(providers)
                guard !Task.isCancelled, self.pasteToken == token,
                      self.interaction.owns(token),
                      Self.attachmentRoute(self.webView.url) == route, !self.terminated else { return }
                try await self.deliverClipboardPayload(payload, route: route)
            } catch let failure as ClipboardPayload.Failure {
                guard self.pasteToken == token, !Task.isCancelled else { return }
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                switch (source, failure) {
                case (.clipboard, .unavailable):
                    self.showNotice("Clipboard is empty or paste access was denied.", kind: .warning)
                case (.clipboard, .tooLarge):
                    self.showNotice("Clipboard exceeds the paste limit (16 MB of files or 1 MB of text). Use the attachment menu for larger files.", kind: .warning)
                case (.clipboard, .unsupported):
                    self.showNotice("Clipboard content could not be read or pasted.", kind: .error)
                case (.photos, .tooLarge):
                    self.showNotice("Selected photos exceed the attachment limit (16 MB).", kind: .warning)
                case (.photos, .unavailable), (.photos, .unsupported):
                    self.showNotice("Could not attach the selected photos.", kind: .error)
                }
            } catch {
                guard self.pasteToken == token, !Task.isCancelled else { return }
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                if source == .photos {
                    self.showNotice("Could not attach the selected photos.", kind: .error)
                } else {
                    self.showNotice("Clipboard content could not be read or pasted.", kind: .error)
                }
            }
        }
    }

    func cancelPaste() {
        guard let token = pasteToken else { return }
        pasteToken = nil
        pasteTask?.cancel()
        pasteTask = nil
        status.pasting = false
        interaction.finish(token: token)
    }

    private func deliverClipboardPayload(_ payload: ClipboardPayload.Payload, route: URL) async throws {
        guard Self.attachmentRoute(webView.url) == route, !terminated, status.failure == nil else { return }
        let startedAt = ProcessInfo.processInfo.systemUptime
        defer {
            let elapsed = Int((ProcessInfo.processInfo.systemUptime - startedAt) * 1000)
            performanceLogger.info("Clipboard bridge handoff=\(elapsed, privacy: .public) ms")
        }
        let result: Any = try await withCheckedThrowingContinuation { continuation in
            webView.callAsyncJavaScript(
                """
                const sameRoute = () => location.origin === 'https://chatgpt.com' &&
                    location.pathname === path &&
                    (new URLSearchParams(location.search).get('temporary-chat') ?? '') === temporary;
                if (!sameRoute()) return 'page-changed';
                // A new document can be between navigation and script injection.
                // Retry only before handing bytes to the bridge, never after dispatch.
                for (let attempt=0; attempt<20; attempt++) {
                    if (!sameRoute()) return 'page-changed';
                    if (typeof window.__chatWrapper?.pasteClipboard === 'function')
                        return await window.__chatWrapper.pasteClipboard(text, files);
                    await new Promise(resolve=>setTimeout(resolve,50));
                }
                return 'bridge-unavailable';
                """,
                arguments: ["path": URLComponents(url: route, resolvingAgainstBaseURL: false)?.percentEncodedPath ?? "/",
                            "temporary": URLComponents(url: route, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "temporary-chat" })?.value ?? "",
                            "text": payload.text, "files": payload.files],
                in: nil, in: .page
            ) { result in continuation.resume(with: result) }
        }
        // Paste never interrupts focus with a modal alert; non-modal top banners
        // explain actionable failures while keeping successful/forwarded handoffs silent.
        switch result as? String {
        case "ok":
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        case "files-forwarded":
            break
        case "partial":
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            showNotice("Some clipboard content could not be pasted.", kind: .warning)
        case "files-rejected":
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            showNotice("ChatGPT did not accept these attachments. Use the attachment menu.", kind: .error)
        case "page-changed":
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            showNotice("Page changed. Paste again in the intended chat.", kind: .warning)
        default:
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            showNotice("Unable to paste into the message field.", kind: .error)
        }
    }

    // The attempt token prevents delayed permission/capture callbacks from
    // attaching a photo to another chat, or capturing after a cancelled hold.
    private var cameraToken: UUID?
    private var cameraRoute: URL?
    private weak var cameraSurface: BrowserSurfaceView?
    private var quickCamera: QuickCameraCapture?
    private var cameraStartedAt: TimeInterval = 0
    private let cameraLogger = Logger(subsystem: "com.quangtruong.chatgptweb", category: "QuickCamera")
    private var cameraReady = false
    private var cameraRunning = false
    private var cameraCapturing = false
    private var cameraOrientation: AVCaptureVideoOrientation = .portrait
    private var cameraReadyTimeoutTask: Task<Void, Never>?
    #if DEBUG
    private var cameraTestZoom: CGFloat = 1
    #endif

    /// Warm the stopped AVCaptureSession graph once camera access is already granted.
    /// Does not activate the sensor or show a privacy indicator.
    func prewarmQuickCameraIfAuthorized() {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if args.contains("--toolbar-ui-test") || args.contains("--quick-camera-ui-test") || args.contains("--quick-camera-denied-ui-test") {
            return
        }
        #endif
        guard UIApplication.shared.applicationState == .active, interaction.isIdle,
              currentMediaPowerPolicy.allowsSpeculativeWarmup,
              AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { return }
        let camera = quickCamera ?? QuickCameraCapture()
        quickCamera = camera
        scheduleCameraIdleRelease()
        guard toolbarSurface?.hasPreparedCameraPreviewLayer(session: camera.session) != true else { return }
        camera.prewarm(preferFastStartup: status.toolbarSettings.fastCameraCapture) { [weak self, weak camera] in
            guard let self, let camera, self.quickCamera === camera, self.interaction.isIdle,
                  UIApplication.shared.applicationState == .active,
                  self.currentMediaPowerPolicy.allowsSpeculativeWarmup else { return }
            self.toolbarSurface?.prepareCameraPreviewLayer(session: camera.session)
        }
    }

    func beginQuickCamera(on surface: BrowserSurfaceView) -> Bool {
        guard interaction.isIdle, cameraToken == nil, clipboardToken == nil, photoPickerToken == nil,
              !status.pasting, status.failure == nil, !terminated,
              let route = Self.attachmentRoute(webView.url) else { return false }
        let token = UUID()
        guard interaction.beginCamera(token: token) else { return false }
        cameraIdleReleaseTask?.cancel()
        cameraIdleReleaseTask = nil
        cameraToken = token
        cameraStartedAt = ProcessInfo.processInfo.systemUptime
        cameraRoute = route
        cameraSurface = surface
        cameraReady = false
        cameraRunning = false
        cameraCapturing = false
        switch webView.window?.windowScene?.interfaceOrientation {
        case .landscapeLeft: cameraOrientation = .landscapeLeft
        case .landscapeRight: cameraOrientation = .landscapeRight
        case .portraitUpsideDown: cameraOrientation = .portraitUpsideDown
        default: cameraOrientation = .portrait
        }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--quick-camera-ui-test") {
            surface.showCameraPreview(session: nil, orientation: cameraOrientation, ready: false, awaitingHardware: true)
            cameraTestZoom = 1
            // Deterministic simulator fixture; model a cold-start delay.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self, weak surface] in
                guard let self, self.cameraToken == token,
                      self.interaction.markCameraReady(token: token) else { return }
                self.cameraReady = true
                surface?.setCameraZoomRange(0.5...8)
                surface?.showCameraPreview(session: nil, orientation: self.cameraOrientation, ready: true)
            }
            return true
        }
        if ProcessInfo.processInfo.arguments.contains("--quick-camera-denied-ui-test") {
            surface.showCameraPreview(session: nil, orientation: cameraOrientation, ready: false)
            Task { @MainActor [weak self] in
                guard let self, self.cameraToken == token else { return }
                self.cancelQuickCamera()
                self.showNotice("Camera access is unavailable. Check Settings to use Quick Camera.", kind: .warning)
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            }
            return true
        }
        #endif
        // Already-authorized holds immediately reveal the native preview shell.
        // A warm graph takes the direct path; a cold graph attaches the layer
        // only after configuration completes off main.
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            guard UIApplication.shared.applicationState == .active else {
                cancelQuickCamera()
                return false
            }
            let camera = quickCamera ?? QuickCameraCapture()
            quickCamera = camera
            startQuickCameraHardware(camera: camera, token: token, route: route)
            return true
        case .denied, .restricted:
            cancelQuickCamera()
            showNotice("Camera access is unavailable. Check Settings to use Quick Camera.", kind: .warning)
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            return false
        case .notDetermined:
            surface.showCameraPreview(session: nil, orientation: cameraOrientation, ready: false, awaitingHardware: true)
            Task { @MainActor [weak self] in
                guard let self else { return }
                let granted = await self.permission(for: .video)
                guard self.cameraToken == token else { return }
                guard granted else {
                    self.cancelQuickCamera()
                    self.showNotice("Camera access is unavailable. Check Settings to use Quick Camera.", kind: .warning)
                    UINotificationFeedbackGenerator().notificationOccurred(.error)
                    return
                }
                guard UIApplication.shared.applicationState == .active,
                      self.cameraSurface != nil else {
                    self.cancelQuickCamera()
                    return
                }
                let camera = self.quickCamera ?? QuickCameraCapture()
                self.quickCamera = camera
                self.startQuickCameraHardware(camera: camera, token: token, route: route)
            }
            return true
        @unknown default:
            cancelQuickCamera()
            return false
        }
    }

    private func startQuickCameraHardware(camera: QuickCameraCapture, token: UUID, route: URL) {
        guard let surface = cameraSurface else { cancelQuickCamera(); return }
        let warmed = surface.hasPreparedCameraPreviewLayer(session: camera.session)
        surface.showCameraPreview(session: warmed ? camera.session : nil, orientation: cameraOrientation,
                                  ready: false, awaitingHardware: true)
        let attachPreview: (() -> Bool)? = warmed ? nil : { [weak self, weak camera] in
            guard let self, let camera, self.cameraToken == token,
                  let surface = self.cameraSurface,
                  UIApplication.shared.applicationState == .active else { return false }
            surface.showCameraPreview(session: camera.session, orientation: self.cameraOrientation,
                                      ready: false, awaitingHardware: true)
            return self.cameraToken == token
        }
        cameraReadyTimeoutTask?.cancel()
        cameraReadyTimeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled, let self, self.cameraToken == token,
                  !self.cameraReady, !self.cameraCapturing else { return }
            self.cancelQuickCamera()
            self.showNotice("Could not start the camera. Try again.")
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        }
        camera.start(
            token: token,
            orientation: cameraOrientation,
            preferFastStartup: status.toolbarSettings.fastCameraCapture,
            attachPreview: attachPreview,
            interrupted: { [weak self] in
                guard let self, self.cameraToken == token else { return }
                self.cancelQuickCamera()
                self.toolbarSurface?.releaseCameraPreviewCache()
                self.quickCamera = nil
            },
            firstFrame: { [weak self] in
                guard let self, self.cameraToken == token else { return }
                self.checkCameraPreviewReady(token: token, route: route)
            },
            ready: { [weak self] running, maximumZoom in
                // A stale callback must not stop the reused session of a new hold.
                guard let self, self.cameraToken == token else { return }
                guard running else {
                    self.cancelQuickCamera()
                    self.toolbarSurface?.releaseCameraPreviewCache()
                    self.quickCamera = nil
                    if UIApplication.shared.applicationState == .active {
                        self.showNotice("Could not start the camera. Try again.")
                    }
                    return
                }
                self.cameraRunning = true
                self.cameraSurface?.setCameraZoomRange(maximumZoom)
                self.checkCameraPreviewReady(token: token, route: route)
            }
        )
    }

    func handleCameraPreviewLiveChanged(_ live: Bool) {
        guard live, let token = cameraToken, let route = cameraRoute else { return }
        checkCameraPreviewReady(token: token, route: route)
    }

    private func checkCameraPreviewReady(token: UUID, route: URL) {
        guard cameraToken == token, !cameraReady, !cameraCapturing else { return }
        guard Self.attachmentRoute(webView.url) == route, UIApplication.shared.applicationState == .active else {
            cancelQuickCamera()
            return
        }
        guard cameraRunning,
              cameraSurface?.cameraPreviewIsLive == true,
              quickCamera?.hasFreshFrame == true else { return }
        guard interaction.markCameraReady(token: token) else {
            cancelQuickCamera()
            return
        }
        cameraReadyTimeoutTask?.cancel()
        cameraReadyTimeoutTask = nil
        cameraReady = true
        let elapsed = Int((ProcessInfo.processInfo.systemUptime - cameraStartedAt) * 1000)
        cameraLogger.info("Camera hold-to-preview=\(elapsed, privacy: .public) ms")
        cameraSurface?.showCameraPreview(session: nil, orientation: cameraOrientation, ready: true)
        if status.toolbarSettings.hapticsEnabled {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
    }

    func zoomQuickCamera(_ factor: CGFloat) {
        guard cameraReady, !cameraCapturing, let token = cameraToken,
              interaction.current == .cameraPreview(token) else { return }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--quick-camera-ui-test") {
            if let plan = OpticalZoomPlan(bases: [0.5, 1, 2]).resolve(Double(factor)) {
                cameraTestZoom = CGFloat(plan.factor)
                cameraSurface?.showAppliedZoom(cameraTestZoom, lens: ["Ultra Wide", "Wide", "Telephoto"][plan.index])
            }
            return
        }
        #endif
        if UIAccessibility.isVoiceOverRunning {
            quickCamera?.setZoom(factor) { [weak self] actual, lens in
                guard let self, self.cameraToken == token, self.cameraReady else { return }
                self.cameraSurface?.showAppliedZoom(actual, lens: lens)
            }
        } else {
            quickCamera?.setZoom(factor)
        }
    }

    func finishQuickCamera(capture: Bool) {
        guard let token = cameraToken, let route = cameraRoute else { return }
        guard capture, cameraReady, interaction.current == .cameraPreview(token),
              Self.attachmentRoute(webView.url) == route, !terminated, status.failure == nil,
              interaction.beginCameraCapture(token: token) else {
            cancelQuickCamera()
            return
        }
        cameraReady = false
        cameraCapturing = true
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--quick-camera-ui-test") {
            cameraSurface?.hideCameraPreview()
            let zoomResult = cameraTestZoom < 0.95 ? "Ultra-wide zoom" : (cameraTestZoom > 1.05 ? "Zoom applied" : "Normal zoom")
            webView.evaluateJavaScript("document.getElementById('camera-zoom-result').textContent='\(zoomResult)'") { _, _ in }
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(kCFAllocatorDefault, 3000, 1500, kCVPixelFormatType_32BGRA,
                                [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
            let context = CIContext(options: [.cacheIntermediates: false])
            let data = buffer.flatMap { frame -> Data? in
                context.render(CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: CGRect(x: 0, y: 0, width: 3000, height: 1500)), to: frame)
                return QuickCameraCapture.prepareFrame(frame, context: context)
            }
            completeQuickCamera(data, token: token, route: route)
            return
        }
        #endif
        guard let camera = quickCamera else { cancelQuickCamera(); return }
        // Freeze the frame before removing the preview or changing the UI.
        camera.capture(token: token) { [weak self] data in
            self?.completeQuickCamera(data, token: token, route: route)
        }
        cameraSurface?.hideCameraPreview()
    }

    private func completeQuickCamera(_ data: Data?, token: UUID, route: URL) {
        guard cameraToken == token, interaction.current == .cameraCapturing(token) else { return }
        guard UIApplication.shared.applicationState == .active,
              Self.attachmentRoute(webView.url) == route, !terminated, status.failure == nil,
              !status.pasting else { cancelQuickCamera(); return }
        guard let data, !data.isEmpty, data.count <= ClipboardPayload.maxBytes else {
            cancelQuickCamera()
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            showNotice("Camera is still switching or no frame is available. Hold briefly and try again.", kind: .warning)
            return
        }
        let pasteToken = UUID()
        guard interaction.transitionCameraCaptureToPaste(cameraToken: token, pasteToken: pasteToken) else {
            cancelQuickCamera()
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            return
        }
        cameraSurface?.revealComposerForAttachment()
        cameraReadyTimeoutTask?.cancel()
        cameraReadyTimeoutTask = nil
        cameraToken = nil
        cameraRoute = nil
        cameraReady = false
        cameraRunning = false
        cameraCapturing = false
        cameraSurface?.hideCameraPreview()
        cameraSurface = nil
        quickCamera?.stop(token: token)
        scheduleCameraIdleRelease()
        self.pasteToken = pasteToken
        status.pasting = true
        let name = "Photo-\(UUID().uuidString.prefix(8)).jpg"
        pasteTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.pasteToken == pasteToken {
                    self.pasteToken = nil
                    self.pasteTask = nil
                    self.status.pasting = false
                    self.interaction.finish(token: pasteToken)
                }
            }
            // JPEG is ready; keep base64 encoding off the UI thread as well.
            let encoded = await Task.detached(priority: .userInitiated) { data.base64EncodedString() }.value
            guard !Task.isCancelled, self.pasteToken == pasteToken, self.interaction.owns(pasteToken),
                  UIApplication.shared.applicationState == .active,
                  Self.attachmentRoute(self.webView.url) == route, !self.terminated else { return }
            let payload = ClipboardPayload.Payload(text: "", files: [[
                "name": name, "mime": "image/jpeg", "base64": encoded
            ]])
            do { try await self.deliverClipboardPayload(payload, route: route) }
            catch {
                guard self.pasteToken == pasteToken, !Task.isCancelled else { return }
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                self.showNotice("Unable to paste into the message field.", kind: .error)
            }
        }
    }

    func cancelQuickCamera() {
        guard cameraToken != nil || cameraSurface != nil else { return }
        let token = cameraToken
        cameraReadyTimeoutTask?.cancel()
        cameraReadyTimeoutTask = nil
        cameraToken = nil
        if let token { interaction.finish(token: token) }
        cameraRoute = nil
        cameraReady = false
        cameraRunning = false
        cameraCapturing = false
        cameraSurface?.hideCameraPreview()
        cameraSurface = nil
        // Stop the sensor immediately. Retain the stopped graph briefly only
        // while the device is cool, for consecutive deliberate holds.
        quickCamera?.stop(token: token)
        scheduleCameraIdleRelease()
    }

    func captureFromControl(sourceRect: CGRect? = nil) {
        guard interaction.isIdle, !status.capturingScreenshot else { return }
        guard webView.window != nil, !webView.bounds.isEmpty,
              status.failure == nil, !terminated else {
            showNotice("Unable to capture screenshot.")
            return
        }
        let sourceURL = webView.url
        let token = UUID()
        guard interaction.beginScreenshot(token: token) else { return }
        screenshotToken = token
        status.capturingScreenshot = true
        let startedAt = ProcessInfo.processInfo.systemUptime
        let config = WKSnapshotConfiguration()
        config.rect = webView.bounds
        config.afterScreenUpdates = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            guard let self, self.screenshotToken == token, self.interaction.owns(token) else { return }
            self.screenshotToken = nil
            self.status.capturingScreenshot = false
            self.interaction.finish(token: token)
            self.showNotice("Unable to capture screenshot.")
        }
        webView.takeSnapshot(with: config) { [weak self] image, error in
            guard let self, self.screenshotToken == token, self.interaction.owns(token) else { return }
            self.screenshotToken = nil
            self.status.capturingScreenshot = false
            self.interaction.finish(token: token)
            let elapsed = Int((ProcessInfo.processInfo.systemUptime - startedAt) * 1000)
            self.performanceLogger.info("Screenshot snapshot=\(elapsed, privacy: .public) ms")
            guard self.webView.url == sourceURL, !self.terminated else { return }
            guard error == nil, let image else {
                self.showNotice("Unable to capture screenshot.")
                return
            }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            self.presentShareSheet(items: [image], sourceRect: sourceRect)
        }
    }

    func cancelScreenshot() {
        guard let token = screenshotToken else { return }
        screenshotToken = nil
        status.capturingScreenshot = false
        interaction.finish(token: token)
    }

    func reloadFromControl() {
        guard !status.isOffline else {
            showNotice("You're offline. Check your connection and try again.", kind: .warning)
            return
        }
        if status.failure != nil || terminated {
            retry()
        } else if webView.url == nil {
            openHome()
        } else {
            webView.endEditing(true)
            webView.reload()
        }
    }

    // Ask iOS once on first use/launch; its actual authorization state is the source of truth.
    private func permission(for media: AVMediaType) async -> Bool {
        #if DEBUG
        if media == .video, ProcessInfo.processInfo.arguments.contains("--quick-camera-denied-ui-test") { return false }
        #endif
        switch AVCaptureDevice.authorizationStatus(for: media) {
        case .authorized: return true
        case .denied, .restricted: return false
        case .notDetermined:
            if let pending = pendingMediaRequests[media] { return await pending.value }
            let request = Task { await AVCaptureDevice.requestAccess(for: media) }
            pendingMediaRequests[media] = request
            let granted = await request.value
            pendingMediaRequests[media] = nil
            return granted
        @unknown default: return false
        }
    }

    // The WebKit media delegate asks for microphone access on first actual
    // use. No permission prompt or audio setup on the normal launch path.
    private var currentMediaPowerPolicy: CameraPowerPolicy {
        let info = ProcessInfo.processInfo
        return CameraPowerPolicy(lowPower: info.isLowPowerModeEnabled, thermalLevel: info.thermalState.rawValue)
    }

    private func scheduleCameraIdleRelease() {
        cameraIdleReleaseTask?.cancel()
        cameraIdleReleaseTask = nil
        guard quickCamera != nil, cameraToken == nil else { return }
        guard UIApplication.shared.applicationState == .active,
              currentMediaPowerPolicy.allowsSpeculativeWarmup else {
            releaseIdleResources()
            return
        }
        cameraIdleReleaseTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: CameraPowerPolicy.idleGraphRetentionNanoseconds)
            guard !Task.isCancelled, let self else { return }
            self.cameraIdleReleaseTask = nil
            self.releaseIdleResources()
        }
    }

    func handleMediaPowerChange() {
        // Active capture handles its own frame-rate changes on the capture queue.
        // Never start a new session or reload WebKit on thermal transitions.
        if !currentMediaPowerPolicy.allowsSpeculativeWarmup { releaseIdleResources() }
    }

    func releaseIdleResources() {
        cameraIdleReleaseTask?.cancel()
        cameraIdleReleaseTask = nil
        guard cameraToken == nil else { return }
        toolbarSurface?.releaseCameraPreviewCache()
        quickCamera?.releaseEncodingResources()
        quickCamera?.stop()
        quickCamera = nil
    }

    func start() {
        guard !started else { return }
        started = true
        Task.detached(priority: .utility) {
            ImagePreviewFile.sweepStaleTemporaryItems()
        }
        restoring = session.lastRoute
        load(restoring ?? home)
    }

    private func load(_ url: URL) {
        pendingHomeRequest = nil
        reconnectPending = false
        status.failure = nil
        failedURL = nil
        webView.load(URLRequest(url: url, cachePolicy: .useProtocolCachePolicy, timeoutInterval: 60))
    }

    func retry() {
        guard !status.isOffline else {
            showNotice("You're offline. Check your connection and try again.", kind: .warning)
            return
        }
        recentTerminations.removeAll()
        terminated = false
        let url = failedURL ?? ConversationSession.route(webView.url) ?? session.lastRoute ?? home
        restoring = ConversationSession.route(url)
        load(url)
    }

    func openHome() {
        let token = UUID()
        let source = webView.url
        pendingHomeRequest = token
        let finish = { [weak self] in
            guard let self, self.pendingHomeRequest == token else { return }
            self.pendingHomeRequest = nil
            guard self.webView.url == source else { return }
            self.recentTerminations.removeAll()
            self.terminated = false
            self.restoring = nil
            self.webView.endEditing(true)
            self.load(self.home)
        }
        save(preservePreviousRoute: true, completion: finish)
        // Keep New Chat responsive if WebKit cannot answer the final scroll read.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: finish)
    }

    private func remember() {
        session.remember(webView.url)
    }

    private func recordScrollSnapshot(_ snapshot: [String: Any], for url: URL) {
        guard ConversationSession.isConversationPath(url.path),
              let path = snapshot["path"] as? String,
              URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath == path,
              let y = snapshot["y"] as? NSNumber, let sampledAt = snapshot["sampledAt"] as? NSNumber else { return }
        session.record(y.doubleValue, for: url.path, sampledAt: sampledAt.doubleValue)
    }

    func save(preservePreviousRoute: Bool = false, completion: (() -> Void)? = nil) {
        // No reload, no DOM snapshot of chat content, and no expensive scan while scrolling.
        guard !terminated, restoring == nil, status.failure == nil, !webView.isLoading,
              let url = ConversationSession.route(webView.url) else {
            completion?()
            return
        }
        remember()
        guard ConversationSession.isConversationPath(url.path) else { completion?(); return }
        let revision = navigationRevision
        webView.evaluateJavaScript("window.__chatWrapper?.scrollSnapshot()") { [weak self] value, _ in
            defer { completion?() }
            guard let self, !self.terminated,
                  let snapshot = value as? [String: Any] else { return }
            let currentVisit = self.navigationRevision == revision && self.restoring == nil &&
                !self.webView.isLoading && ConversationSession.route(self.webView.url) == url
            // New Chat may finish before WebKit replies. The snapshot still carries
            // its path and timestamp, so a late result cannot overwrite a newer one.
            guard currentVisit || (preservePreviousRoute && url.path != self.home.path) else { return }
            self.recordScrollSnapshot(snapshot, for: url)
        }
    }

    func recover() {
        if reconnectPending && !status.isOffline {
            reconnectPending = false
            if status.failure != nil {
                retry()
                return
            }
        }
        guard started, terminated else { return }
        terminated = false
        let now = Date()
        recentTerminations = recentTerminations.filter { now.timeIntervalSince($0) < 30 }
        if recentTerminations.count >= 2 {
            failedURL = session.lastRoute ?? home
            status.failure = NSLocalizedString("The web content stopped repeatedly. Try opening it again.", comment: "")
            return
        }
        recentTerminations.append(now)
        let url = ConversationSession.route(webView.url) ?? session.lastRoute ?? home
        restoring = url
        load(url)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        cancelClipboardPicker()
        cancelPhotoPicker()
        cancelQuickCamera()
        cancelScreenshot()
        cancelPaste()
        stopProgress()
        activeNavigation = nil
        terminated = true
        if UIApplication.shared.applicationState == .active { recover() }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        navigationRevision &+= 1
        pendingHomeRequest = nil
        toolbarSurface?.resetComposerGeometry()
        cancelClipboardPicker()
        cancelPhotoPicker()
        cancelQuickCamera()
        cancelScreenshot()
        cancelPaste()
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
        refreshHistoryAvailability()
        if composerHidden { setComposerHidden(true) }
        toolbarSurface?.syncDockGeometry()
        guard activeNavigation === navigation else { return }
        stopProgress()
        remember()
        guard let url = restoring, ConversationSession.route(webView.url) == url else {
            restoring = nil
            return
        }
        restoring = nil
        guard ConversationSession.isConversationPath(url.path),
              let y = session.offset(for: url.path), y.isFinite, abs(y) > 0.5,
              let path = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath else { return }
        webView.callAsyncJavaScript("window.__chatWrapper?.restore(path, y)",
                                    arguments: ["path": path, "y": y], in: nil, in: .page, completionHandler: nil)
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
        let err = error as NSError
        // User navigation and WebKit's handoff to a download are not page failures.
        if (err.domain == NSURLErrorDomain && err.code == NSURLErrorCancelled)
            || (err.domain == "WebKitErrorDomain" && err.code == 102) { return }
        failedURL = (err.userInfo[NSURLErrorFailingURLErrorKey] as? URL)
            .flatMap { Self.internalURL($0) ? $0 : nil } ?? session.lastRoute ?? home
        status.failure = err.domain == NSURLErrorDomain && err.code == NSURLErrorNotConnectedToInternet
            ? NSLocalizedString("You're offline. Check your connection and try again.", comment: "")
            : NSLocalizedString("The page could not be loaded. Check your connection or try again.", comment: "")
    }

    private static func internalURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else { return false }
        return host == "chatgpt.com" || host.hasSuffix(".chatgpt.com")
            || host == "openai.com" || host.hasSuffix(".openai.com")
    }

    private static func isAuthenticationPage(_ url: URL?) -> Bool {
        guard let url, url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased() else { return false }
        let path = url.path.lowercased()
        if host == "auth.openai.com" || host == "auth0.openai.com" { return true }
        return (host == "chatgpt.com" || host.hasSuffix(".chatgpt.com")) &&
            (path.hasPrefix("/auth") || path.hasPrefix("/login"))
    }

    // Keep SSO / OAuth redirects inside WKWebView so authentication cookies return to
    // the active session instead of landing in SFSafariViewController's isolated store.
    private static func oauthNavigationURL(_ url: URL, from currentURL: URL?) -> Bool {
        guard url.scheme?.lowercased() == "https",
              url.user == nil, url.password == nil,
              let host = url.host?.lowercased() else { return false }
        let path = url.path.lowercased()
        let onAuthPage = isAuthenticationPage(currentURL)
        if host == "appleid.apple.com" {
            return path.hasPrefix("/auth") || onAuthPage
        }
        if host == "login.microsoftonline.com" || host == "login.live.com" || host.hasSuffix(".microsoftonline.com") {
            return path.contains("oauth") || path.contains("authorize") || path.contains("login") || onAuthPage
        }
        if host == "accounts.google.com" {
            return path.hasPrefix("/o/oauth2") || path.hasPrefix("/signin/oauth") ||
                path.hasPrefix("/v3/signin") || path.hasPrefix("/accountchooser") || onAuthPage
        }
        return false
    }

    private static func trustedOrigin(_ value: WKSecurityOrigin) -> Bool {
        let host = value.host.lowercased()
        return value.protocol == "https" &&
            (host == "chatgpt.com" || host.hasSuffix(".chatgpt.com") ||
             host == "openai.com" || host.hasSuffix(".openai.com"))
    }

    // Only explicit file URLs are diverted from the normal in-app browser.
    // No HEAD probe, no cookie export, and no extra network request for ordinary links.
    private static func directDownloadURL(_ url: URL) -> Bool {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              let host = url.host?.lowercased() else { return false }
        let path = url.path.lowercased()
        if host == "github.com" {
            return path.contains("/releases/download/") || path.contains("/releases/latest/download/")
        }
        if host == "release-assets.githubusercontent.com" ||
            host == "objects.githubusercontent.com" || host == "codeload.github.com" { return true }
        if host == "chatgpt.com" &&
            (path.hasPrefix("/backend-api/files/") && path.hasSuffix("/download") ||
             path == "/backend-api/estuary/content") { return true }
        let extensions: Set<String> = ["ipa", "apk", "zip", "rar", "7z", "tar", "gz", "xz",
            "dmg", "exe", "msi", "pdf", "docx", "xlsx", "pptx", "csv", "epub",
            "mobileconfig", "deb", "pkg"]
        return extensions.contains(url.pathExtension.lowercased())
    }

    private func startFileDownload(_ request: URLRequest) {
        guard let url = request.url,
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              (request.httpMethod ?? "GET").uppercased() == "GET" else { return }
        let now = Date()
        recentDownloadRequests = recentDownloadRequests.filter { now.timeIntervalSince($0.value) < 1 }
        guard recentDownloadRequests[url] == nil else { return }
        recentDownloadRequests[url] = now
        startingDownloads += 1
        updateDownloadStatus()
        webView.startDownload(using: request) { [weak self] download in
            guard let self else { return }
            self.startingDownloads = max(0, self.startingDownloads - 1)
            self.trackDownload(download)
        }
    }

    private func trackDownload(_ download: WKDownload) {
        let id = ObjectIdentifier(download)
        guard activeDownloads[id] == nil else { return }
        download.delegate = self
        activeDownloads[id] = download
        downloadObservers[id] = download.progress.observe(\.fractionCompleted, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async { self?.scheduleDownloadProgressUpdate() }
        }
        updateDownloadStatus()
    }

    // Many progress notifications can arrive for a single displayed percent.
    // Coalesce them to at most 10 UI refreshes per second; state transitions
    // (start, completion, cancellation) still update immediately.
    private func scheduleDownloadProgressUpdate() {
        guard !downloadProgressUpdatePending else { return }
        downloadProgressUpdatePending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self else { return }
            self.downloadProgressUpdatePending = false
            self.updateDownloadStatus()
        }
    }

    private func updateDownloadStatus() {
        let count = startingDownloads + activeDownloads.count
        let canCancel = activeDownloads.keys.contains { !cancellingDownloads.contains($0) }
        if status.downloadCount != count { status.downloadCount = count }
        if status.canCancelDownloads != canCancel { status.canCancelDownloads = canCancel }
        let fraction: Double?
        if startingDownloads == 0 && activeDownloads.count == 1,
           let progress = activeDownloads.values.first?.progress, progress.totalUnitCount > 0,
           progress.fractionCompleted.isFinite {
            fraction = (min(1, max(0, progress.fractionCompleted)) * 100).rounded() / 100
        } else {
            fraction = nil
        }
        if status.downloadProgress != fraction { status.downloadProgress = fraction }
    }

    private func untrackDownload(_ download: WKDownload) {
        let id = ObjectIdentifier(download)
        downloadObservers.removeValue(forKey: id)
        activeDownloads.removeValue(forKey: id)
        updateDownloadStatus()
    }

    func cancelActiveDownloads() {
        let targets = activeDownloads.filter { !cancellingDownloads.contains($0.key) }
        guard !targets.isEmpty else { return }
        for (id, download) in targets {
            cancellingDownloads.insert(id)
            download.cancel { [weak self] _ in
                guard let self else { return }
                if let url = self.downloads.removeValue(forKey: id) {
                    try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
                }
                self.untrackDownload(download)
                self.cancellingDownloads.remove(id)
            }
        }
        updateDownloadStatus()
    }

    func openDownloadedFile(_ file: DownloadedFile, browsing: [URL] = []) {
        guard FileManager.default.fileExists(atPath: file.url.path) else {
            if status.download?.url == file.url { status.download = nil }
            showNotice("Downloaded file is no longer available.", kind: .warning)
            return
        }
        if QLPreviewController.canPreview(file.url as NSURL),
           let root = presenter(), root.viewIfLoaded?.window != nil,
           !(root is QLPreviewController), !root.isBeingDismissed {
            let previewable = browsing.filter { QLPreviewController.canPreview($0 as NSURL) }
            let index = previewable.firstIndex(of: file.url)
            let preview = NativeImagePreviewController(
                files: index == nil ? [file.url] : previewable, initialIndex: index ?? 0
            )
            preview.modalPresentationStyle = .fullScreen
            root.present(preview, animated: true)
            playTapFeedback()
            return
        }
        presentShareSheet(items: [file.url])
    }

    func shareDownloadedFile(_ file: DownloadedFile) {
        guard FileManager.default.fileExists(atPath: file.url.path) else {
            status.download = nil
            showNotice("Downloaded file is no longer available.", kind: .warning)
            return
        }
        presentShareSheet(items: [file.url])
    }

    func deleteDownloadedFile(_ url: URL) throws {
        try FileManager.default.removeItem(at: url)
        if status.download?.url == url {
            status.download = nil
        }
        playTapFeedback()
    }

    func openDownloadsHub() {
        status.showDownloads = true
    }

    func downloadsDirectory() throws -> URL {
        #if DEBUG
        if let downloadsFixtureDirectory { return downloadsFixtureDirectory }
        #endif
        let documents = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
                                                   appropriateFor: nil, create: true)
        return documents.appendingPathComponent("Downloads", isDirectory: true)
    }

    private func openSafariSheet(_ url: URL) {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            guard let root = self.presenter(), root.viewIfLoaded?.window != nil else {
                self.showNotice("Unable to open this link. Please try again.")
                return
            }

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
    }

    private func openExternal(_ url: URL) {
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme == "https" || scheme == "http" {
            let now = Date()
            // WKNavigationDelegate and WKUIDelegate can report the same target=_blank tap.
            // Suppress only the duplicate callback, not a later deliberate tap.
            if lastExternalURL == url && now.timeIntervalSince(lastExternalOpenAt) < 0.8 { return }
            lastExternalURL = url
            lastExternalOpenAt = now
            openSafariSheet(url)
            return
        }

        if scheme == "mailto" || scheme == "tel" {
            UIApplication.shared.open(url) { [weak self] success in
                guard !success else { return }
                DispatchQueue.main.async {
                    self?.showNotice("Unable to open this link. Please try again.")
                }
            }
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { decisionHandler(.cancel); return }
        #if DEBUG
        if let folder = navigationFixtureDirectory,
           url.isFileURL, action.targetFrame?.isMainFrame == true,
           url.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL,
           ["one.html", "two.html"].contains(url.lastPathComponent) {
            decisionHandler(.allow)
            return
        }
        #endif
        if action.shouldPerformDownload {
            decisionHandler(.download)
            return
        }

        // File links must be handled before the external Safari routing, including new windows.
        if (action.targetFrame?.isMainFrame != false || action.navigationType == .linkActivated),
           Self.directDownloadURL(url),
           (action.request.httpMethod ?? "GET").uppercased() == "GET" {
            decisionHandler(.cancel)
            startFileDownload(action.request)
            return
        }

        // Handle target=_blank/window.open before the main-frame checks. A nil targetFrame
        // is a new-window request, not a normal top-level frame.
        if action.targetFrame == nil {
            decisionHandler(.cancel)
            if url.scheme?.lowercased() == "about" { return }
            if Self.internalURL(url) || Self.oauthNavigationURL(url, from: webView.url) || url.scheme?.lowercased() == "blob" {
                DispatchQueue.main.async { [weak self] in self?.webView.load(action.request) }
            } else {
                openExternal(url)
            }
            return
        }

        // Keep embedded HTTPS resources and frames inside the current page.
        if action.targetFrame?.isMainFrame == false {
            decisionHandler(["https", "about", "blob", "data"].contains(url.scheme?.lowercased() ?? "") ? .allow : .cancel)
            return
        }

        if Self.internalURL(url) || Self.oauthNavigationURL(url, from: webView.url) || ["about", "blob"].contains(url.scheme?.lowercased() ?? "") {
            decisionHandler(.allow)
        } else {
            // This wrapper intentionally keeps third-party top-level pages out of its
            // address-bar-free WebView. Route every external main-frame navigation to Safari.
            openExternal(url)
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
        if Self.directDownloadURL(url), (action.request.httpMethod ?? "GET").uppercased() == "GET" {
            startFileDownload(action.request)
            return nil
        }
        // A blank auxiliary window must never replace the active conversation.
        if url.scheme?.lowercased() == "about" { return nil }
        if Self.internalURL(url) || Self.oauthNavigationURL(url, from: webView.url) || url.scheme?.lowercased() == "blob" {
            webView.load(action.request)
        } else {
            openExternal(url)
        }
        return nil
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        stopProgress()
        trackDownload(download)
    }
    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        stopProgress()
        trackDownload(download)
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        // Never report an HTTP error page as a successful file download.
        let originalIsFile = download.originalRequest?.url.map { Self.directDownloadURL($0) } ?? false
        if let http = response as? HTTPURLResponse,
           !(200...299).contains(http.statusCode) || (http.mimeType?.lowercased() == "text/html" &&
            originalIsFile && !(http.value(forHTTPHeaderField: "Content-Disposition")?.lowercased().hasPrefix("attachment") ?? false)) {
            untrackDownload(download)
            showNotice("Download failed. Please try again.")
            completionHandler(nil)
            return
        }
        if cancellingDownloads.contains(ObjectIdentifier(download)) {
            completionHandler(nil)
            return
        }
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
            untrackDownload(download)
            showNotice("Could not prepare the download.")
            completionHandler(nil)
        }
    }

    func downloadDidFinish(_ download: WKDownload) {
        if cancellingDownloads.contains(ObjectIdentifier(download)) { return }
        untrackDownload(download)
        guard let url = downloads.removeValue(forKey: ObjectIdentifier(download)) else { return }
        let manager = FileManager.default
        do {
            let folder = try downloadsDirectory()
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            let base = url.deletingPathExtension().lastPathComponent
            let ext = url.pathExtension
            var destination = folder.appendingPathComponent(url.lastPathComponent)
            var index = 2
            while manager.fileExists(atPath: destination.path) {
                let name = "\(base) (\(index))" + (ext.isEmpty ? "" : ".\(ext)")
                destination = folder.appendingPathComponent(name)
                index += 1
            }
            try manager.moveItem(at: url, to: destination)
            try? manager.removeItem(at: url.deletingLastPathComponent())
            status.download = DownloadedFile(url: destination)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } catch {
            // Keep the staged file available even if moving to Documents fails.
            status.download = DownloadedFile(url: url)
            showNotice("File downloaded, but could not be saved to Downloads. Open it to save a copy.", kind: .warning)
        }
    }
    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        if cancellingDownloads.contains(ObjectIdentifier(download)) { return }
        untrackDownload(download)
        if let url = downloads.removeValue(forKey: ObjectIdentifier(download)) {
            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
        }
        showNotice("Download failed. Please try again.")
    }

    private func presenter() -> UIViewController? {
        guard let window = webView.window, var current = window.rootViewController else { return nil }
        while true {
            if let presented = current.presentedViewController, !presented.isBeingDismissed {
                if let search = presented as? UISearchController, search.searchResultsController == nil {
                    break
                }
                if presented.viewIfLoaded?.window == nil {
                    break
                }
                current = presented
                continue
            }
            if let navigation = current as? UINavigationController,
               let visible = navigation.visibleViewController {
                current = visible
                continue
            }
            if let tabs = current as? UITabBarController,
               let selected = tabs.selectedViewController {
                current = selected
                continue
            }
            return current
        }
        return current
    }

    @available(iOS 15.0, *)
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        guard Self.trustedOrigin(origin), Self.trustedOrigin(frame.securityOrigin),
              let current = webView.url, Self.internalURL(current) else {
            decisionHandler(.deny)
            return
        }
        let required: [AVMediaType]
        switch type {
        case .microphone: required = [.audio]
        case .camera: required = [.video]
        case .cameraAndMicrophone: required = [.audio, .video]
        @unknown default: decisionHandler(.deny); return
        }
        Task { @MainActor in
            for media in required {
                guard await permission(for: media) else {
                    decisionHandler(.deny)
                    return
                }
            }
            guard let current = webView.url, Self.internalURL(current) else {
                decisionHandler(.deny)
                return
            }
            // The OS already granted the specific capability. Don't prompt again per capture.
            decisionHandler(.grant)
        }
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let box = DialogCompletion<Void>(fallback: (), handler: completionHandler)
        guard Self.trustedOrigin(frame.securityOrigin),
              let root = presenter(), root.viewIfLoaded?.window != nil, !root.isBeingDismissed else {
            box.complete(())
            return
        }
        let alert = UIAlertController(title: "ChatGPT Web", message: String(message.prefix(2000)), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: NSLocalizedString("OK", comment: ""), style: .default) { _ in box.complete(()) })
        root.present(alert, animated: true)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let box = DialogCompletion<Bool>(fallback: false, handler: completionHandler)
        guard Self.trustedOrigin(frame.securityOrigin),
              let root = presenter(), root.viewIfLoaded?.window != nil, !root.isBeingDismissed else {
            box.complete(false)
            return
        }
        let alert = UIAlertController(title: "ChatGPT Web", message: String(message.prefix(2000)), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: ""), style: .cancel) { _ in box.complete(false) })
        alert.addAction(UIAlertAction(title: NSLocalizedString("OK", comment: ""), style: .default) { _ in box.complete(true) })
        root.present(alert, animated: true)
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (String?) -> Void) {
        let box = DialogCompletion<String?>(fallback: nil, handler: completionHandler)
        guard Self.trustedOrigin(frame.securityOrigin),
              let root = presenter(), root.viewIfLoaded?.window != nil, !root.isBeingDismissed else {
            box.complete(nil)
            return
        }
        let alert = UIAlertController(title: "ChatGPT Web", message: String(prompt.prefix(2000)), preferredStyle: .alert)
        alert.addTextField { field in
            field.text = defaultText
        }
        alert.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: ""), style: .cancel) { _ in
            box.complete(nil)
        })
        alert.addAction(UIAlertAction(title: NSLocalizedString("OK", comment: ""), style: .default) { [weak alert] _ in
            box.complete(alert?.textFields?.first?.text ?? "")
        })
        root.present(alert, animated: true)
    }

}
