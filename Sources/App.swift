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
                    if Self.toolbarUITest { browser.loadToolbarUITestFixture() }
                    else { browser.start() }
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
            }
        }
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
                    .padding(.horizontal, 12)
                    .padding(.top, 6)
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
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
                    .padding(.horizontal, 12)
                    .padding(.top, 6)
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                }
                if status.imageLoading {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(NSLocalizedString("Opening image…", comment: "")).font(.footnote.weight(.medium))
                    }
                    .padding(12)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.top, 6)
                    .allowsHitTesting(false)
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
                    .padding(.horizontal, 12)
                    .padding(.top, 6)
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
                    .padding(.horizontal, 12)
                    .padding(.top, 6)
                }
            }
            .animation(.easeInOut(duration: reduceMotion ? 0.12 : 0.2), value: status.isOffline)
            .animation(.easeInOut(duration: reduceMotion ? 0.12 : 0.2), value: status.notice)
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

private struct ResponseListEntry {
    let index: Int
    let preview: String
    let hasAttachment: Bool
}

@MainActor
private final class SentMessageCell: UITableViewCell {
    private let numberLabel = UILabel()
    private let previewLabel = UILabel()
    private let attachmentIcon = UIImageView(image: UIImage(systemName: "paperclip"))

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        numberLabel.textColor = .secondaryLabel
        numberLabel.textAlignment = .center
        numberLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        previewLabel.font = .preferredFont(forTextStyle: .body)
        previewLabel.adjustsFontForContentSizeCategory = true
        previewLabel.textColor = .label
        previewLabel.numberOfLines = 2
        previewLabel.lineBreakMode = .byTruncatingTail
        attachmentIcon.tintColor = .secondaryLabel
        attachmentIcon.contentMode = .scaleAspectFit
        attachmentIcon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .footnote)
        attachmentIcon.setContentHuggingPriority(.required, for: .horizontal)
        let stack = UIStackView(arrangedSubviews: [numberLabel, previewLabel, attachmentIcon])
        stack.axis = .horizontal
        stack.alignment = .firstBaseline
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            numberLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 24),
            stack.leadingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12),
            contentView.heightAnchor.constraint(greaterThanOrEqualToConstant: 48)
        ])
        separatorInset = UIEdgeInsets(top: 0, left: 52, bottom: 0, right: 16)
        numberLabel.isAccessibilityElement = false
        attachmentIcon.isAccessibilityElement = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func configure(_ entry: ResponseListEntry) {
        numberLabel.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(
            for: .monospacedDigitSystemFont(ofSize: 13, weight: .regular))
        numberLabel.text = String(entry.index + 1)
        previewLabel.numberOfLines = traitCollection.preferredContentSizeCategory.isAccessibilityCategory ? 0 : 2
        previewLabel.text = entry.preview.isEmpty
            ? (entry.hasAttachment ? NSLocalizedString("Message with attachments", comment: "") : NSLocalizedString("Sent message", comment: ""))
            : entry.preview
        attachmentIcon.isHidden = !entry.hasAttachment
        accessibilityIdentifier = "responses.item.\(entry.index)"
        accessibilityHint = NSLocalizedString("Jump to sent message", comment: "")
    }
}

@MainActor
private final class ResponseListController: UITableViewController, UISearchResultsUpdating {
    private let entries: [ResponseListEntry]
    private var visibleEntries: [ResponseListEntry]
    private let choose: (Int) -> Void
    private var selected = false
    private let clear: () -> Void

    init(entries: [ResponseListEntry], choose: @escaping (Int) -> Void, clear: @escaping () -> Void) {
        self.entries = entries
        self.visibleEntries = entries
        self.choose = choose
        self.clear = clear
        super.init(style: .plain)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = NSLocalizedString("Sent messages", comment: "")
        tableView.accessibilityIdentifier = "responses.list"
        tableView.rowHeight = UITableView.automaticDimension
        navigationItem.largeTitleDisplayMode = .never
        tableView.backgroundColor = .systemBackground
        tableView.estimatedRowHeight = 64
        tableView.sectionHeaderTopPadding = 0
        tableView.keyboardDismissMode = .onDrag
        tableView.contentInset = UIEdgeInsets(top: 0, left: 0, bottom: 8, right: 0)
        tableView.register(SentMessageCell.self, forCellReuseIdentifier: "sentMessage")
        if entries.count >= 8 {
            let search = UISearchController(searchResultsController: nil)
            search.searchResultsUpdater = self
            search.obscuresBackgroundDuringPresentation = false
            search.searchBar.placeholder = NSLocalizedString("Search sent messages", comment: "")
            navigationItem.searchController = search
            navigationItem.hidesSearchBarWhenScrolling = false
            definesPresentationContext = true
        }
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if !selected && (isBeingDismissed || navigationController?.isBeingDismissed == true || view.window == nil) {
            clear()
        }
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        visibleEntries.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "sentMessage", for: indexPath)
        (cell as? SentMessageCell)?.configure(visibleEntries[indexPath.row])
        return cell
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        visibleEntries.isEmpty ? nil : NSLocalizedString("Newest first", comment: "")
    }

    func updateSearchResults(for searchController: UISearchController) {
        let query = (searchController.searchBar.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        visibleEntries = query.isEmpty ? entries : entries.filter {
            $0.preview.localizedStandardContains(query) || String($0.index + 1) == query
        }
        tableView.reloadData()
        if visibleEntries.isEmpty {
            let label = UILabel()
            label.text = NSLocalizedString("No matching messages", comment: "")
            label.textColor = .secondaryLabel
            label.font = .preferredFont(forTextStyle: .body)
            label.textAlignment = .center
            tableView.backgroundView = label
        } else {
            tableView.backgroundView = nil
        }
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        guard !selected, visibleEntries.indices.contains(indexPath.row) else { return }
        selected = true
        let index = visibleEntries[indexPath.row].index
        let action = choose
        action(index)
        if let presenter = navigationController?.presentingViewController {
            presenter.dismiss(animated: true)
        } else {
            dismiss(animated: true)
        }
    }
}

@MainActor
final class Browser: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate, WKScriptMessageHandler, PHPickerViewControllerDelegate, UIAdaptivePresentationControllerDelegate {
    let webView: WKWebView
    let status = BrowserStatus()
    private let toolbarSettingsStore = ToolbarSettingsPersistence()
    private let home = URL(string: "https://chatgpt.com/")!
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
    private var started = false
    private var terminated = false
    private var restoring: URL?
    private var navigationRevision = 0
    private var pendingHomeRequest: UUID?
    private var observation: NSKeyValueObservation?
    private var progressObservation: NSKeyValueObservation?
    private var backObservation: NSKeyValueObservation?
    private var forwardObservation: NSKeyValueObservation?
    #if DEBUG
    private var navigationFixtureDirectory: URL?
    private var downloadsFixtureDirectory: URL?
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
            source: Self.pageScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        config.userContentController.addUserScript(WKUserScript(
            source: Self.composerVisibilityScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        config.userContentController.addUserScript(WKUserScript(
            source: Self.dockGeometryScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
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
                  !Self.internalURL(url), !Self.oauthNavigationURL(url, from: webView.url) else { return }
            if Self.directDownloadURL(url) {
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
        quickCamera?.stop()
        quickCamera = nil
    }

    #if DEBUG
    private nonisolated static func fixtureDataProvider(name: String, typeIdentifier: String, data: Data) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.suggestedName = name
        provider.registerDataRepresentation(forTypeIdentifier: typeIdentifier, visibility: .all) { completion in
            completion(data, nil)
            return nil
        }
        return provider
    }
    #endif

    func loadToolbarUITestFixture() {
        #if DEBUG
        guard !started else { return }
        started = true
        if ProcessInfo.processInfo.arguments.contains("--nonchat-scroll-ui-test") {
            // Model a non-chat SPA route with a non-scrolling root and an
            // independently scrolling page/dialog, as used by app directories.
            let fixture = """
            <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1">
            <style>
            html,body{height:100%;margin:0;overflow:hidden;font:18px -apple-system;background:white;color:black}
            header{position:absolute;top:0;left:0;right:0;height:86px;text-align:center}
            button{font:16px -apple-system;padding:8px}
            main{position:absolute;inset:86px 0 0;overflow-y:auto;overscroll-behavior:contain}
            .item{height:110px;padding:12px;border-bottom:1px solid #ddd;box-sizing:border-box}
            #dialog{position:absolute;inset:86px 0 0;background:white;overflow-y:auto;overscroll-behavior:contain;z-index:2}
            </style></head><body>
            <header><div id="status">Directory at top</div><button id="open">Open settings</button></header>
            <main id="directory"></main>
            <div id="dialog" role="dialog" aria-label="Settings" hidden></div>
            <script>
            const directory=document.getElementById('directory'),dialog=document.getElementById('dialog'),status=document.getElementById('status');
            for(let i=0;i<24;i++){
              for(const panel of [directory,dialog]){
                const row=document.createElement('div');row.className='item';row.textContent=(panel===directory?'App ':'Setting ')+(i+1);panel.append(row);
              }
            }
            directory.addEventListener('scroll',()=>{status.textContent=directory.scrollTop>80?'Directory scrolled':'Directory at top'},{passive:true});
            dialog.addEventListener('scroll',()=>{status.textContent=dialog.scrollTop>80?'Settings scrolled':'Settings at top'},{passive:true});
            document.getElementById('open').onclick=()=>{directory.hidden=true;dialog.hidden=false;status.textContent='Settings at top'};
            </script></body></html>
            """
            webView.loadHTMLString(fixture, baseURL: URL(string: "https://chatgpt.com/apps")!)
            return
        }
        if ProcessInfo.processInfo.arguments.contains("--response-navigation-ui-test") {
            let modern = ProcessInfo.processInfo.arguments.contains("--response-navigation-modern")
            let turns = modern ? """
            <div class="timeline-content">
            <div style="height:80px"></div>
            <div class="turn" data-turn-key="q1"><div data-content-search-unit-key="q1:0:user">Question one</div></div>
            <div class="turn" data-turn-key="a1"><div data-content-search-turn-key="a1"><div data-content-search-unit-key="a1:0:assistant"><h4 data-conversation-role="assistant" class="sr">ChatGPT said</h4>First response</div></div></div>
            <div class="turn" data-turn-key="q2"><h4 data-message-attribution class="sr">You said:</h4><div data-chatgpt-search-unit-key="q2:0:user"><div data-user-message-bubble>Question two</div></div><div data-testid="processing-duration">Processed in 7m 2s</div></div>
            <div class="turn" data-turn-key="a2"><div data-chatgpt-search-unit-key="a2:0:assistant">Second response</div><div data-chatgpt-search-unit-key="a2:1:assistant">Second response continuation</div></div>
            <div class="turn" data-turn-key="q3"><div data-user-message-bubble="true">Question three</div></div>
            <div class="turn" data-turn-key="a3"><h4 data-conversation-role="assistant" class="sr">ChatGPT said</h4><div data-chatgpt-search-message-ids="a3">Third response</div></div>
            <div style="height:200px"></div></div>
            """ : """
            <div style="height:80px"></div>
            <article data-turn="user" data-turn-id="q1">Question one</article>
            <article data-turn="assistant" data-turn-id="a1"><div data-message-author-role="assistant">First response</div></article>
            <article data-turn="user" data-turn-id="q2"><h4 data-message-attribution class="sr">You said:</h4><div data-user-message-bubble>Question two</div><button>Copy</button></article>
            <article data-testid="conversation-turn-4" data-turn-id="a2"><div data-message-author-role="assistant">Second response</div><div data-message-author-role="assistant">Second response continuation</div></article>
            <article data-turn="user" data-turn-id="q3">Question three</article>
            <article data-turn="assistant" data-turn-id="a3">Third response</article>
            <div style="height:200px"></div>
            """
            let fixture = """
            <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1">
            <style>
            html,body{margin:0;height:100%;overflow:hidden;font:18px -apple-system}
            #status{position:fixed;top:0;left:0;right:0;height:44px;line-height:44px;background:white;color:black;z-index:5;text-align:center}
            #transcript{position:absolute;inset:44px 0 0;overflow-y:auto;scroll-behavior:smooth;scroll-padding-top:12px}
            article,.turn{height:850px;padding:0 16px;box-sizing:border-box}
            .timeline-content{flex:none;width:100%}
            .sr{position:absolute;width:1px;height:1px;overflow:hidden;clip-path:inset(50%)}
            </style></head><body>
            <div id="status">Preparing response fixture</div>
            <main hidden><div data-message-author-role="user">Hidden prompt</div></main>
            <main><div id="transcript">
            \(turns)
            </div></main>
            <script>
            const panel=document.getElementById('transcript');
            const modern=\(modern ? "true" : "false");
            if(modern){
              panel.setAttribute('data-app-action-timeline-scroll','');
              panel.style.display='flex';
              panel.style.flexDirection='column-reverse';
            }
            const report=()=>{
              let status=(modern ? Math.abs(panel.scrollTop)<=3 : panel.scrollHeight-panel.clientHeight-panel.scrollTop<=3)?'At bottom':'Between messages';
              for (const [id,name] of [['q1','First sent message start'],['q2','Second sent message start'],['q3','Third sent message start']]){
                const node=document.querySelector('[data-turn-id="'+id+'"],[data-turn-key="'+id+'"]');
                if(Math.abs(node.getBoundingClientRect().top-panel.getBoundingClientRect().top-12)<=3) status=name;
              }
              document.getElementById('status').textContent=status;
            };
            panel.addEventListener('scroll',report,{passive:true});
            window.addEventListener('load',()=>requestAnimationFrame(()=>{
              panel.scrollTo({top:modern?0:panel.scrollHeight,behavior:'instant'});report()
            }));
            </script></body></html>
            """
            webView.loadHTMLString(fixture, baseURL: home)
            return
        }
        if ProcessInfo.processInfo.arguments.contains("--downloads-ui-test") {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("downloads-fixture-\(UUID())", isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try Data("Report".utf8).write(to: folder.appendingPathComponent("Report.txt"))
                try Data([0, 1, 2]).write(to: folder.appendingPathComponent("Archive.ipa"))
                downloadsFixtureDirectory = folder
            } catch {
                webView.loadHTMLString("<p>Downloads fixture failed</p>", baseURL: home)
                return
            }
        }
        if ProcessInfo.processInfo.arguments.contains("--navigation-ui-test") {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("navigation-fixture-\(UUID().uuidString)", isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let one = folder.appendingPathComponent("one.html")
                let two = folder.appendingPathComponent("two.html")
                let first = """
                <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1"></head>
                <body style="font:20px -apple-system;padding:16px">
                <p>Page one</p><button onclick="location.href='two.html'">Open page two</button>
                </body></html>
                """
                let second = """
                <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1"></head>
                <body style="font:20px -apple-system;padding:16px"><p>Page two</p></body></html>
                """
                try first.write(to: one, atomically: true, encoding: .utf8)
                try second.write(to: two, atomically: true, encoding: .utf8)
                navigationFixtureDirectory = folder
                webView.loadFileURL(one, allowingReadAccessTo: folder)
            } catch {
                webView.loadHTMLString("<p>Navigation fixture failed</p>", baseURL: home)
            }
            return
        }
        if ProcessInfo.processInfo.arguments.contains("--quick-camera-ui-test") ||
           ProcessInfo.processInfo.arguments.contains("--quick-camera-denied-ui-test") {
            let fixture = """
            <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1"></head>
            <body style="font:20px -apple-system;padding:16px">
            <div id="prompt-textarea" contenteditable="true" style="min-height:60px">Keep draft</div>
            <p id="camera-result">Waiting for camera</p>
            <p id="camera-zoom-result">Normal zoom</p>
            <button id="new-chat-test">Start new chat</button>
            <input id="upload-photos" type="file" accept="image/*" multiple hidden>
            <script>
            let count=0;
            const receive=async e=>{
              const file=e.target.files[0];
              const bytes=file?new Uint8Array(await file.arrayBuffer()):[];
              if(file?.type==='image/jpeg' && bytes[0]===255 && bytes[1]===216 &&
                 document.querySelector('[contenteditable]:not([hidden])').textContent==='Keep draft'){
                const image=new Image();
                const url=URL.createObjectURL(file);
                image.onload=()=>{
                  if(image.naturalWidth===2560 && image.naturalHeight===1280){
                    document.getElementById('camera-result').textContent='Camera photo attached '+(++count);
                  } else {
                    document.getElementById('camera-result').textContent='Incorrect JPEG dimensions';
                  }
                  URL.revokeObjectURL(url);
                };
                image.onerror=()=>{URL.revokeObjectURL(url);document.getElementById('camera-result').textContent='Invalid JPEG'};
                image.src=url;
              }
            };
            document.getElementById('upload-photos').addEventListener('change',receive);
            document.getElementById('new-chat-test').addEventListener('click',e=>{
                document.getElementById('prompt-textarea').hidden=true;
                document.getElementById('upload-photos').remove();
                const form=document.createElement('form');
                form.innerHTML='<div contenteditable="true" role="textbox" style="min-height:60px">Keep draft</div><button type="button" id="composer-plus-btn">+</button>';
                document.body.append(form);
                form.querySelector('button').addEventListener('click',()=>{
                    const field=form.querySelector('[contenteditable]');
                    field.replaceWith(field.cloneNode(true));
                    setTimeout(()=>{
                        const input=document.createElement('input');
                        input.type='file';input.accept='image/*';input.hidden=true;
                        input.addEventListener('change',receive);
                        document.body.append(input);
                    },150);
                },{once:true});
                e.target.textContent='New chat ready';
            });
            </script></body></html>
            """
            webView.loadHTMLString(fixture, baseURL: home)
            return
        }
        if ProcessInfo.processInfo.arguments.contains("--clipboard-ui-test") {
            let text = NSItemProvider(object: "Native clipboard text" as NSString)
            let png = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).pngData { ctx in
                UIColor.red.setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
            }
            let image = Self.fixtureDataProvider(name: "clipboard-photo.png", typeIdentifier: UTType.png.identifier, data: png)
            let file = Self.fixtureDataProvider(name: "clipboard-note.txt", typeIdentifier: UTType.utf8PlainText.identifier, data: Data("clipboard file bytes".utf8))
            let forwardedOnly = ProcessInfo.processInfo.arguments.contains("--clipboard-forwarded-test")
            let imageOnly = forwardedOnly || ProcessInfo.processInfo.arguments.contains("--clipboard-image-alias-test")
            let fileURLOnly = ProcessInfo.processInfo.arguments.contains("--clipboard-file-url-test")
            let textOverLimit = ProcessInfo.processInfo.arguments.contains("--clipboard-text-limit-ui-test")
            if textOverLimit {
                let chunk = String(repeating: "a", count: ClipboardPayload.maxTextBytes / 2) as NSString
                UIPasteboard.general.setItemProviders([NSItemProvider(object: chunk), NSItemProvider(object: chunk)],
                                                      localOnly: true, expirationDate: Date().addingTimeInterval(120))
            } else if fileURLOnly {
                let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("clipboard-real.txt")
                try? Data("real file contents".utf8).write(to: fileURL, options: .atomic)
                UIPasteboard.general.setItemProviders([NSItemProvider(object: fileURL as NSURL)], localOnly: true,
                                                      expirationDate: Date().addingTimeInterval(120))
            } else if imageOnly {
                // Real pasteboard dictionary: one image with a competing text URL.
                UIPasteboard.general.setItems([[UTType.png.identifier: png,
                    UTType.utf8PlainText.identifier: "https://example.invalid/image.png"]],
                    options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
            } else {
                UIPasteboard.general.setItemProviders([text, image, file], localOnly: true,
                                                      expirationDate: Date().addingTimeInterval(120))
            }
            let fixture = """
            <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1"></head>
            <body style="font:20px -apple-system;padding:16px">
            <div id="prompt-textarea" contenteditable="true" role="textbox" aria-label="Composer" style="border:1px solid #999;min-height:80px;\(ProcessInfo.processInfo.arguments.contains("--toolbar-layout-ui-test") ? "position:fixed;left:20px;right:20px;bottom:20px" : "")">Draft: </div>
            <p id="text-result">Waiting for text</p><p id="file-result">Waiting for files</p>
            <input id="upload-files" type="file" multiple hidden>
            <input id="upload-photos" type="file" accept="image/*" multiple hidden>
            <input type="file" accept="image/*" capture="environment" hidden>
            <script>
              const editor=document.getElementById('prompt-textarea');
              document.execCommand=()=>false;
              editor.addEventListener('input',()=>{document.getElementById('text-result').textContent=editor.textContent.includes('Native clipboard text')?'Text pasted':'Wrong text'});
              // Simulate an editor which cancels paste but does NOT attach files.
              editor.addEventListener('paste',e=>{if(e.clipboardData.files.length)e.preventDefault()});
              const receive=async e=>{
                const files=Array.from(e.target.files);
                const picture=files.find(f=>f.type==='image/png');
                const note=files.find(f=>f.name==='clipboard-note.txt');
                const result=document.getElementById('file-result');
                const bytes=picture?new Uint8Array(await picture.arrayBuffer()):[];
                const validPNG=bytes[0]===137&&bytes[1]===80&&bytes[2]===78&&bytes[3]===71;
                const realFile=files.find(f=>f.name==='clipboard-real.txt');
                if(realFile && files.length===1 && (await realFile.text())==='real file contents' && e.target.id==='upload-files' && editor.textContent==='Draft: ') {
                  result.textContent='Real file pasted';
                } else if(validPNG && files.length===1 && editor.textContent==='Draft: ' && e.target.id==='upload-photos') {
                  result.textContent='Image pasted without URL';
                } else if(note && files.length===1 && (await note.text())==='clipboard file bytes' && e.target.id==='upload-files') {
                  result.textContent='Selected file pasted';
                } else if(validPNG && note && (await note.text())==='clipboard file bytes' && e.target.id==='upload-files') {
                  result.textContent='Image and file pasted';
                } else result.textContent='Wrong file payload';
              };
              document.getElementById('upload-files').addEventListener('change',receive);
              document.getElementById('upload-photos').addEventListener('change',receive);
              if (\(forwardedOnly ? "true" : "false")) {
                document.querySelectorAll('input[type="file"]').forEach(input=>input.remove());
                editor.addEventListener('paste', async e=>{
                  const files=Array.from(e.clipboardData.files);
                  if (files.length!==1 || files[0].type!=='image/png') return;
                  e.preventDefault();
                  const bytes=new Uint8Array(await files[0].arrayBuffer());
                  if(bytes[0]===137 && bytes[1]===80 && bytes[2]===78 && bytes[3]===71) {
                    document.getElementById('file-result').textContent='Image forwarded silently';
                  }
                });
              }
            </script></body></html>
            """
            webView.loadHTMLString(fixture, baseURL: home)
            return
        }
        let html = """
        <!doctype html>
        <html><head><meta name="viewport" content="width=device-width,initial-scale=1">
        <style>
          body { background:#fff; color:#111; font:18px -apple-system; padding:24px; }
          button,input { display:block; width:100%; min-height:52px; margin:18px 0; font-size:18px; }
          #scroll-marker { margin-top:900px; }
        </style></head><body>
          <button id="web-touch-test" onclick="document.getElementById('web-input-test').blur();document.getElementById('web-result').textContent='Web tap received '+(++window.tapCount)">Tap web page</button>
          <p id="web-result">Waiting for web tap</p>
          <script>window.tapCount=0;</script>
          <input id="web-input-test" aria-label="Web input test" placeholder="Type here" onfocus="document.getElementById('focus-state').textContent='Web input focused'" onblur="document.getElementById('focus-state').textContent='Web input blurred'">
          <p id="focus-state">Web input blurred</p>
          <button id="popup-test" onclick="window.open('about:blank','_blank');this.textContent='Popup requested'">Request blank popup</button>
          <p id="scroll-marker">Scroll target</p>
          <script>
            addEventListener('scroll', () => {
              const marker = document.getElementById('scroll-marker');
              if (marker.getBoundingClientRect().bottom <= innerHeight && scrollY > 0) {
                marker.textContent = 'Scroll reached the bottom';
              }
            }, {passive:true});
          </script>
        </body></html>
        """
        webView.loadHTMLString(html, baseURL: URL(string: "https://chatgpt.com/"))
        #endif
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
              let y = session.offset(for: url.path), y.isFinite, y > 0,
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

    // Hide only the actual composer, not the page footer or chat transcript.
    // Attribute-based styling preserves the live React editor and its draft.
    private static let composerVisibilityScript = """
    (() => {
      if (location.hostname !== 'chatgpt.com') return;
      let hidden = false, observer = null, scheduled = false;
      const marker = 'data-native-composer-hidden';
      const selector = '#prompt-textarea,textarea[name="prompt"],[data-testid="composer"] [contenteditable="true"],[data-testid="composer"] textarea';
      const fallback = 'form .ProseMirror[contenteditable="true"],form [contenteditable="true"][role="textbox"]';
      const sync = () => {
        scheduled = false;
        const root = document.documentElement;
        if (!root) return;
        let style = document.getElementById('native-composer-visibility-style');
        if (!style) {
          style = document.createElement('style');
          style.id = 'native-composer-visibility-style';
          style.textContent = '[data-native-composer-hidden="true"]{display:none!important}';
          (document.head || root).appendChild(style);
        }
        const candidates = query => Array.from(document.querySelectorAll(query)).filter(node =>
          !node.closest('[hidden],[inert],[aria-hidden="true"]') &&
          (node.closest('['+marker+']') || node.getClientRects().length));
        const primary = hidden ? candidates(selector) : [];
        const editors = hidden ? (primary.length ? primary : candidates(fallback)) : [];
        const composers = new Set(editors.map(editor => editor.closest('form,[data-testid="composer"]') || editor));
        document.querySelectorAll('['+marker+']').forEach(node => {
          if (!composers.has(node)) node.removeAttribute(marker);
        });
        composers.forEach(composer => {
          if (composer.getAttribute(marker) === 'true') return;
          if (composer.contains(document.activeElement)) document.activeElement.blur();
          composer.setAttribute(marker, 'true');
        });
      };
      // Streaming assistant text can mutate the transcript many times per
      // second. Only composer-related changes can require a rescan.
      const relevant = records => {
        const query = selector + ',' + fallback + ',[' + marker + ']';
        const matches = n => n?.nodeType === 1 &&
          (n.matches(query) || !!n.querySelector(query));
        for (const r of records) {
          const target = r.target;
          // Plain text changes cannot create or remove a composer.
          if (r.type === 'childList' &&
              !Array.prototype.some.call(r.addedNodes, n => n.nodeType === 1) &&
              !Array.prototype.some.call(r.removedNodes, n => n.nodeType === 1)) continue;
          if (target?.closest?.('[data-message-author-role],[data-testid^="conversation-turn-"],[data-message-role],[data-message-author],[data-turn],[data-turn-key],[data-content-search-turn-key],[data-content-search-unit-key],[data-chatgpt-search-unit-key],[data-conversation-transcript]') && !target.closest?.('['+marker+']')) continue;
          if (r.type === 'attributes') {
            if (target?.matches?.(query) || target?.closest?.('form,[data-testid="composer"]') || matches(target)) return true;
            continue;
          }
          if (target?.closest?.('form,[data-testid="composer"],['+marker+']')) return true;
          for (const n of r.addedNodes) if (matches(n)) return true;
          for (const n of r.removedNodes) if (matches(n)) return true;
        }
        return false;
      };
      const schedule = records => {
        if (!hidden || scheduled || !relevant(records)) return;
        scheduled = true;
        requestAnimationFrame(() => { if (hidden) sync(); else scheduled = false; });
      };
      window.__nativeComposerVisibility = value => {
        hidden = !!value;
        observer?.disconnect();
        observer = null;
        sync();
        if (hidden) {
          observer = new MutationObserver(schedule);
          observer.observe(document, {childList:true,subtree:true,attributes:true,attributeFilter:['id','hidden','aria-hidden','inert','data-testid']});
        }
      };
    })();
    """

    // Geometry is opt-in only while the toolbar is docked. The observer follows
    // the actual composer across SPA remounts, without observing its transcript.
    // No DOM styles, keyboard focus or editor state are changed here.
    private static let dockGeometryScript = """
    (() => {
      if (location.hostname !== 'chatgpt.com') return;
      const selector = '#prompt-textarea,textarea[name="prompt"],[data-testid="composer"] [contenteditable="true"],[data-testid="composer"] textarea';
      const fallback = 'form .ProseMirror[contenteditable="true"],form [contenteditable="true"][role="textbox"]';
      const query = selector + ',' + fallback;
      let active = false, frame = 0, last = '', owner = null, editorNode = null, mutations = null, sizes = null;
      let needsDiscovery = true;
      // A viewport transition owns its own timing. Never feed intermediate
      // keyboard geometry back to UIKit and cause another WebKit resize.
      let viewportTimer = null, viewportChangedAt = -Infinity, viewportKey = '';
      const viewportSettleMs = 100;
      const transcriptSelector = '[data-message-author-role],[data-testid^="conversation-turn-"],[data-message-role],[data-message-author],[data-turn],[data-turn-key],[data-content-search-turn-key],[data-content-search-unit-key],[data-chatgpt-search-unit-key],[data-conversation-transcript]';
      const findOwner = editor => {
        const form = editor.closest('form,[data-testid="composer"]');
        for (let node = editor.parentElement; node; node = node.parentElement) {
          if (node.classList.contains('group/composer') || node.dataset?.testid === 'composer') return node;
          // Some web variants put the visible rounded composer inside a wider form.
          if (form && form.contains(node) && node.querySelector('button') &&
              parseFloat(getComputedStyle(node).borderTopLeftRadius) >= 16) return node;
          if (node === form || node === document.body) break;
        }
        return form || editor;
      };
      const emit = () => {
        frame = 0;
        if (!active || viewportTimer !== null) return;
        const viewport = window.visualViewport;
        if (viewport && (Math.abs(viewport.scale - 1) > 0.02 ||
            Math.abs(viewport.offsetTop) > 1 || Math.abs(viewport.offsetLeft) > 1)) { last = ''; return; }
        const vw = viewport?.width || innerWidth, vh = viewport?.height || innerHeight;
        const measure = candidate => {
          if (!candidate || !candidate.isConnected) return null;
          const r = candidate.getBoundingClientRect();
          if (r.width <= 0 || r.height <= 0 || r.bottom > vh + 1 ||
              r.left < -1 || r.right > vw + 1 || vh - r.bottom > 96) return null;
          return r;
        };
        // Keyboard/viewport/ResizeObserver signals usually change geometry,
        // not editor identity. Reuse the known owner without scanning the DOM.
        let next = owner, nextEditor = editorNode, rect = null;
        if (!needsDiscovery && editorNode?.isConnected && owner?.contains(editorNode) &&
            !editorNode.closest('[hidden],[inert],[aria-hidden="true"],[data-native-composer-hidden]')) {
          rect = measure(owner);
        }
        if (!rect && !needsDiscovery && editorNode?.isConnected && owner?.contains(editorNode) &&
            !editorNode.closest('[hidden],[inert],[aria-hidden="true"],[data-native-composer-hidden]')) {
          // A known owner may be temporarily offscreen during a transition.
          // Wait for its next resize/viewport event instead of scanning.
          last = '';
          return;
        }
        if (!rect) {
          next = null; nextEditor = null;
          const candidates = q => Array.from(document.querySelectorAll(q)).filter(editor =>
            !editor.closest('[hidden],[inert],[aria-hidden="true"],[data-native-composer-hidden],'+transcriptSelector) &&
            editor.getClientRects().length > 0);
          const primary = candidates(selector);
          const editors = primary.length ? primary : candidates(fallback);
          for (const editor of editors) {
            const candidate = findOwner(editor), r = measure(candidate);
            if (r && (!rect || r.bottom > rect.bottom)) { next = candidate; nextEditor = editor; rect = r; }
          }
        }
        needsDiscovery = !rect;
        editorNode = nextEditor;
        if (owner !== next) {
          if (owner) sizes?.unobserve(owner);
          owner = next;
          if (owner) sizes?.observe(owner);
        }
        if (!rect) { last = ''; return; }
        const round = n => Math.round(n * 2) / 2;
        const payload = {type:'composerGeometry',x:round(rect.left),width:round(rect.width),
          viewportWidth:round(vw),viewportHeight:round(vh),trailingSpace:round(Math.max(0,vh-rect.bottom))};
        const key = JSON.stringify(payload);
        if (key === last) return;
        try {
          const handler = window.webkit?.messageHandlers?.chatWrapper;
          if (!handler) return;
          handler.postMessage(payload);
          last = key;
        } catch (_) {}
      };
      const schedule = () => { if (active && !frame && viewportTimer === null) frame = requestAnimationFrame(emit); };
      const readViewportKey = () => {
        const v = window.visualViewport;
        return [innerWidth,innerHeight,v?.width,v?.height,v?.offsetTop,v?.offsetLeft,v?.scale].join('|');
      };
      const settled = () => {
        const remaining = viewportSettleMs - (performance.now()-viewportChangedAt);
        if (remaining > 0) { viewportTimer = setTimeout(settled,remaining); return; }
        viewportTimer = null;
        schedule();
      };
      const viewportEvent = () => {
        if (!active) return;
        const key = readViewportKey();
        if (key === viewportKey) { schedule(); return; }
        viewportKey = key;
        viewportChangedAt = performance.now();
        if (frame) { cancelAnimationFrame(frame); frame = 0; }
        if (viewportTimer === null) viewportTimer = setTimeout(settled,viewportSettleMs);
      };
      const matches = n => n?.nodeType === 1 && (n.matches(query) || !!n.querySelector(query));
      const relevant = records => {
        if (owner && (!owner.isConnected || !editorNode?.isConnected)) return true;
        for (const r of records) {
          const t = r.target;
          // ResizeObserver already handles changes in the composer's size.
          // Do not rescan the DOM for text-only typing or streaming updates.
          if (r.type === 'childList' &&
              !Array.prototype.some.call(r.addedNodes, n => n.nodeType === 1) &&
              !Array.prototype.some.call(r.removedNodes, n => n.nodeType === 1)) continue;
          if (t.closest?.(transcriptSelector)) continue;
          if (owner && owner.contains(t)) {
            // Text editing, formatting, send-button state and attachment chips
            // do not change editor identity. ResizeObserver measures growth.
            // Only changes to the editor/owner or a newly inserted editor
            // invalidate the cache (including a replaced editor in same form).
            if (r.type === 'attributes') {
              if (t === owner || t === editorNode || t.contains(editorNode)) return true;
              if (t.matches?.(query)) return true;
              continue;
            }
            if (editorNode.contains(t)) continue;
            for (const n of r.addedNodes) if (matches(n)) return true;
            continue;
          }
          if (owner && t.contains(owner) && r.type === 'attributes') return true;
          if (r.type === 'attributes') {
            // An ancestor attribute change can affect visibility, but never
            // search its entire subtree while a valid composer is known.
            if (t.matches?.(query) || (!owner && matches(t))) return true;
          } else {
            for (const n of r.addedNodes) if (matches(n)) return true;
            for (const n of r.removedNodes) if (matches(n)) return true;
          }
        }
        return false;
      };
      window.__nativeDockGeometry = enabled => {
        enabled = !!enabled;
        if (enabled === active) { if (enabled) { needsDiscovery = true; schedule(); } return; }
        active = enabled;
        if (enabled) {
          sizes = new ResizeObserver(schedule);
          mutations = new MutationObserver(records => {
            if (needsDiscovery && frame) return;
            if (relevant(records)) { needsDiscovery = true; schedule(); }
          });
          mutations.observe(document, {childList:true,subtree:true,attributes:true,
            attributeFilter:['id','hidden','inert','aria-hidden','data-testid','data-native-composer-hidden']});
          viewportKey = readViewportKey();
          addEventListener('resize', viewportEvent, {passive:true});
          window.visualViewport?.addEventListener('resize', viewportEvent, {passive:true});
          window.visualViewport?.addEventListener('scroll', viewportEvent, {passive:true});
          schedule();
        } else {
          if (frame) cancelAnimationFrame(frame);
          if (viewportTimer !== null) clearTimeout(viewportTimer);
          viewportTimer = null; viewportKey = ''; viewportChangedAt = -Infinity;
          frame = 0; last = ''; owner = null; editorNode = null; needsDiscovery = true;
          sizes?.disconnect(); sizes = null;
          mutations?.disconnect(); mutations = null;
          removeEventListener('resize', viewportEvent);
          window.visualViewport?.removeEventListener('resize', viewportEvent);
          window.visualViewport?.removeEventListener('scroll', viewportEvent);
        }
      };
    })();
    """

    private static let pageScript = """
    (() => {
      if (location.hostname !== 'chatgpt.com') return;

      // WKWebView does not expose the Web Share API. Bridge it to UIKit so ChatGPT's
      // Share action opens the real iOS activity sheet instead of silently doing nothing.
      const postNative = payload => {
        try {
          const handler = window.webkit?.messageHandlers?.chatWrapper;
          if (!handler || typeof handler.postMessage !== 'function') return false;
          handler.postMessage(payload);
          return true;
        } catch (_) { return false; }
      };

      // Keep functional composer buttons from focusing the text editor on iOS.
      // Preserve normal click dispatch, native file pickers, and deliberate text editing.
      const promptSelector = '#prompt-textarea,textarea[name="prompt"],[contenteditable="true"][role="textbox"]';
      const actionSelector = 'button,[role="button"],[role="menuitem"],[role="tab"],a[href]';
      const interactiveSelector = actionSelector + ',input,textarea,[contenteditable="true"],select,[role="checkbox"],[role="switch"]';
      const targetElement = event => {
        const node = event.target;
        return node && typeof node.closest === 'function' ? node : node?.parentElement;
      };
      const composerPromptSelector = '#prompt-textarea,textarea[name="prompt"],[data-testid="composer"] [contenteditable="true"],[data-testid="composer"] textarea';
      const composerEditorForControl = control => {
        // Resolve the local editor once; never search the entire document
        // or interfere with another textbox, modal, or inline message editor.
        for (let parent=control.parentElement, i=0; parent && i<6; i++, parent=parent.parentElement) {
          if (parent.matches('main,body,html,[role="main"]')) break;
          const editor=parent.querySelector(composerPromptSelector);
          if (editor) return editor;
        }
        return null;
      };
      let guardedEditor = null, suppressFocusUntil = 0, pointerDecision = null;
      const clearFocusGuard = () => { guardedEditor=null; suppressFocusUntil=0; pointerDecision=null; };
      const focusGesture = event => {
        if (!event.isTrusted) return;
        const node = targetElement(event);
        if (!node) return;
        if (node.closest(promptSelector) || node.closest('input,textarea,select,[contenteditable="true"]')) {
          clearFocusGuard();
          return;
        }
        const control=node.closest(actionSelector);
        if (!control) { clearFocusGuard(); return; }
        const now=performance.now();
        let editor;
        if (event.type==='mousedown' && pointerDecision?.control===control &&
            now-pointerDecision.at<600) {
          editor=pointerDecision.editor;
          pointerDecision=null;
        } else {
          editor=composerEditorForControl(control);
          pointerDecision=event.type==='mousedown'?null:{control,editor,at:now};
        }
        if (!editor || document.activeElement===editor || editor.contains(document.activeElement)) {
          guardedEditor=null; suppressFocusUntil=0;
          return;
        }
        guardedEditor=editor;
        suppressFocusUntil=now+1000;
        if (event.type==='mousedown' && event.cancelable) event.preventDefault();
      };
      addEventListener('pointerdown', focusGesture, {capture:true, passive:true});
      if (!('PointerEvent' in window)) addEventListener('touchstart', focusGesture, {capture:true, passive:true});
      addEventListener('mousedown', focusGesture, {capture:true, passive:false});
      // WebKit itself keeps deliberate typing/selection and IME composition.
      // The guard applies only to the specific editor of a recent control tap.
      const blocksFocus = node => node===guardedEditor && performance.now()<suppressFocusUntil;
      try {
        const nativeFocus = HTMLElement.prototype.focus;
        HTMLElement.prototype.focus = function(...args) {
          if (blocksFocus(this)) return;
          return nativeFocus.apply(this,args);
        };
      } catch (_) {}
      addEventListener('focusin', event => {
        if (blocksFocus(targetElement(event))) event.target.blur();
      }, {capture:true});
      addEventListener('click', event => {
        if (!event.isTrusted) return;
        const node = targetElement(event);
        if (node?.closest(interactiveSelector)) postNative({type:'haptic'});
      }, {capture:true, passive:true});

      // Some web UI buttons open a download via window.open after a click instead of
      // creating a conventional link. Forward explicit HTTP(S) file URLs only.
      const isDirectFile = url => {
        if (!['https:', 'http:'].includes(url.protocol)) return false;
        const host = url.hostname.toLowerCase(), path = url.pathname.toLowerCase();
        if (host === 'github.com') return path.includes('/releases/download/') || path.includes('/releases/latest/download/');
        if (['release-assets.githubusercontent.com','objects.githubusercontent.com','codeload.github.com'].includes(host)) return true;
        if (host === 'chatgpt.com' && ((path.startsWith('/backend-api/files/') && path.endsWith('/download')) || path === '/backend-api/estuary/content')) return true;
        return /\\.(ipa|apk|zip|rar|7z|tar|gz|xz|dmg|exe|msi|pdf|docx|xlsx|pptx|csv|epub|mobileconfig|deb|pkg)$/i.test(path);
      };
      const isOAuthProvider = url => {
        if (url.protocol !== 'https:' || url.username || url.password) return false;
        const host = url.hostname.toLowerCase(), path = url.pathname.toLowerCase();
        if (host === 'appleid.apple.com') return path.startsWith('/auth');
        if (host === 'login.microsoftonline.com' || host === 'login.live.com' || host.endsWith('.microsoftonline.com'))
          return path.includes('oauth') || path.includes('authorize') || path.includes('login');
        if (host === 'accounts.google.com')
          return path.startsWith('/o/oauth2') || path.startsWith('/signin/oauth') || path.startsWith('/v3/signin') || path.startsWith('/accountchooser');
        return false;
      };
      const isExternalWeb = url => {
        if (!['https:', 'http:'].includes(url.protocol) || url.username || url.password) return false;
        if (isOAuthProvider(url)) return false;
        const host = url.hostname.toLowerCase();
        return !(url.protocol === 'https:' && (host === 'chatgpt.com' || host.endsWith('.chatgpt.com') ||
                 host === 'openai.com' || host.endsWith('.openai.com')));
      };
      const routeURL = url => {
        if (url.username || url.password) return false;
        if (isDirectFile(url)) return postNative({type:'download', url:url.href});
        if (isExternalWeb(url)) return postNative({type:'openURL', url:url.href});
        return false;
      };
      let lastFileGesture = -Infinity;
      let imageSequence = 0;
      let imagePending = false;
      const maxImageBytes = 16 * 1024 * 1024;
      const readImage = blob => new Promise((resolve, reject) => {
        const reader = new FileReader();
        reader.onload = () => {
          const value = String(reader.result || '');
          const comma = value.indexOf(',');
          if (comma < 0) reject(new Error('Invalid image data'));
          else resolve(value.slice(comma + 1));
        };
        reader.onerror = () => reject(new Error('Image read failed'));
        reader.readAsDataURL(blob);
      });
      const imageCandidate = node => {
        let image = node?.closest('img');
        if (!image) {
          const button = node?.closest('button,[role="button"]');
          const images = button?.querySelectorAll?.('img');
          if (images?.length === 1) image = images[0];
        }
        if (!image || !image.complete || image.naturalWidth < 96 || image.naturalHeight < 96) return null;
        if (!image.closest('[data-message-author-role],[data-testid^="conversation-turn-"],main,[role="main"]')) return null;
        if (image.closest('header,nav,aside,form,[role="dialog"],[contenteditable="true"],a[href]')) return null;
        const rect = image.getBoundingClientRect();
        if (rect.width < 72 || rect.height < 72) return null;
        try {
          const url = new URL(image.currentSrc || image.src, location.href);
          if (!['https:', 'blob:', 'data:'].includes(url.protocol) || url.username || url.password) return null;
          return {image,url};
        } catch (_) { return null; }
      };
      const previewImage = async ({image,url}, id) => {
        let timer;
        const page = location.pathname;
        try {
          let base64;
          if (url.protocol === 'data:') {
            const raw = url.href;
            const comma = raw.indexOf(',');
            if (comma < 0 || !raw.slice(0, comma).toLowerCase().startsWith('data:image/') ||
                !raw.slice(0, comma).toLowerCase().includes(';base64')) {
              throw new Error('Unsupported data image');
            }
            base64 = raw.slice(comma + 1);
            if (!base64 || base64.length > 22369624) throw new Error('Image too large');
          } else {
            const controller = new AbortController();
            timer = setTimeout(() => controller.abort(), 12000);
            const response = await fetch(url.href, {credentials:'same-origin', referrerPolicy:'no-referrer', signal:controller.signal});
            if (!response.ok || Number(response.headers.get('content-length') || 0) > maxImageBytes) throw new Error('Image unavailable');
            let blob;
            if (response.body?.getReader) {
              const reader = response.body.getReader();
              const parts = [];
              let size = 0;
              try {
                for (;;) {
                  const {done,value} = await reader.read();
                  if (done) break;
                  size += value.byteLength;
                  if (size > maxImageBytes) {
                    await reader.cancel();
                    throw new Error('Image too large');
                  }
                  parts.push(value);
                }
              } finally { reader.releaseLock(); }
              blob = new Blob(parts,{type:response.headers.get('content-type') || ''});
            } else {
              blob = await response.blob();
            }
            if (!blob.type.startsWith('image/') || !blob.size || blob.size > maxImageBytes) throw new Error('Unsupported image');
            base64 = await readImage(blob);
          }
          if (location.pathname !== page || !image.isConnected) throw new Error('Page changed');
          if (!postNative({type:'imagePreview',id,base64})) throw new Error('Preview unavailable');
        } catch (_) {
          postNative({type:'imageFailed',id});
          // Restore the website's own preview when native loading is unavailable.
          if (image.isConnected && location.pathname === page) image.click();
        } finally {
          clearTimeout(timer);
          imagePending = false;
        }
      };
      addEventListener('click', e => {
        if (!e.isTrusted) return;
        lastFileGesture = performance.now();
        const node = targetElement(e);
        if (!node || e.defaultPrevented || e.metaKey || e.ctrlKey || e.shiftKey || e.altKey || (e.button != null && e.button !== 0)) return;
        const anchor = node.closest('a[href]');
        if (anchor && !anchor.hasAttribute('download')) {
          try {
            if (routeURL(new URL(anchor.href, location.href))) {
              e.preventDefault();
              e.stopImmediatePropagation();
              return;
            }
          } catch (_) {}
        }
        const candidate = imageCandidate(node);
        if (candidate) {
          if (imagePending) {
            e.preventDefault();
            e.stopImmediatePropagation();
            return;
          }
          const id = 'image-' + (++imageSequence) + '-' + Math.floor(performance.now());
          if (postNative({type:'imageLoading',id})) {
            imagePending = true;
            e.preventDefault();
            e.stopImmediatePropagation();
            void previewImage(candidate,id);
          }
        }
      }, {capture:true, passive:false});
      try {
        const originalOpen = window.open;
        window.open = function(url, ...args) {
          try {
            if ((typeof url === 'string' || url instanceof URL) &&
                (navigator.userActivation?.isActive || performance.now() - lastFileGesture < 1500)) {
              if (routeURL(new URL(url, location.href))) return null;
            }
          } catch (_) {}
          return originalOpen.apply(this, [url, ...args]);
        };
      } catch (_) {}

      const writeNativeClipboard = (text, html = '') => {
        const payload = {type:'copy', text:String(text)};
        if (typeof html === 'string' && html.length > 0 && html.length <= 1000000) payload.html = html;
        if (!postNative(payload)) {
          return Promise.reject(new Error('Native clipboard is unavailable.'));
        }
        return Promise.resolve();
      };
      const htmlToPlainText = html => {
        try {
          if (typeof DOMParser === 'function') {
            const doc = new DOMParser().parseFromString(html, 'text/html');
            return String(doc?.body?.textContent || '').trim();
          }
        } catch (_) {}
        return '';
      };
      const writeNativeClipboardItems = async items => {
        const item = Array.from(items || [])[0];
        if (!item) throw new TypeError('No clipboard item.');
        const types = Array.from(item.types || []);
        const imageType = types.find(type=>type.startsWith('image/'));
        if (imageType) {
          // Preserve the image even when ClipboardItem also contains text/URL.
          if (!(navigator.userActivation?.isActive || performance.now()-lastFileGesture<1500)) {
            throw new Error('Image copy requires a user action.');
          }
          const blob = await item.getType(imageType);
          if (!blob.size || blob.size>maxImageBytes) throw new Error('Image is too large.');
          const base64 = await readImage(blob);
          if (!postNative({type:'copyImage',base64})) throw new Error('Native clipboard is unavailable.');
          return;
        }
        const hasPlain = types.includes('text/plain');
        const hasHTML = types.includes('text/html');
        if (!hasPlain && !hasHTML) throw new TypeError('Unsupported clipboard type.');
        const html = hasHTML ? await (await item.getType('text/html')).text() : '';
        const text = hasPlain ? await (await item.getType('text/plain')).text() : htmlToPlainText(html);
        if (!text) throw new TypeError('Empty clipboard text.');
        return writeNativeClipboard(text, html);
      };

      try {
        const originalClipboard = navigator.clipboard;
        const clipboardBridge = new Proxy(originalClipboard || {}, {
          get(target, property) {
            if (property === 'writeText') return text => writeNativeClipboard(text);
            if (property === 'write') return writeNativeClipboardItems;
            const value = Reflect.get(target, property, target);
            return typeof value === 'function' ? value.bind(target) : value;
          }
        });
        Object.defineProperty(navigator, 'clipboard', {
          configurable: true,
          get: () => clipboardBridge
        });
      } catch (_) {
        try {
          Object.defineProperty(navigator.clipboard, 'writeText', {
            configurable: true,
            value: text => writeNativeClipboard(text)
          });
        } catch (_) {}
      }

      const canShareFiles = files => {
        if (!files) return false;
        const list = Array.from(files);
        if (!list.length || list.length > 4) return false;
        let total = 0;
        for (const file of list) {
          if (!file || typeof file.size !== 'number' || file.size <= 0) return false;
          total += file.size;
          if (total > maxImageBytes) return false;
        }
        return true;
      };
      const canShareNative = data => {
        if (!data) return false;
        const hasFiles = data.files != null;
        if (hasFiles && !canShareFiles(data.files)) return false;
        return hasFiles || !!(data.text || data.url || data.title);
      };
      const shareNative = async data => {
        const payload = {
          type: 'share',
          title: typeof data?.title === 'string' ? data.title : '',
          text: typeof data?.text === 'string' ? data.text : '',
          url: typeof data?.url === 'string' ? data.url : ''
        };
        if (data?.files != null) {
          if (!(navigator.userActivation?.isActive || performance.now()-lastFileGesture<1500)) {
            throw new Error('File sharing requires a user action.');
          }
          if (!canShareFiles(data.files)) {
            throw new TypeError('Unsupported share files.');
          }
          const serialized = [];
          for (const file of Array.from(data.files)) {
            const base64 = await readImage(file);
            serialized.push({
              name: typeof file.name === 'string' && file.name ? file.name : 'Shared',
              mime: typeof file.type === 'string' && file.type ? file.type : 'application/octet-stream',
              base64
            });
          }
          payload.files = serialized;
        }
        if (!payload.text && !payload.url && !payload.files && payload.title) payload.text = payload.title;
        if (!payload.text && !payload.url && !payload.files) {
          throw new TypeError('Share data must contain text, a URL, or files.');
        }
        if (!postNative(payload)) throw new Error('Native sharing is unavailable.');
      };

      // Older web code may still call execCommand('copy') instead of the Clipboard API.
      try {
        const originalExecCommand = document.execCommand.bind(document);
        document.execCommand = (command, ...args) => {
          if (String(command).toLowerCase() === 'copy') {
            const active = document.activeElement;
            const selected = active && typeof active.value === 'string'
              ? active.value.slice(active.selectionStart || 0, active.selectionEnd || active.value.length)
              : String(window.getSelection?.() || '');
            if (selected && postNative({type:'copy', text:selected})) return true;
          }
          return originalExecCommand(command, ...args);
        };
      } catch (_) {}

      try {
        Object.defineProperty(navigator, 'share', {
          configurable: true, writable: true, value: shareNative
        });
        Object.defineProperty(navigator, 'canShare', {
          configurable: true,
          writable: true,
          value: canShareNative
        });
      } catch (_) {
        try { navigator.share = shareNative; } catch (_) {}
        try { navigator.canShare = canShareNative; } catch (_) {}
      }

      // Only actual conversations own a persisted transcript offset.
      // Settings, app directories, project lists and other SPA pages retain
      // their own native/WebKit scrolling and history restoration.
      const isConversationPath = path => {
        const parts=path.split('/').filter(Boolean);
        return (parts.length===2 && parts[0]==='c') ||
          (parts.length===4 && parts[0]==='g' && parts[2]==='c');
      };
      let scroller = null, touchedPath = null, scrollPath = location.pathname, pendingScrollRestore = null;
      let responseJump = null;
      const touch = () => {
        responseJump = null;
        touchedPath = location.pathname;
        if (pendingScrollRestore?.path === touchedPath) pendingScrollRestore = null;
      };
      addEventListener('pointerdown', touch, {passive:true, capture:true});
      if (!('PointerEvent' in window)) addEventListener('touchstart', touch, {passive:true, capture:true});
      addEventListener('wheel', touch, {passive:true, capture:true});

      // One passive listener, one pending timer. Avoid cancel/recreate and
      // repeated ancestor walks on every frame during a long scroll.
      let scrollSaveTimer = null, lastScrollAt = 0, lastSavedPath = '', lastSavedY = -1;
      let lastScrollTarget = null, pageScrollTarget = null;
      let persistScroll = isConversationPath(scrollPath);
      const scrollPosition = () => !isConversationPath(location.pathname) ||
        pendingScrollRestore?.path === location.pathname ? null : (find()?.scrollTop ?? window.scrollY);
      const scrollSnapshot = () => ({
        path: location.pathname, y: scrollPosition(), sampledAt: performance.timeOrigin + performance.now()
      });
      const saveScrollWhenIdle = () => {
        const remaining = 500 - (performance.now() - lastScrollAt);
        if (remaining > 0) {
          scrollSaveTimer = setTimeout(saveScrollWhenIdle, remaining);
          return;
        }
        scrollSaveTimer = null;
        if (!isConversationPath(location.pathname) || scrollPath !== location.pathname || pendingScrollRestore?.path === scrollPath) return;
        const snapshot = scrollSnapshot();
        const y = snapshot.y;
        if (lastSavedPath === scrollPath && lastSavedY === y) return;
        lastSavedPath = scrollPath;
        lastSavedY = y;
        postNative({type:'scroll', ...snapshot});
      };
      addEventListener('scroll', e => {
        const t = e.target;
        if (scrollPath !== location.pathname) {
          scroller = null; lastScrollTarget = null; pageScrollTarget = null; scrollPath = location.pathname;
          persistScroll = isConversationPath(scrollPath);
          lastSavedPath = ''; lastSavedY = -1;
          if (pendingScrollRestore?.path !== location.pathname) pendingScrollRestore = null;
        }
        lastScrollAt = performance.now();
        if (!persistScroll) {
          // Only remember the target; never measure or mutate it while panning.
          if (t instanceof Element) pageScrollTarget = t;
          return;
        }
        if (t !== lastScrollTarget) {
          lastScrollTarget = t;
          if (t instanceof Element && t.closest('main,[role=main]') &&
              !t.closest('[hidden],[inert],[aria-hidden="true"],[role="dialog"],[role="menu"],textarea,[contenteditable="true"]')) scroller = t;
        }
        if (scrollSaveTimer === null) scrollSaveTimer = setTimeout(saveScrollWhenIdle,500);
      }, {passive:true, capture:true});
      const find = () => {
        if (scrollPath === location.pathname && scroller?.isConnected &&
            !scroller.closest?.('[hidden],[inert],[aria-hidden="true"],[role="dialog"],[role="menu"]') &&
            scroller.scrollHeight > scroller.clientHeight + 1) return scroller;
        const timeline = Array.from(document.querySelectorAll('[data-app-action-timeline-scroll],[data-swipable-detail-body]')).find(n =>
          n.clientHeight > 80 && n.scrollHeight > n.clientHeight+1 &&
          !n.closest('[hidden],[inert],[aria-hidden="true"],[role="dialog"],[role="menu"]') &&
          /^(auto|scroll|overlay)$/.test(getComputedStyle(n).overflowY));
        if (timeline) { scroller=timeline; scrollPath=location.pathname; return timeline; }
        const root = document.querySelector('main,[role=main]');
        if (!root) return document.scrollingElement;
        if (root.scrollHeight > root.clientHeight + 1 && /auto|scroll/.test(getComputedStyle(root).overflowY)) return root;
        const nodes = root.querySelectorAll('[class*="overflow-y"],[data-testid*="scroll"]');
        let best = null;
        for (const n of nodes) {
          if (n.clientHeight > 100 && n.scrollHeight > n.clientHeight + 1 &&
              !n.closest('[hidden],[inert],[aria-hidden="true"],[role="dialog"],[role="menu"],textarea,[contenteditable="true"]') &&
              /auto|scroll/.test(getComputedStyle(n).overflowY) &&
              (!best || n.clientHeight > best.clientHeight)) best = n;
        }
        return best || document.scrollingElement;
      };
      // Native clipboard payloads are delivered only after a user presses Paste.
      // Never access the actual system clipboard from page JavaScript.
      // ChatGPT is a SPA: new, existing and temporary chats can use different
      // composer layouts. Resolve the current visible editor, never cache a DOM node.
      const editorSelectors = [
        '#prompt-textarea[contenteditable="true"],#prompt-textarea textarea,textarea#prompt-textarea,#prompt-textarea [contenteditable="true"]',
        '#prompt-textarea,textarea[name="prompt"]',
        '[data-testid="composer"] [contenteditable="true"],[data-testid="composer"] textarea,form .ProseMirror[contenteditable="true"]',
        'form [contenteditable="true"][role="textbox"],form textarea',
        'main [contenteditable="true"][role="textbox"],main .ProseMirror[contenteditable="true"]'
      ];
      const visible = element => !!element && element.isConnected !== false &&
        !element.closest?.('[hidden],[inert],[aria-hidden="true"]') &&
        (!element.getClientRects || element.getClientRects().length>0) &&
        (!window.getComputedStyle || window.getComputedStyle(element).visibility==='visible');
      const isPasteEditor = candidate => visible(candidate) && !candidate.disabled && !candidate.readOnly &&
        candidate.getAttribute('aria-disabled')!=='true' &&
        (candidate.isContentEditable || candidate.tagName==='TEXTAREA');
      const getPasteEditor = () => {
        const active = document.activeElement;
        if (active) {
          for (const selector of editorSelectors) {
            const candidates = Array.from(document.querySelectorAll(selector)).filter(isPasteEditor);
            const focused = candidates.find(node=>node===active || node.contains(active));
            if (focused) return focused;
          }
        }
        for (const selector of editorSelectors) {
          const candidates = Array.from(document.querySelectorAll(selector)).filter(isPasteEditor);
          if (!candidates.length) continue;
          if (candidates.length===1) return candidates[0];
          // Never pick the hidden or inactive composer simply because it is first.
          // Multiple visible candidates without a focused editor are ambiguous.
          return null;
        }
        return null;
      };
      const composerRouteKey = () => location.pathname+'|'+
        (new URLSearchParams(location.search || '').get('temporary-chat') || '');
      const waitForPasteEditor = async route => {
        for (let attempt=0; attempt<40; attempt++) {
          if (composerRouteKey()!==route) return null;
          const editor = getPasteEditor();
          if (editor) return editor;
          await new Promise(resolve=>setTimeout(resolve,60));
        }
        return null;
      };
      const focusPasteEditor = editor => {
        suppressFocusUntil = 0;
        if (editor.isContentEditable) {
          const selection = window.getSelection();
          if (!selection) return false;
          const inside = () => selection.rangeCount > 0 &&
            editor.contains(selection.getRangeAt(0).startContainer) &&
            editor.contains(selection.getRangeAt(0).endContainer);
          const retained = inside() ? selection.getRangeAt(0).cloneRange?.() : null;
          editor.focus({preventScroll:true});
          if (!inside()) {
            const range = retained || document.createRange();
            if (!retained) { range.selectNodeContents(editor); range.collapse(false); }
            selection.removeAllRanges();
            selection.addRange(range);
          }
        } else {
          const start = editor.selectionStart ?? editor.value.length;
          const end = editor.selectionEnd ?? start;
          editor.focus({preventScroll:true});
          editor.setSelectionRange(start,end);
        }
        return true;
      };
      const dispatchPaste = (editor, transfer) => {
        const event = new ClipboardEvent('paste', {bubbles:true,cancelable:true,composed:true,clipboardData:transfer});
        if (!event.clipboardData) return false;
        return !editor.dispatchEvent(event);
      };
      const pasteText = text => {
        if (location.protocol && location.protocol !== 'https:') return false;
        if (typeof text !== 'string' || !text.length || text.length > 1000000) return false;
        const editor = getPasteEditor();
        if (!editor) return false;
        try {
          if (!focusPasteEditor(editor)) return false;
          // Rich editors such as ProseMirror can consume the paste event directly.
          try {
            const transfer = new DataTransfer();
            transfer.setData('text/plain',text);
            if (dispatchPaste(editor,transfer)) return true;
          } catch (_) {}
          if (document.execCommand('insertText',false,text)) return true;
          // On iOS a native button -> JS call need not have editing activation.
          // Fall back to a literal insertion + input event, never HTML or submission.
          const before = new InputEvent('beforeinput',{bubbles:true,cancelable:true,inputType:'insertText',data:text});
          if (!editor.dispatchEvent(before)) return true;
          if (editor.tagName === 'TEXTAREA') {
            editor.setRangeText(text,editor.selectionStart,editor.selectionEnd,'end');
          } else {
            const selection = window.getSelection();
            if (!selection?.rangeCount) return false;
            const range = selection.getRangeAt(0);
            if (!editor.contains(range.startContainer) || !editor.contains(range.endContainer)) return false;
            const node = document.createTextNode(text);
            range.deleteContents();
            range.insertNode(node);
            range.setStartAfter(node);
            range.collapse(true);
            selection.removeAllRanges();
            selection.addRange(range);
          }
          editor.dispatchEvent(new InputEvent('input',{bubbles:true,inputType:'insertText',data:text}));
          return true;
        } catch (_) { return false; }
      };
      // Remember portal ownership only for the same connected composer and
      // route, not its transient editable child. Weak keys avoid retaining old DOM.
      const portalOwners = new WeakMap();
      const pasteFiles = async (files, route) => {
        if (!Array.isArray(files) || !files.length || files.length>12) return false;
        try {
          const transfer = new DataTransfer();
          let size = 0;
          for (const item of files) {
            if (typeof item.base64!=='string' || typeof item.name!=='string' || typeof item.mime!=='string') return false;
            // Bound encoded input before decoding. A typed-array loop avoids
            // millions of JS callback invocations from Uint8Array.from.
            if(item.base64.length>Math.ceil((16*1024*1024-size)/3)*4) return false;
            const raw = atob(item.base64);
            size += raw.length;
            if (size>16*1024*1024) return false;
            const bytes = new Uint8Array(raw.length);
            const chunk = 512*1024;
            for(let offset=0;offset<raw.length;offset+=chunk) {
              const end=Math.min(offset+chunk,raw.length);
              for(let i=offset;i<end;i++) bytes[i]=raw.charCodeAt(i);
              // Yield between large chunks so scrolling and web input stay
              // responsive, and never attach after the user switches chats.
              if(end<raw.length) {
                await new Promise(resolve=>setTimeout(resolve,0));
                if(composerRouteKey()!==route) return false;
              }
            }
            transfer.items.add(new File([bytes],item.name,{type:item.mime}));
          }
          if (transfer.files.length!==files.length) return false;
          const allImages = files.every(file=>file.mime.startsWith('image/'));
          const compatible = input => {
            if (!input || !input.isConnected || input.disabled || input.hasAttribute('capture') ||
                input.closest('[inert],[aria-hidden="true"]') ||
                input.parentElement?.closest('[hidden]') ||
                (files.length>1 && !input.multiple)) return false;
            const accepted = (input.accept || '').toLowerCase().split(',').map(x=>x.trim()).filter(Boolean);
            return !accepted.length || files.every(file=>accepted.some(a=>a==='*/*' ||
              (a.startsWith('.') ? file.name.toLowerCase().endsWith(a) :
              a.endsWith('/*') ? file.mime.toLowerCase().startsWith(a.slice(0,-1)) : file.mime.toLowerCase()===a)));
          };
          const ancestors = editor => {
            const scopes=[];
            for(let parent=editor.parentElement;parent && scopes.length<10;parent=parent.parentElement) {
              if(parent.matches('main,body,html,[role="main"]')) break;
              scopes.push(parent);
            }
            return scopes;
          };
          const rankInput = candidates => {
            const known = allImages ? ['upload-photos','upload-files'] : ['upload-files'];
            for (const id of known) {
              const matches=candidates.filter(input=>input.id===id);
              if(matches.length===1) return matches[0];
              if(matches.length>1) return null;
            }
            const general=candidates.filter(input=>!input.accept.trim());
            const photo=candidates.filter(input=>input.accept.trim().toLowerCase()==='image/*');
            if(allImages && photo.length===1) return photo[0];
            if(general.length===1) return general[0];
            return candidates.length===1 ? candidates[0] : null;
          };
          const uploadInputs = root => Array.from(root.querySelectorAll('input[type="file"]')).filter(compatible);
          const findUploadInput = (editor, beforeMenu) => {
            for(const scope of ancestors(editor)) {
              const candidates=uploadInputs(scope);
              if(candidates.length) return rankInput(candidates);
            }
            // Inputs can be rendered in a portal outside the composer.
            // Only known upload controls, or controls mounted by our menu action.
            const global=uploadInputs(document);
            const known=global.filter(input=>input.id==='upload-photos' || input.id==='upload-files');
            if(known.length) return rankInput(known);
            const owner = editor.closest('form,[data-testid="composer"]') || editor.parentElement;
            const owned = global.filter(input=>{
              const match=portalOwners.get(input);
              return match && match.route===route && match.owner===owner;
            });
            if(owned.length) return rankInput(owned);
            if(beforeMenu) {
              const mounted=rankInput(global.filter(input=>!beforeMenu.has(input)));
              if(mounted && owner) portalOwners.set(mounted,{route,owner});
              return mounted;
            }
            return null;
          };
          const findAttachmentMenu = editor => {
            const exact='#composer-plus-btn,button[data-testid="composer-plus-btn"],button[data-testid="composer-attachment-button"],button[data-testid="attach-file-button"]';
            for(const scope of ancestors(editor)) {
              const buttons=Array.from(scope.querySelectorAll(exact)).filter(button=>visible(button)&&!button.disabled);
              if(buttons.length===1) return buttons[0];
              if(buttons.length>1) return null;
            }
            const global=Array.from(document.querySelectorAll(exact)).filter(button=>visible(button)&&!button.disabled);
            return global.length===1 ? global[0] : null;
          };
          let editor=await waitForPasteEditor(route);
          if(!editor) return false;
          let chosen=findUploadInput(editor,null);
          let beforeMenu=null, openedMenu=false;
          // Home/new-chat layouts often mount the upload controls only after
          // opening +, and React may replace the composer during that operation.
          if(!chosen) {
            const menu=findAttachmentMenu(editor);
            if(menu && menu.getAttribute('aria-expanded')!=='true' && menu.getAttribute('data-state')!=='open') {
              beforeMenu=new Set(document.querySelectorAll('input[type="file"]'));
              menu.click();
              openedMenu=true;
            }
            // Also wait if an already-open menu is still mounting its controls.
            const attempts=menu ? 30 : 6;
            for(let attempt=0;attempt<attempts && !chosen;attempt++) {
              await new Promise(resolve=>setTimeout(resolve,60));
              if(composerRouteKey()!==route) return false;
              editor=getPasteEditor();
              if(editor) chosen=findUploadInput(editor,beforeMenu);
            }
          }
          if(composerRouteKey()!==route) return false;
          editor=getPasteEditor();
          if(!editor) return false;
          chosen=findUploadInput(editor,beforeMenu);
          if(chosen && compatible(chosen)) {
            chosen.files=transfer.files;
            if(chosen.files.length!==files.length) return false;
            chosen.dispatchEvent(new Event('input',{bubbles:true}));
            chosen.dispatchEvent(new Event('change',{bubbles:true}));
            return true;
          }
          // Do not retry by a second dispatch once a handler has claimed data:
          // that would risk duplicate attachments. Close only a menu we opened.
          if(openedMenu) {
            const menu=findAttachmentMenu(editor);
            if(menu && (menu.getAttribute('aria-expanded')==='true' || menu.getAttribute('data-state')==='open')) menu.click();
            editor=getPasteEditor();
          }
          if(composerRouteKey()!==route || !editor) return false;
          if(focusPasteEditor(editor) && dispatchPaste(editor,transfer)) return 'forwarded';
          // Some layouts only handle drag/drop. No duplicate when paste was claimed.
          const drop=new DragEvent('drop',{bubbles:true,cancelable:true,composed:true,dataTransfer:transfer});
          if(drop.dataTransfer && !editor.dispatchEvent(drop)) return 'forwarded';
          return false;
        } catch (_) { return false; }
      };
      const pasteClipboard = async (text, files) => {
        if (location.protocol && location.protocol !== 'https:') return 'page-changed';
        const route=composerRouteKey();
        const hasText=typeof text==='string' && text.length>0;
        const hasFiles=Array.isArray(files) && files.length>0;
        if(!hasText && !hasFiles) return 'empty';
        if(!await waitForPasteEditor(route)) return composerRouteKey()===route ? 'no-editor' : 'page-changed';
        const textOK=!hasText || pasteText(text);
        const fileOK=!hasFiles || await pasteFiles(files,route);
        if(composerRouteKey()!==route) return 'page-changed';
        if(fileOK==='forwarded') return textOK ? 'files-forwarded' : 'partial';
        if(textOK && fileOK) return 'ok';
        if((hasText && textOK) || (hasFiles && fileOK)) return 'partial';
        return hasFiles ? 'files-rejected' : 'no-editor';
      };
      // ChatGPT has both conventional and reversed timeline containers.
      // In column-reverse, scrollTop is zero at the bottom and negative above.
      const responseScrollBounds = el => {
        const extent = Math.max(0, el.scrollHeight-el.clientHeight);
        const reversed = getComputedStyle(el).flexDirection === 'column-reverse';
        return {min:reversed ? -extent : 0,max:reversed ? 0 : extent};
      };
      // On demand only. Resolve user-sent messages across supported transcript variants.
      const resolveResponses = () => {
        const route = composerRouteKey();
        const roleSelector = '[data-message-author-role="user"]';
        const turnSelector = '[data-turn="user"]';
        const unitSelector = '[data-content-search-unit-key$=":user"],[data-chatgpt-search-unit-key$=":user"]';
        const messageSelector = '[data-message-role="user"],[data-message-author="user"]';
        const headingSelector = '[data-conversation-role="user"]';
        const bodySelector = '[data-user-message-bubble]';
        const wrapperSelector = '[data-testid="conversation-turn"],[data-testid^="conversation-turn-"],[data-turn-id]';
        const assistantSelector = '[data-message-author-role="assistant"],[data-turn="assistant"],[data-message-role="assistant"],[data-message-author="assistant"],[data-content-search-unit-key$=":assistant"],[data-chatgpt-search-unit-key$=":assistant"],[data-conversation-role="assistant"],[data-assistant-markdown],[data-markdown-text-style="assistant-message"]';
        const markerSelector = [turnSelector,roleSelector,unitSelector,messageSelector,headingSelector,bodySelector].join(',');
        const root = document.scrollingElement;
        const isVisible = node => node.isConnected !== false &&
          !node.closest('[hidden],[inert],[aria-hidden="true"]') &&
          node.getClientRects().length > 0 && getComputedStyle(node).visibility !== 'hidden';
        const anchors = [];
        const seen = new Set();
        for (const marker of document.querySelectorAll(markerSelector)) {
          if (marker.closest('[hidden],[inert],[aria-hidden="true"]') || marker.closest(assistantSelector)) continue;
          const unit = marker.closest(unitSelector);
          const modernTurn = marker.closest('[data-content-search-turn-key]') || marker.closest('[data-turn-key]');
          // A mixed-role turn may contain the answer below the prompt.
          // Only promote to a wrapper when it contains no assistant marker.
          const legacyTurn = marker.closest(wrapperSelector);
          const userOnly = node => node && !node.querySelector?.(assistantSelector);
          const semantic = marker.closest(turnSelector) || marker.closest(messageSelector);
          const role = marker.closest(roleSelector);
          const bubble = marker.closest(bodySelector);
          const anchor = (userOnly(semantic) ? semantic : null) ||
            (userOnly(modernTurn) ? modernTurn : null) ||
            (userOnly(legacyTurn) ? legacyTurn : null) || unit || role || bubble ||
            (marker.getAttribute('data-conversation-role') === 'user' ? marker.parentElement : marker);
          if (!anchor || !userOnly(anchor) || seen.has(anchor) || !isVisible(anchor)) continue;
          // If a message body or heading also matched inside an already
          // recognized sent message, retain only its enclosing message anchor.
          let nested = false;
          for (let parent=anchor.parentElement; parent; parent=parent.parentElement) {
            if (seen.has(parent)) { nested=true; break; }
          }
          if (nested) continue;
          seen.add(anchor);
          const id = anchor.getAttribute('data-turn-id') || anchor.getAttribute('data-turn-key') ||
            anchor.getAttribute('data-content-search-turn-key') ||
            anchor.getAttribute('data-content-search-unit-key') || anchor.getAttribute('data-chatgpt-search-unit-key') ||
            marker.getAttribute('data-message-id') || anchor.getAttribute('data-message-id') ||
            anchor.getAttribute('id') ||
            (anchor.getAttribute('data-testid') !== 'conversation-turn' ? anchor.getAttribute('data-testid') : null) || null;
          anchors.push({node:anchor,id});
        }
        if (!anchors.length) return {error:'not-found'};

        // Group by actual scroll ancestor. A secondary pane/hidden duplicate
        // must not force the entire conversation onto document.scrollingElement.
        const scrollParent = node => {
          let hiddenFallback = null;
          for (let parent=node.parentElement; parent && parent!==root; parent=parent.parentElement) {
            if (parent === document.body || parent.clientHeight <= 80 || parent.scrollHeight <= parent.clientHeight+1) continue;
            const overflow = getComputedStyle(parent).overflowY;
            if (/^(auto|scroll|overlay)$/.test(overflow)) return parent;
            if (!hiddenFallback && overflow === 'hidden') hiddenFallback = parent;
          }
          return hiddenFallback || root;
        };
        const groups = new Map();
        for (const item of anchors) {
          const el=scrollParent(item.node);
          if (!el) continue;
          if (!groups.has(el)) groups.set(el,[]);
          groups.get(el).push(item);
        }
        if (!groups.size) return {error:'not-found'};
        const groupScore = ([el,items]) => {
          // Transcript wins over a sidebar/small panel, including when
          // content is mounted outside the first main in the document.
          const primary = items.some(item=>item.node.closest('main,[role="main"]'));
          const timeline = el.getAttribute?.('data-app-action-timeline-scroll') != null ||
            el.getAttribute?.('data-swipable-detail-body') != null;
          return (timeline ? 2000000 : 0) + (primary ? 1000000 : 0) + items.length*1000 + Math.min(el.clientHeight,999);
        };
        const [el,items] = Array.from(groups).sort((a,b)=>groupScore(b)-groupScore(a))[0];
        const isRoot=el===root;
        const current=el.scrollTop;
        const bounds=responseScrollBounds(el);
        const viewportTop=isRoot ? 0 : el.getBoundingClientRect().top+(el.clientTop||0);
        const inset=Math.max(12,parseFloat(getComputedStyle(el).scrollPaddingTop)||0);
        const candidates=items.map(item=>({...item,y:current+item.node.getBoundingClientRect().top-viewportTop-inset}))
          .filter(item=>Number.isFinite(item.y)).sort((a,b)=>a.y-b.y);
        if (!candidates.length) return {error:'not-found'};
        return {route,el,isRoot,current,bounds,inset,candidates};
      };
      const sameResponse=(a,b)=>a&&b&&(a.node===b.node || (a.id&&a.id===b.id));
      let responseListSnapshot=null, responseListGeneration=0;
      // Keep broad scroll anchors, but read only the prompt body for previews.
      const sentMessagePreview = node => {
        const body = '[data-user-message-bubble],[data-markdown-text-style="user-message"],[data-message-content],.whitespace-pre-wrap';
        const chrome = '[hidden],[inert],[aria-hidden="true"],.sr-only,.visually-hidden,[data-message-attribution],h1[data-conversation-role],h2[data-conversation-role],h3[data-conversation-role],h4[data-conversation-role],h5[data-conversation-role],h6[data-conversation-role],button,[role="button"],[role="status"],[role="toolbar"],[data-testid*="duration"],[data-testid*="status"],[data-testid*="action"],[data-testid*="processing"],script,style,svg';
        const attachments = 'img,video,audio,[data-attachment-id],[data-file-id],[data-testid*="attachment"],[data-testid*="file-preview"]';
        const primary = node.matches?.(body) ? [node] : Array.from(node.querySelectorAll?.(body)||[]);
        const roots = primary.length ? primary.filter(n=>!primary.some(p=>p!==n && p.contains(n))) : [node];
        const parts=[];
        let hasAttachment=false;
        const visit = n => {
          if(n.nodeType===3){parts.push(n.nodeValue||'');return;}
          if(n.matches?.(attachments)){hasAttachment=true;return;}
          if(n.matches?.(chrome))return;
          if(n.nodeType===1 && getComputedStyle(n).display==='none')return;
          if(n.childNodes) {
            for(const child of n.childNodes)visit(child);
            if(n.matches?.('div,p,li,br,pre,blockquote'))parts.push(' ');
          } else if(n.textContent) parts.push(n.textContent);
        };
        for(const root of roots)visit(root);
        hasAttachment=hasAttachment || !!node.querySelector?.(attachments);
        const text=parts.join('').trim().replace(/\\s+/g,' ');
        const chars=Array.from(text);
        return {preview:chars.slice(0,240).join('')+(chars.length>240?'…':''),hasAttachment};
      };
      const responseList = () => {
        const resolved=resolveResponses();
        if (resolved.error) { responseListSnapshot=null; return {ticket:'',items:[]}; }
        const {route,el,candidates}=resolved;
        const ticket=String(++responseListGeneration);
        // Only DOM identity and short plain-text previews, scoped to this page.
        responseListSnapshot={ticket,route,el,items:candidates};
        return {ticket,items:candidates.map((item,index)=>{
          return {index,...sentMessagePreview(item.node)};
        }).reverse()};
      };
      const clearResponseList = ticket => {
        if (responseListSnapshot?.ticket===ticket) responseListSnapshot=null;
        return true;
      };
      const selectResponse = (ticket,index) => {
        const snapshot=responseListSnapshot;
        if (!snapshot || snapshot.ticket!==ticket || snapshot.route!==composerRouteKey() ||
            !Number.isInteger(index) || !snapshot.items[index]) return 'not-found';
        responseListSnapshot=null;
        const resolved=resolveResponses();
        if (resolved.error || resolved.el!==snapshot.el) return 'not-found';
        const target=resolved.candidates.find(item=>sameResponse(item,snapshot.items[index]));
        return target ? jumpToResponse(resolved,target) : 'not-found';
      };
      const previousResponse = () => {
        const resolved=resolveResponses();
        if (resolved.error) { responseJump=null; return resolved.error; }
        const {route,el,current,bounds,candidates}=resolved;
        const clamp=y=>Math.max(bounds.min,Math.min(bounds.max,y));
        const newest=candidates[candidates.length-1];
        const previous=responseJump;
        let index=-1;
        if (previous && previous.route===route && previous.el===el && sameResponse(previous.newest,newest)) {
          const last=candidates.findIndex(item=>sameResponse(item,previous.target));
          if (last>=0 && Math.abs(current-clamp(candidates[last].y))<=24) {
            index=last-1;
            if (index<0) return 'at-start';
          }
        }
        if (index<0) {
          // From the bottom, read the latest sent message, even if its start
          // is already on screen. From a manual position, move strictly up.
          if (bounds.max-current<=24) index=candidates.length-1;
          else {
            for (let k=candidates.length-1;k>=0;k--) {
              if (candidates[k].y<current-2) { index=k; break; }
            }
          }
        }
        if (index<0) { responseJump=null; return 'at-start'; }
        return jumpToResponse(resolved,candidates[index]);
      };
      const jumpToResponse = (resolved,target) => {
        const {route,el,isRoot,bounds,inset,candidates}=resolved;
        const newest=candidates[candidates.length-1];
        const top=Math.max(bounds.min,Math.min(bounds.max,target.y));
        touchedPath=location.pathname;
        pendingScrollRestore=null;
        const jump={route,el,newest,target};
        responseJump=jump;
        // Keep the ordinary edge-navigation and persistence bridge pointed
        // at this same transcript, even when it is not the first main.
        scroller=el;
        scrollPath=location.pathname;

        // Always jump immediately, including pages that set scroll-behavior:
        // smooth. Use a direct assignment with a temporary CSS override if
        // WebKit does not accept/execute the instant option.
        const move=position=>{
          try { el.scrollTo({top:position,behavior:'instant'}); } catch (_) {}
          if (Math.abs(el.scrollTop-position)<=2) return;
          const style=el.style;
          const old=style?.getPropertyValue('scroll-behavior')||'';
          const priority=style?.getPropertyPriority('scroll-behavior')||'';
          try {
            style?.setProperty('scroll-behavior','auto','important');
            el.scrollTop=position;
          } finally {
            if (old) style?.setProperty('scroll-behavior',old,priority);
            else style?.removeProperty('scroll-behavior');
          }
        };
        move(top);
        if (Math.abs(el.scrollTop-top)>3) {
          responseJump=null;
          return 'blocked';
        }
        // Correct a single immediate layout/scroll-anchor adjustment by the
        // host SPA. Never start a timer loop or fight a subsequent user tap.
        if (typeof requestAnimationFrame==='function') requestAnimationFrame(()=>{
          if (responseJump!==jump || composerRouteKey()!==route || !el.isConnected ||
              !target.node.isConnected) return;
          const start=isRoot ? 0 : el.getBoundingClientRect().top+(el.clientTop||0);
          const limits=responseScrollBounds(el);
          const updated=Math.max(limits.min,Math.min(limits.max,
            el.scrollTop+target.node.getBoundingClientRect().top-start-inset));
          if (Math.abs(el.scrollTop-updated)>3) move(updated);
        });
        return 'jumped';
      };

      window.__chatWrapper = {
        pasteText,
        previousResponse,
        responseList,
        selectResponse,
        clearResponseList,
        pasteClipboard,
        position: scrollPosition,
        scrollSnapshot,
        scrollToEdge: edge => {
          responseJump = null;
          pendingScrollRestore = null;
          // Explicit edge commands may target the most recently scrolled
          // pane outside a chat, including a settings dialog.
          const pageTarget = !isConversationPath(location.pathname) &&
            scrollPath === location.pathname && pageScrollTarget?.isConnected &&
            !pageScrollTarget.closest?.('[hidden],[inert],[aria-hidden="true"]') &&
            pageScrollTarget.scrollHeight > pageScrollTarget.clientHeight + 1 ? pageScrollTarget : null;
          const el = pageTarget || find();
          if (!el) return false;
          const bounds = responseScrollBounds(el);
          const top = edge === 'top' ? bounds.min : bounds.max;
          if (typeof el.scrollTo === 'function') {
            try { el.scrollTo({top, behavior: 'smooth'}); return true; } catch (_) {}
          }
          el.scrollTop = top;
          return true;
        },
        restore: (path, y) => {
          if (!isConversationPath(path) || path !== location.pathname || path === touchedPath || !Number.isFinite(y) || y <= 0) return;
          const restore = {path};
          pendingScrollRestore = restore;
          let attempts = 0;
          const apply = () => {
            if (pendingScrollRestore !== restore) return;
            if (path !== location.pathname || attempts++ >= 8) {
              pendingScrollRestore = null;
              return;
            }
            const el = find();
            if (el && !el.closest?.('[hidden],[inert],[aria-hidden="true"],[role="dialog"],[role="menu"]') &&
                el.scrollHeight - el.clientHeight >= y - 2) {
              el.scrollTop = y;
              pendingScrollRestore = null;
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
      const boot = () => {
        if (!document.body) return;
        document.body.querySelectorAll(selector).forEach(hide);
        const pending = new Set();
        let timer = null, queuedAt = 0;
        const transcript = '[data-message-author-role],[data-testid^="conversation-turn-"],[data-message-role],[data-message-author],[data-turn],[data-turn-key],[data-content-search-turn-key],[data-content-search-unit-key],[data-chatgpt-search-unit-key],[data-conversation-transcript]';
        const flush = () => {
          const now = performance.now();
          // Give active scroll gestures priority, but bound banner delay.
          if (now-lastScrollAt < 250 && now-queuedAt < 1800) {
            timer = setTimeout(flush,300); return;
          }
          timer = null;
          const roots = Array.from(pending);
          pending.clear();
          for (const n of roots) {
            if (!n.isConnected || n.closest(transcript)) continue;
            if (n.matches(selector)) hide(n);
            else if (n.childElementCount) {
              for (const a of n.querySelectorAll(selector)) if (!a.closest(transcript)) hide(a);
            }
          }
        };
        new MutationObserver(records => {
          for (const r of records) {
            if (r.target.closest?.(transcript)) continue;
            for (const n of r.addedNodes) {
              if (!(n instanceof Element) || n.closest(transcript)) continue;
              if (!n.childElementCount && !n.matches(selector)) continue;
              if (pending.size >= 32) { pending.clear(); pending.add(document.body); break; }
              if (!pending.has(document.body)) pending.add(n);
            }
            if (pending.has(document.body)) break;
          }
          if (!pending.size || timer !== null) return;
          queuedAt = performance.now();
          timer = setTimeout(flush,400);
        }).observe(document.body, {childList:true, subtree:true});
      };
      if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', boot, {once:true});
      else boot();
    })();
    """
}
