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
                        browser.handleSceneActive()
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
    enum Kind: Equatable { case info, success, warning, error }
    let id = UUID()
    let text: String
    let kind: Kind
    let actionTitle: String?
    let action: (() -> Void)?

    init(text: String, kind: Kind, actionTitle: String? = nil, action: (() -> Void)? = nil) {
        self.text = text
        self.kind = kind
        self.actionTitle = actionTitle
        self.action = action
    }

    static func == (lhs: BrowserNotice, rhs: BrowserNotice) -> Bool {
        lhs.id == rhs.id && lhs.text == rhs.text && lhs.kind == rhs.kind && lhs.actionTitle == rhs.actionTitle
    }
}

@MainActor
final class BrowserProgressState: ObservableObject {
    @Published var progress: Double?
}

@MainActor
final class BrowserFailureState: ObservableObject {
    @Published var failure: String?
}

@MainActor
final class BrowserBannerState: ObservableObject {
    @Published var isOffline = false
    @Published var imageLoading = false
    @Published var notice: BrowserNotice?
}

@MainActor
final class BrowserDownloadState: ObservableObject {
    @Published var download: DownloadedFile?
    @Published var downloadCount = 0
    @Published var downloadProgress: Double?
    @Published var activeDownloadName: String?
    @Published var canCancelDownloads = false
}

@MainActor
final class BrowserToolbarState: ObservableObject {
    @Published var canGoBack = false
    @Published var canGoForward = false
    @Published var capturingScreenshot = false
    @Published var pasting = false
    @Published var toolbarSettings = ToolbarConfiguration()
}

@MainActor
final class BrowserPresentationState: ObservableObject {
    @Published var showDownloads = false
    @Published var showSettings = false
    @Published var checkingForUpdates = false
}

/// Domain-isolated observable state container so high-frequency updates
/// (page load progress, 10 Hz download progress, transient banners, continuous
/// slider drags) only invalidate their own minimal SwiftUI subtree.
@MainActor
final class BrowserStatus {
    let progressState = BrowserProgressState()
    let failureState = BrowserFailureState()
    let bannerState = BrowserBannerState()
    let downloadState = BrowserDownloadState()
    let toolbarState = BrowserToolbarState()
    let presentationState = BrowserPresentationState()

    var progress: Double? {
        get { progressState.progress }
        set { if progressState.progress != newValue { progressState.progress = newValue } }
    }
    var failure: String? {
        get { failureState.failure }
        set { if failureState.failure != newValue { failureState.failure = newValue } }
    }
    var download: DownloadedFile? {
        get { downloadState.download }
        set { if downloadState.download?.id != newValue?.id { downloadState.download = newValue } }
    }
    var showDownloads: Bool {
        get { presentationState.showDownloads }
        set { if presentationState.showDownloads != newValue { presentationState.showDownloads = newValue } }
    }
    var showSettings: Bool {
        get { presentationState.showSettings }
        set { if presentationState.showSettings != newValue { presentationState.showSettings = newValue } }
    }
    var toolbarSettings: ToolbarConfiguration {
        get { toolbarState.toolbarSettings }
        set { if toolbarState.toolbarSettings != newValue { toolbarState.toolbarSettings = newValue } }
    }
    var checkingForUpdates: Bool {
        get { presentationState.checkingForUpdates }
        set { if presentationState.checkingForUpdates != newValue { presentationState.checkingForUpdates = newValue } }
    }
    var downloadCount: Int {
        get { downloadState.downloadCount }
        set { if downloadState.downloadCount != newValue { downloadState.downloadCount = newValue } }
    }
    var downloadProgress: Double? {
        get { downloadState.downloadProgress }
        set { if downloadState.downloadProgress != newValue { downloadState.downloadProgress = newValue } }
    }
    var activeDownloadName: String? {
        get { downloadState.activeDownloadName }
        set { if downloadState.activeDownloadName != newValue { downloadState.activeDownloadName = newValue } }
    }
    var imageLoading: Bool {
        get { bannerState.imageLoading }
        set { if bannerState.imageLoading != newValue { bannerState.imageLoading = newValue } }
    }
    var canGoBack: Bool {
        get { toolbarState.canGoBack }
        set { if toolbarState.canGoBack != newValue { toolbarState.canGoBack = newValue } }
    }
    var canGoForward: Bool {
        get { toolbarState.canGoForward }
        set { if toolbarState.canGoForward != newValue { toolbarState.canGoForward = newValue } }
    }
    var capturingScreenshot: Bool {
        get { toolbarState.capturingScreenshot }
        set { if toolbarState.capturingScreenshot != newValue { toolbarState.capturingScreenshot = newValue } }
    }
    var pasting: Bool {
        get { toolbarState.pasting }
        set { if toolbarState.pasting != newValue { toolbarState.pasting = newValue } }
    }
    var canCancelDownloads: Bool {
        get { downloadState.canCancelDownloads }
        set { if downloadState.canCancelDownloads != newValue { downloadState.canCancelDownloads = newValue } }
    }
    var notice: BrowserNotice? {
        get { bannerState.notice }
        set { if bannerState.notice != newValue { bannerState.notice = newValue } }
    }
    var isOffline: Bool {
        get { bannerState.isOffline }
        set { if bannerState.isOffline != newValue { bannerState.isOffline = newValue } }
    }
}

struct DownloadedFile: Identifiable {
    let id = UUID()
    let url: URL
    let title: String?

    init(url: URL, title: String? = nil) {
        self.url = url
        self.title = title
    }
}

struct BrowserScreen: View {
    let browser: Browser
    let status: BrowserStatus

    var body: some View {
        ZStack {
            Color(white: 0.06).ignoresSafeArea()
            WebSurfaceHost(
                browser: browser,
                toolbarState: status.toolbarState,
                failureState: status.failureState
            )
            FailureOverlayView(browser: browser, failureState: status.failureState, bannerState: status.bannerState)
        }
        .overlay(alignment: .top) {
            VStack(spacing: 0) {
                TopProgressStrip(progressState: status.progressState)
                TopStatusBanners(browser: browser, bannerState: status.bannerState)
                TopDownloadBanners(browser: browser, downloadState: status.downloadState)
            }
        }
        .modifier(BrowserSheetHost(browser: browser, presentationState: status.presentationState))
    }
}

private struct WebSurfaceHost: View {
    let browser: Browser
    @ObservedObject var toolbarState: BrowserToolbarState
    @ObservedObject var failureState: BrowserFailureState

    var body: some View {
        WebContainer(
            browser: browser,
            canBack: toolbarState.canGoBack,
            canForward: toolbarState.canGoForward,
            capturing: toolbarState.capturingScreenshot,
            pasting: toolbarState.pasting,
            toolbarSettings: toolbarState.toolbarSettings
        )
        // Keep the top safe area for the status bar, but let ChatGPT
        // use the bottom Home Indicator inset instead of wasting it as a blank gap.
        // The container-only region keeps keyboard avoidance intact.
        .ignoresSafeArea(.container, edges: .bottom)
        .accessibilityHidden(failureState.failure != nil)
    }
}

private struct FailureOverlayView: View {
    let browser: Browser
    @ObservedObject var failureState: BrowserFailureState
    @ObservedObject var bannerState: BrowserBannerState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if let failure = failureState.failure {
                let offline = bannerState.isOffline
                    || failure == NSLocalizedString("You're offline. Check your connection and try again.", comment: "")
                VStack(spacing: 20) {
                    ZStack {
                        Circle()
                            .fill(Color.white.opacity(0.08))
                            .frame(width: 64, height: 64)
                            .overlay(
                                Circle()
                                    .stroke(Color.white.opacity(0.14), lineWidth: 0.5)
                            )
                        Image(systemName: offline ? "wifi.slash" : "exclamationmark.triangle")
                            .font(.system(size: 28, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityHidden(true)

                    VStack(spacing: 8) {
                        Text(NSLocalizedString("Unable to load page", comment: ""))
                            .font(.title3.weight(.semibold))
                            .multilineTextAlignment(.center)
                        Text(failure)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: 340)

                    VStack(spacing: 10) {
                        Button {
                            browser.retry()
                        } label: {
                            Text(NSLocalizedString("Try again", comment: ""))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 24)
                                .frame(minWidth: 168, minHeight: 46)
                                .background(Color.white, in: Capsule())
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)

                        Button {
                            browser.openHome()
                        } label: {
                            Text(NSLocalizedString("New chat", comment: ""))
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.secondary)
                                .frame(minWidth: 120, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(28)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(white: 0.06))
                .transition(.opacity)
            }
        }
        .animation(MotionTokens.SwiftUIMotion.standard(reduceMotion: reduceMotion), value: failureState.failure != nil)
    }
}

private struct TopProgressStrip: View {
    @ObservedObject var progressState: BrowserProgressState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .leading) {
            if let progress = progressState.progress {
                let clamped = max(0.04, min(progress, 1.0))
                Rectangle()
                    .fill(
                        LinearGradient(
                            colors: [Color.accentColor.opacity(0.85), Color.primary.opacity(0.95)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(height: 2)
                    .scaleEffect(x: clamped, y: 1, anchor: .leading)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 2, maxHeight: 2)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .animation(MotionTokens.SwiftUIMotion.progress(reduceMotion: reduceMotion), value: progressState.progress)
    }
}

/// Interactive 1:1 upward swipe dismissal with soft downward rubber-banding
/// and velocity projection so top banners feel fluid and interruptible.
private struct InteractiveDismissBanner<Content: View>: View {
    let reduceMotion: Bool
    let onDismiss: () -> Void
    @ViewBuilder let content: () -> Content
    @GestureState private var gestureActive = false
    @State private var dragOffset: CGFloat = 0
    @State private var dismissed = false

    var body: some View {
        let upProgress = Double(min(1, max(0, -dragOffset / 72)))
        content()
            .offset(y: reduceMotion ? 0 : dragOffset)
            .opacity(reduceMotion ? 1.0 : (1.0 - upProgress * 0.45))
            .gesture(
                DragGesture(minimumDistance: 10)
                    .updating($gestureActive) { _, active, _ in
                        active = true
                    }
                    .onChanged { value in
                        let dy = value.translation.height
                        guard abs(dy) >= abs(value.translation.width) * 0.75 || dragOffset != 0 else { return }
                        if dy < 0 {
                            dragOffset = dy
                        } else {
                            dragOffset = MotionTokens.Geometry.rubberband(dy, dimension: 24, constant: 0.35)
                        }
                    }
                    .onEnded { value in
                        let dy = value.translation.height
                        let predicted = value.predictedEndTranslation.height
                        let vertical = abs(dy) > abs(value.translation.width)
                            || abs(predicted) > abs(value.predictedEndTranslation.width)
                        if vertical && (dy < -18 || predicted < -54) {
                            dismissed = true
                            onDismiss()
                        } else {
                            withAnimation(MotionTokens.SwiftUIMotion.snappy(reduceMotion: reduceMotion)) {
                                dragOffset = 0
                            }
                        }
                    }
            )
            .onChange(of: gestureActive) { active in
                if !active && !dismissed && dragOffset != 0 {
                    withAnimation(MotionTokens.SwiftUIMotion.snappy(reduceMotion: reduceMotion)) {
                        dragOffset = 0
                    }
                }
            }
    }
}

private struct TopStatusBanners: View {
    let browser: Browser
    @ObservedObject var bannerState: BrowserBannerState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private func noticeActionButton(title: String, action: @escaping () -> Void) -> some View {
        Button {
            browser.dismissNotice()
            action()
        } label: {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.primary.opacity(0.14), in: Capsule())
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
    }

    private func noticeSymbol(_ kind: BrowserNotice.Kind) -> String {
        switch kind {
        case .info: return "info.circle.fill"
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.circle.fill"
        }
    }

    private func noticeTint(_ kind: BrowserNotice.Kind) -> Color {
        switch kind {
        case .info: return .secondary
        case .success: return .green
        case .warning: return .yellow
        case .error: return .red
        }
    }

    private func noticeBorderColor(_ kind: BrowserNotice.Kind) -> Color {
        switch kind {
        case .info: return Color.white.opacity(0.14)
        case .success: return Color.green.opacity(0.28)
        case .warning: return Color.yellow.opacity(0.28)
        case .error: return Color.red.opacity(0.30)
        }
    }

    private var bannerTransition: AnyTransition {
        MotionTokens.SwiftUIMotion.bannerTransition(reduceMotion: reduceMotion)
    }

    private var bannerAnimation: Animation {
        MotionTokens.SwiftUIMotion.standard(reduceMotion: reduceMotion)
    }

    var body: some View {
        VStack(spacing: 0) {
            if bannerState.isOffline {
                HStack(spacing: 8) {
                    Image(systemName: "wifi.slash")
                        .foregroundStyle(.orange)
                    Text(NSLocalizedString("No internet connection", comment: ""))
                        .font(.footnote.weight(.medium))
                    Spacer(minLength: 8)
                    Button {
                        browser.retry()
                    } label: {
                        Text(NSLocalizedString("Retry", comment: ""))
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Color.primary.opacity(0.14), in: Capsule())
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                }
                .padding(.leading, 14)
                .padding(.trailing, 6)
                .padding(.vertical, 2)
                .background {
                    if reduceTransparency {
                        Capsule().fill(Color(white: 0.14))
                    } else {
                        Capsule().fill(.ultraThinMaterial)
                    }
                }
                .overlay(Capsule().stroke(Color.orange.opacity(0.26), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.26), radius: 10, y: 4)
                .frame(maxWidth: 560)
                .padding(.horizontal, 12)
                .padding(.top, 6)
                .transition(bannerTransition)
            }
            if let notice = bannerState.notice {
                InteractiveDismissBanner(reduceMotion: reduceMotion, onDismiss: { browser.dismissNotice() }) {
                    HStack(alignment: dynamicTypeSize.isAccessibilitySize ? .top : .center, spacing: 10) {
                        Image(systemName: noticeSymbol(notice.kind))
                            .foregroundStyle(noticeTint(notice.kind))
                            .padding(.top, dynamicTypeSize.isAccessibilitySize ? 2 : 0)
                        if dynamicTypeSize.isAccessibilitySize {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(notice.text)
                                    .font(.footnote.weight(.medium))
                                    .fixedSize(horizontal: false, vertical: true)
                                if let actionTitle = notice.actionTitle, let action = notice.action {
                                    noticeActionButton(title: actionTitle, action: action)
                                }
                            }
                        } else {
                            Text(notice.text)
                                .font(.footnote.weight(.medium))
                                .lineLimit(4)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 4)
                        if !dynamicTypeSize.isAccessibilitySize,
                           let actionTitle = notice.actionTitle, let action = notice.action {
                            noticeActionButton(title: actionTitle, action: action)
                        }
                        Button { browser.dismissNotice() } label: {
                            Image(systemName: "xmark")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(NSLocalizedString("Dismiss", comment: "")))
                    }
                    .padding(.leading, 14)
                    .padding(.trailing, 2)
                    .padding(.vertical, 2)
                    .background {
                        if reduceTransparency {
                            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(white: 0.14))
                        } else {
                            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.regularMaterial)
                        }
                    }
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(noticeBorderColor(notice.kind), lineWidth: 0.5)
                    )
                    .shadow(color: .black.opacity(0.28), radius: 12, y: 4)
                    .frame(maxWidth: 560)
                    .padding(.horizontal, 12)
                    .padding(.top, 6)
                }
                .id(notice.id)
                .transition(bannerTransition)
            }
            if bannerState.imageLoading {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(NSLocalizedString("Opening image…", comment: ""))
                        .font(.footnote.weight(.medium))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background {
                    if reduceTransparency {
                        Capsule().fill(Color(white: 0.14))
                    } else {
                        Capsule().fill(.regularMaterial)
                    }
                }
                .overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.24), radius: 10, y: 4)
                .padding(.top, 6)
                .allowsHitTesting(false)
                .transition(bannerTransition)
            }
        }
        .animation(bannerAnimation, value: bannerState.isOffline)
        .animation(bannerAnimation, value: bannerState.notice)
        .animation(bannerAnimation, value: bannerState.imageLoading)
    }
}

private struct TopDownloadBanners: View {
    let browser: Browser
    @ObservedObject var downloadState: BrowserDownloadState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var bannerTransition: AnyTransition {
        MotionTokens.SwiftUIMotion.bannerTransition(reduceMotion: reduceMotion)
    }

    private var bannerAnimation: Animation {
        MotionTokens.SwiftUIMotion.standard(reduceMotion: reduceMotion)
    }

    private func downloadCompleteActions(for file: DownloadedFile) -> some View {
        HStack(spacing: 0) {
            Button {
                browser.openDownloadedFile(file)
            } label: {
                Text(NSLocalizedString("Open", comment: ""))
                    .font(.footnote.weight(.semibold))
                    .lineLimit(1)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.primary.opacity(0.14), in: Capsule())
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .fixedSize()
            Button {
                browser.shareDownloadedFile(file)
            } label: {
                Image(systemName: "square.and.arrow.up")
                    .font(.footnote.weight(.semibold))
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(NSLocalizedString("Share", comment: "")))
            Button { downloadState.download = nil } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(NSLocalizedString("Dismiss", comment: "")))
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if downloadState.downloadCount > 0 {
                HStack(spacing: 10) {
                    Button { browser.openDownloadsHub() } label: {
                        HStack(spacing: 10) {
                            if let fraction = downloadState.downloadProgress {
                                ProgressView(value: fraction)
                                    .frame(width: 64)
                            } else {
                                ProgressView()
                            }
                            Text(downloadState.downloadCount > 1
                                 ? String(format: NSLocalizedString("Downloading %d files…", comment: ""), downloadState.downloadCount)
                                 : (downloadState.activeDownloadName ?? NSLocalizedString("Downloading file…", comment: "")))
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 4)
                            if let fraction = downloadState.downloadProgress {
                                Text(fraction, format: .percent.precision(.fractionLength(0)))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if downloadState.canCancelDownloads {
                        Button { browser.cancelActiveDownloads() } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 21))
                                .foregroundStyle(.secondary)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(NSLocalizedString("Cancel downloads", comment: "")))
                    }
                }
                .padding(.leading, 12)
                .padding(.trailing, downloadState.canCancelDownloads ? 2 : 12)
                .padding(.vertical, 2)
                .background {
                    if reduceTransparency {
                        RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(white: 0.14))
                    } else {
                        RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.regularMaterial)
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Color.white.opacity(0.14), lineWidth: 0.5)
                )
                .shadow(color: .black.opacity(0.28), radius: 12, y: 4)
                .frame(maxWidth: 560)
                .padding(.horizontal, 12)
                .padding(.top, 6)
                .transition(bannerTransition)
            }
            if let file = downloadState.download {
                InteractiveDismissBanner(reduceMotion: reduceMotion, onDismiss: { downloadState.download = nil }) {
                    Group {
                        if dynamicTypeSize >= .xxLarge {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(alignment: .top, spacing: 6) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.green)
                                        .padding(.top, 2)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(file.title ?? NSLocalizedString("Download complete", comment: ""))
                                            .font(.footnote.weight(.semibold))
                                            .fixedSize(horizontal: false, vertical: true)
                                        Text(file.url.lastPathComponent)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                            .truncationMode(.middle)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                downloadCompleteActions(for: file)
                                    .frame(maxWidth: .infinity, alignment: .trailing)
                            }
                        } else {
                            HStack(spacing: 6) {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(file.title ?? NSLocalizedString("Download complete", comment: ""))
                                        .font(.footnote.weight(.semibold))
                                        .lineLimit(1)
                                    Text(file.url.lastPathComponent)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                downloadCompleteActions(for: file)
                            }
                        }
                    }
                    .padding(.leading, 12)
                    .padding(.trailing, 2)
                    .padding(.vertical, 2)
                    .background {
                        if reduceTransparency {
                            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(white: 0.14))
                        } else {
                            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.regularMaterial)
                        }
                    }
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(Color.green.opacity(0.28), lineWidth: 0.5)
                    )
                    .shadow(color: .black.opacity(0.28), radius: 12, y: 4)
                    .frame(maxWidth: 560)
                    .padding(.horizontal, 12)
                    .padding(.top, 6)
                }
                .id(file.id)
                .transition(bannerTransition)
            }
        }
        .animation(bannerAnimation, value: downloadState.downloadCount > 0)
        .animation(bannerAnimation, value: downloadState.download?.id)
    }
}

private struct BrowserSheetHost: ViewModifier {
    let browser: Browser
    @ObservedObject var presentationState: BrowserPresentationState

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $presentationState.showDownloads) {
                DownloadsScreen(browser: browser, downloadState: browser.status.downloadState)
            }
            .sheet(isPresented: $presentationState.showSettings) {
                ToolbarSettingsScreen(
                    browser: browser,
                    toolbarState: browser.status.toolbarState,
                    presentationState: browser.status.presentationState
                )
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
        surface.historyItems = { [weak browser] forward in
            browser?.historyMenuEntries(forward: forward) ?? []
        }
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
        surface.copyLastResponse = { [weak browser] in browser?.copyLatestResponse() }
        surface.copyChatLink = { [weak browser] in browser?.copyCurrentChatLink() }
        surface.openChatLinks = { [weak browser] in browser?.openChatLinks() }
        surface.exportChat = { [weak browser] in browser?.exportConversation() }
        surface.adjustPageZoom = { [weak browser] delta, announceVisually in
            browser?.adjustPageZoom(delta, announceVisually: announceVisually)
        }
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
    private var settingsSaveWorkItem: DispatchWorkItem?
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
    private let downloadFileQueue = DispatchQueue(label: "com.quangtruong.chatgptweb.downloadFiles")
    private var reconnectPending = false
    private var isSceneActive = false
    var started = false
    private var terminated = false
    private var restoring: URL?
    private var navigationRevision = 0
    private var openingResponseList = false
    private var openingChatLinks = false
    private var exportToken: UUID?
    private var exportingConversation: Bool { exportToken != nil }
    private var showImmediateProgressOnStart = false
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
    private var downloadEpoch: UInt64 = 0
    private var startingDownloads = 0
    private var cancellingDownloads: Set<ObjectIdentifier> = []
    private var rejectedDownloads: Set<ObjectIdentifier> = []
    private var recentDownloadRequests: [URL: Date] = [:]
    private var lastExternalURL: URL?
    private var pendingImageID: String?
    private var pendingImageURL: URL?
    private var imagePreviewToken: UUID?
    private var lastExternalOpenAt = Date.distantPast

    private func clearPendingImagePreview() {
        pendingImageID = nil
        pendingImageURL = nil
        imagePreviewToken = nil
        status.imageLoading = false
    }
    private var noticeDismissTask: Task<Void, Never>?
    private let tapFeedback = UIImpactFeedbackGenerator(style: .light)
    private let notificationFeedback = UINotificationFeedbackGenerator()
    private let performanceLogger = Logger(subsystem: "com.quangtruong.chatgptweb", category: "Performance")
    private var lastHapticAt = Date.distantPast
    private var pendingMediaRequests: [AVMediaType: Task<Bool, Never>] = [:]
    private var isAwaitingMediaPermission: Bool { !pendingMediaRequests.isEmpty }

    func showNotice(_ key: String, kind: BrowserNotice.Kind = .error,
                    actionTitle: String? = nil, action: (() -> Void)? = nil) {
        showFormattedNotice(NSLocalizedString(key, comment: ""), kind: kind, actionTitle: actionTitle, action: action)
    }

    private func showFormattedNotice(_ text: String, kind: BrowserNotice.Kind = .info,
                                     actionTitle: String? = nil, action: (() -> Void)? = nil) {
        noticeDismissTask?.cancel()
        let notice = BrowserNotice(text: text, kind: kind, actionTitle: actionTitle, action: action)
        status.notice = notice
        if UIAccessibility.isVoiceOverRunning {
            UIAccessibility.post(notification: .announcement, argument: text)
        }
        let hasAction = actionTitle != nil && action != nil
        let duration: UInt64 = UIAccessibility.isVoiceOverRunning
            ? (hasAction ? 6_500_000_000 : 5_500_000_000)
            : (hasAction ? 4_800_000_000 : 3_600_000_000)
        let id = notice.id
        noticeDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: duration)
            guard !Task.isCancelled, let self, self.status.notice?.id == id else { return }
            self.status.notice = nil
        }
    }

    private func openAppSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    func dismissNotice() {
        noticeDismissTask?.cancel()
        noticeDismissTask = nil
        status.notice = nil
    }

    private func updateIdleTimer() {
        let shouldKeepAwake = isSceneActive && status.toolbarSettings.keepScreenAwake
        if UIApplication.shared.isIdleTimerDisabled != shouldKeepAwake {
            UIApplication.shared.isIdleTimerDisabled = shouldKeepAwake
        }
    }

    func handleSceneActive() {
        isSceneActive = true
        updateIdleTimer()
        recover()
    }

    func handleSceneInactive() {
        isSceneActive = false
        updateIdleTimer()
        // System TCC ("Allow Camera") and pasteboard ("Allow Paste") prompts
        // temporarily transition scenePhase to .inactive; keep in-flight paste
        // and permission requests alive, while releasing an active camera stream.
        if !isAwaitingMediaPermission {
            cancelQuickCamera()
        }
        flushToolbarSettingsPersistence()
        releaseIdleResources()
        save()
    }

    func handleSceneBackground() {
        isSceneActive = false
        updateIdleTimer()
        clearPendingImagePreview()
        cancelClipboardPicker()
        cancelQuickCamera()
        cancelScreenshot()
        cancelPaste()
        flushToolbarSettingsPersistence()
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
        webView.pageZoom = CGFloat(initialSettings.webPageZoom)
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
                if (self.pendingImageID != nil || self.imagePreviewToken != nil), self.webView.url != self.pendingImageURL {
                    self.clearPendingImagePreview()
                }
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
            guard let raw = body["url"] as? String,
                  let url = Self.parsedExternalBridgeURL(from: raw) else { return }
            let explicit = (body["explicit"] as? Bool) == true
            guard Self.directDownloadURL(url) ||
                  (explicit && (Self.internalURL(url) || Self.validatedExternalWebURL(url) != nil)) else { return }
            startFileDownload(URLRequest(url: url))

        case "openURL":
            guard let raw = body["url"] as? String,
                  let url = Self.parsedExternalBridgeURL(from: raw) else { return }
            if Self.oauthNavigationURL(url, from: webView.url) {
                webView.load(URLRequest(url: url))
            } else if Self.directDownloadURL(url) {
                startFileDownload(URLRequest(url: url))
            } else if let externalWebURL = Self.validatedExternalWebURL(url), !Self.internalURL(externalWebURL) {
                openExternal(externalWebURL)
            } else if let appURL = Self.safeExternalAppURL(url) {
                openExternal(appURL)
            }

        case "imageLoading":
            guard imagePreviewToken == nil,
                  let id = body["id"] as? String, id.count <= 80 else { return }
            if pendingImageID != nil, pendingImageURL == webView.url { return }
            if let root = presenter(), Self.hasActiveImagePreview(from: root) {
                return
            }
            pendingImageID = id
            pendingImageURL = webView.url
            status.imageLoading = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
                guard let self, self.pendingImageID == id, self.imagePreviewToken == nil else { return }
                self.clearPendingImagePreview()
            }

        case "imageFailed":
            guard imagePreviewToken == nil,
                  let id = body["id"] as? String, pendingImageID == id else { return }
            clearPendingImagePreview()

        case "imagePreview":
            guard imagePreviewToken == nil,
                  let id = body["id"] as? String, pendingImageID == id else { return }
            pendingImageID = nil
            guard let encoded = body["base64"] as? String, encoded.utf8.count <= 22_369_624 else {
                clearPendingImagePreview()
                showNotice("Unable to preview this image.")
                return
            }
            let token = UUID()
            imagePreviewToken = token
            status.imageLoading = true
            let revision = navigationRevision
            let sourceURL = webView.url
            pendingImageURL = sourceURL
            Task { @MainActor [weak self] in
                do {
                    let file = try await Task.detached(priority: .userInitiated) {
                        try ImagePreviewFile.create(base64: encoded)
                    }.value
                    let tempFolder = file.deletingLastPathComponent()
                    var handedOff = false
                    defer {
                        if !handedOff {
                            try? FileManager.default.removeItem(at: tempFolder)
                        }
                    }
                    guard QLPreviewController.canPreview(file as NSURL) else {
                        if let browser = self, browser.imagePreviewToken == token {
                            browser.clearPendingImagePreview()
                            if browser.navigationRevision == revision,
                               browser.webView.url == sourceURL,
                               !browser.terminated,
                               browser.status.failure == nil {
                                browser.showNotice("Unable to preview this image.")
                            }
                        }
                        return
                    }
                    for attempt in 0...6 {
                        guard let browser = self else { return }
                        guard browser.imagePreviewToken == token,
                              browser.navigationRevision == revision,
                              browser.webView.url == sourceURL,
                              !browser.terminated,
                              browser.status.failure == nil else {
                            if browser.imagePreviewToken == token {
                                browser.clearPendingImagePreview()
                            }
                            return
                        }
                        guard let root = browser.presenter(),
                              root.viewIfLoaded?.window != nil else {
                            browser.clearPendingImagePreview()
                            browser.showNotice("Unable to preview this image.")
                            return
                        }
                        if Self.hasActiveImagePreview(from: root) {
                            browser.clearPendingImagePreview()
                            return
                        }
                        if Self.isPresentationBusy(on: root) || Self.presentationTarget(from: root) == nil {
                            if attempt < 6 {
                                try? await Task.sleep(nanoseconds: 150_000_000)
                                continue
                            }
                            browser.clearPendingImagePreview()
                            browser.showNotice("Unable to preview this image.")
                            return
                        }
                        guard let target = Self.presentationTarget(from: root) else {
                            browser.clearPendingImagePreview()
                            browser.showNotice("Unable to preview this image.")
                            return
                        }
                        let preview = NativeImagePreviewController(file: file)
                        preview.modalPresentationStyle = .fullScreen
                        handedOff = true
                        browser.clearPendingImagePreview()
                        target.present(preview, animated: true)
                        browser.playTapFeedback()
                        return
                    }
                } catch {
                    guard let browser = self, browser.imagePreviewToken == token else { return }
                    browser.clearPendingImagePreview()
                    guard browser.navigationRevision == revision,
                          browser.webView.url == sourceURL,
                          !browser.terminated,
                          browser.status.failure == nil else { return }
                    browser.showNotice("Unable to preview this image.")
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
            if let rawURL = body["url"] as? String,
               let parsed = Self.parsedExternalBridgeURL(from: rawURL),
               let url = Self.validatedExternalWebURL(parsed) {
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

    private func presentShareSheet(items: [Any], sourceRect: CGRect? = nil, cleanupFolder: URL? = nil,
                                   remainingRetries: Int = 4) {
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
            if Self.isPresentationBusy(on: root) || Self.presentationTarget(from: root) == nil {
                if remainingRetries > 0 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                        guard let self else {
                            if let cleanupFolder { try? FileManager.default.removeItem(at: cleanupFolder) }
                            return
                        }
                        self.presentShareSheet(items: items, sourceRect: sourceRect, cleanupFolder: cleanupFolder,
                                               remainingRetries: remainingRetries - 1)
                    }
                } else {
                    if let cleanupFolder { try? FileManager.default.removeItem(at: cleanupFolder) }
                    self.showNotice("Unable to open the share menu. Please try again.")
                }
                return
            }
            guard let target = Self.presentationTarget(from: root) else {
                if let cleanupFolder { try? FileManager.default.removeItem(at: cleanupFolder) }
                self.showNotice("Unable to open the share menu. Please try again.")
                return
            }

            let activity = UIActivityViewController(activityItems: items, applicationActivities: nil)
            if let popover = activity.popoverPresentationController {
                if let sourceRect, !sourceRect.isEmpty, self.webView.bounds.intersects(sourceRect),
                   self.webView.window === root.view.window,
                   target === root, root.presentingViewController == nil {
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
            target.present(activity, animated: true)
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

    private func playNotificationFeedback(_ type: UINotificationFeedbackGenerator.FeedbackType) {
        guard status.toolbarSettings.hapticsEnabled else { return }
        notificationFeedback.notificationOccurred(type)
        notificationFeedback.prepare()
    }

    var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
    }

    func openSettings() {
        guard !openingResponseList, !openingChatLinks, !exportingConversation, !status.showSettings, !status.showDownloads, interaction.isIdle,
              !status.pasting, !status.capturingScreenshot,
              cameraToken == nil, clipboardToken == nil, photoPickerToken == nil,
              webView.window?.rootViewController?.presentedViewController == nil else { return }
        status.showSettings = true
    }

    func updateToolbarSettings(saveImmediately: Bool = true, _ mutate: (inout ToolbarConfiguration) -> Void) {
        var next = status.toolbarSettings
        mutate(&next)
        next = ToolbarConfiguration(
            actions: next.actions,
            docked: next.docked,
            dockedComposerGap: next.dockedComposerGap,
            panelOpacity: next.panelOpacity,
            hapticsEnabled: next.hapticsEnabled,
            fastCameraCapture: next.fastCameraCapture,
            webPageZoom: next.webPageZoom,
            openLinksExternally: next.openLinksExternally,
            keepScreenAwake: next.keepScreenAwake
        )
        guard next != status.toolbarSettings else { return }
        let zoomChanged = abs(next.webPageZoom - status.toolbarSettings.webPageZoom) >= 0.005
        let fastCameraChanged = next.fastCameraCapture != status.toolbarSettings.fastCameraCapture
        let keepScreenAwakeChanged = next.keepScreenAwake != status.toolbarSettings.keepScreenAwake
        status.toolbarSettings = next
        if saveImmediately {
            settingsSaveWorkItem?.cancel()
            settingsSaveWorkItem = nil
            toolbarSettingsStore.save(next)
        } else {
            scheduleToolbarSettingsPersistence()
        }
        if zoomChanged {
            webView.pageZoom = CGFloat(next.webPageZoom)
            if next.docked {
                toolbarSurface?.resetComposerGeometry()
                toolbarSurface?.syncDockGeometry()
            }
        }
        if fastCameraChanged && cameraToken == nil { releaseIdleResources() }
        if keepScreenAwakeChanged { updateIdleTimer() }
    }

    private func scheduleToolbarSettingsPersistence() {
        settingsSaveWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.settingsSaveWorkItem = nil
            self.toolbarSettingsStore.save(self.status.toolbarSettings)
        }
        settingsSaveWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22, execute: work)
    }

    func flushToolbarSettingsPersistence() {
        guard settingsSaveWorkItem != nil else { return }
        settingsSaveWorkItem?.cancel()
        settingsSaveWorkItem = nil
        toolbarSettingsStore.save(status.toolbarSettings)
    }

    func adjustPageZoom(_ delta: Int, announceVisually: Bool = true) {
        let current = status.toolbarSettings.webPageZoom
        let next = delta == 0
            ? ToolbarConfiguration.defaultPageZoom
            : ToolbarConfiguration.clampPageZoom(current + Double(delta) * ToolbarConfiguration.pageZoomStep)
        let message = String(format: NSLocalizedString("Text size: %d%%", comment: ""), Int((next * 100).rounded()))
        guard abs(next - current) >= 0.005 else {
            if announceVisually {
                showFormattedNotice(message, kind: .info)
            } else if UIAccessibility.isVoiceOverRunning {
                UIAccessibility.post(notification: .announcement, argument: message)
            }
            return
        }
        updateToolbarSettings { $0.webPageZoom = next }
        playTapFeedback()
        if announceVisually {
            showFormattedNotice(message, kind: .info)
        } else if UIAccessibility.isVoiceOverRunning {
            UIAccessibility.post(notification: .announcement, argument: message)
        }
    }

    func syncDockedModeFromControl(_ docked: Bool) {
        guard status.toolbarSettings.docked != docked else { return }
        var next = status.toolbarSettings
        next.docked = docked
        status.toolbarSettings = next
        settingsSaveWorkItem?.cancel()
        settingsSaveWorkItem = nil
        toolbarSettingsStore.save(next)
    }

    func openTemporaryChat() {
        navigateToFreshChat(temporaryChatHome)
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
                    } else if result == "at-start" {
                        self.playTapFeedback()
                        self.showNotice("Already at your first sent message.", kind: .info)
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
        guard !openingResponseList, !openingChatLinks, !exportingConversation, !status.showSettings, !status.showDownloads,
              status.failure == nil, !terminated, interaction.isIdle,
              let route = webView.url, Self.internalURL(route),
              webView.window?.rootViewController?.presentedViewController == nil,
              let root = presenter(),
              Self.presentationTarget(from: root) != nil else { return }
        openingResponseList = true
        let revision = navigationRevision
        webView.evaluateJavaScript("window.__chatWrapper?.responseList?.()") { [weak self, weak root] result, error in
            guard let self else { return }
            self.openingResponseList = false
            guard let root, self.navigationRevision == revision,
                  self.webView.url == route, self.interaction.isIdle,
                  !self.openingChatLinks, !self.exportingConversation,
                  !self.status.showSettings, !self.status.showDownloads,
                  self.webView.window?.rootViewController?.presentedViewController == nil,
                  root.viewIfLoaded?.window != nil,
                  let target = Self.presentationTarget(from: root) else { return }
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
            guard !entries.isEmpty else {
                self.showNotice("Unable to locate a sent message. Please try again.", kind: .warning)
                return
            }
            let activeIndex = (payload["activeIndex"] as? Int).flatMap { $0 >= 0 ? $0 : nil }
            let picker = ResponseListController(entries: entries, activeIndex: activeIndex, choose: { [weak self] index in
                guard let self, self.navigationRevision == revision, self.webView.url == route else { return }
                self.webView.callAsyncJavaScript(
                    "return window.__chatWrapper?.selectResponse?.(ticket,index)",
                    arguments: ["ticket": ticket, "index": index], in: nil, in: .page
                ) { [weak self] result in
                    guard let self, self.navigationRevision == revision else { return }
                    if case .success(let value) = result, value as? String == "jumped" { return }
                    self.showNotice("Unable to locate a sent message. Please try again.", kind: .warning)
                }
            }, copy: { [weak self] index, completion in
                guard let self else {
                    completion(false, NSLocalizedString("Unable to locate a sent message. Please try again.", comment: ""))
                    return
                }
                guard self.navigationRevision == revision, self.webView.url == route else {
                    self.playNotificationFeedback(.warning)
                    completion(false, NSLocalizedString("Unable to locate a sent message. Please try again.", comment: ""))
                    return
                }
                self.webView.callAsyncJavaScript(
                    "return window.__chatWrapper?.responseText?.(ticket,index)",
                    arguments: ["ticket": ticket, "index": index], in: nil, in: .page
                ) { [weak self] result in
                    guard let self else {
                        completion(false, NSLocalizedString("Unable to locate a sent message. Please try again.", comment: ""))
                        return
                    }
                    guard self.navigationRevision == revision, self.webView.url == route else {
                        self.playNotificationFeedback(.warning)
                        completion(false, NSLocalizedString("Unable to locate a sent message. Please try again.", comment: ""))
                        return
                    }
                    if case .success(let value) = result,
                       let response = value as? [String: Any] {
                        let status = response["status"] as? String
                        if status == "ok",
                           let text = response["text"] as? String,
                           !text.isEmpty, text.utf8.count <= 1_000_000 {
                            UIPasteboard.general.string = text
                            self.playNotificationFeedback(.success)
                            completion(true, NSLocalizedString("Sent message copied.", comment: ""))
                        } else if status == "empty" {
                            self.playNotificationFeedback(.warning)
                            completion(false, NSLocalizedString("This message has no text to copy.", comment: ""))
                        } else {
                            self.playNotificationFeedback(.warning)
                            completion(false, NSLocalizedString("Unable to locate a sent message. Please try again.", comment: ""))
                        }
                    } else {
                        self.playNotificationFeedback(.warning)
                        completion(false, NSLocalizedString("Unable to locate a sent message. Please try again.", comment: ""))
                    }
                }
            }, insert: { [weak self] index, completion in
                guard let self else {
                    completion(false, NSLocalizedString("Unable to paste into the message field.", comment: ""), nil)
                    return
                }
                guard self.navigationRevision == revision, self.webView.url == route,
                      let attachRoute = Self.attachmentRoute(route),
                      self.interaction.isIdle, !self.status.pasting,
                      !self.terminated, self.status.failure == nil else {
                    self.playNotificationFeedback(.warning)
                    completion(false, NSLocalizedString("Unable to locate a sent message. Please try again.", comment: ""), nil)
                    return
                }
                self.webView.callAsyncJavaScript(
                    "return window.__chatWrapper?.responseText?.(ticket,index)",
                    arguments: ["ticket": ticket, "index": index], in: nil, in: .page
                ) { [weak self] result in
                    guard let self else {
                        completion(false, NSLocalizedString("Unable to paste into the message field.", comment: ""), nil)
                        return
                    }
                    guard self.navigationRevision == revision, self.webView.url == route,
                          !self.terminated, self.status.failure == nil else {
                        self.playNotificationFeedback(.warning)
                        completion(false, NSLocalizedString("Unable to locate a sent message. Please try again.", comment: ""), nil)
                        return
                    }
                    guard case .success(let value) = result,
                          let response = value as? [String: Any] else {
                        self.playNotificationFeedback(.warning)
                        completion(false, NSLocalizedString("Unable to locate a sent message. Please try again.", comment: ""), nil)
                        return
                    }
                    let responseStatus = response["status"] as? String
                    guard responseStatus == "ok",
                          let text = response["text"] as? String,
                          !text.isEmpty, text.utf8.count <= 1_000_000 else {
                        self.playNotificationFeedback(.warning)
                        let message = responseStatus == "empty"
                            ? NSLocalizedString("This message has no text to copy.", comment: "")
                            : NSLocalizedString("Unable to locate a sent message. Please try again.", comment: "")
                        completion(false, message, nil)
                        return
                    }
                    completion(true, "", { [weak self] in
                        self?.deliverInsertedPrompt(text, route: attachRoute, revision: revision)
                    })
                }
            }, clear: { [weak self] in
                guard let self, self.navigationRevision == revision, self.webView.url == route else { return }
                self.webView.callAsyncJavaScript("return window.__chatWrapper?.clearResponseList?.(ticket)",
                    arguments: ["ticket": ticket], in: nil, in: .page, completionHandler: nil)
            })
            let nav = UINavigationController(rootViewController: picker)
            nav.modalPresentationStyle = .pageSheet
            let preferredHeight: CGFloat = entries.count < 8
                ? min(620, max(280, 120 + CGFloat(entries.count) * 70))
                : 620
            nav.preferredContentSize = CGSize(width: 540, height: preferredHeight)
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
                sheet.preferredCornerRadius = 22
            }
            target.present(nav, animated: true)
        }
    }

    private func deliverInsertedPrompt(_ text: String, route: URL, revision: Int) {
        guard UIApplication.shared.applicationState == .active,
              interaction.isIdle, !status.pasting,
              cameraToken == nil, clipboardToken == nil, photoPickerToken == nil,
              !terminated, status.failure == nil else { return }
        guard navigationRevision == revision, Self.attachmentRoute(webView.url) == route else {
            playNotificationFeedback(.warning)
            showNotice("Page changed. Paste again in the intended chat.", kind: .warning)
            return
        }
        let token = UUID()
        guard interaction.beginPaste(token: token) else { return }
        toolbarSurface?.revealComposerForAttachment()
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
                try await self.deliverClipboardPayload(ClipboardPayload.Payload(text: text, files: []), route: route)
            } catch {
                guard self.pasteToken == token, !Task.isCancelled else { return }
                self.playNotificationFeedback(.error)
                self.showNotice("Unable to paste into the message field.", kind: .error)
            }
        }
    }

    func copyLatestResponse() {
        guard status.failure == nil, !terminated,
              let route = webView.url, Self.internalURL(route) else {
            playNotificationFeedback(.warning)
            showNotice("No response available to copy.", kind: .warning)
            return
        }
        let revision = navigationRevision
        webView.evaluateJavaScript("window.__chatWrapper?.copyLatestResponse?.()") { [weak self] result, error in
            guard let self, self.navigationRevision == revision, self.webView.url == route else { return }
            guard error == nil, let payload = result as? [String: Any],
                  payload["status"] as? String == "ok",
                  let text = payload["text"] as? String,
                  !text.isEmpty, text.utf8.count <= 1_000_000 else {
                self.playNotificationFeedback(.warning)
                self.showNotice("No response available to copy.", kind: .warning)
                return
            }
            if let html = payload["html"] as? String,
               !html.isEmpty, html.utf8.count <= 1_000_000 {
                UIPasteboard.general.setItems([[
                    UTType.utf8PlainText.identifier: Data(text.utf8),
                    UTType.html.identifier: Data(html.utf8)
                ]])
            } else {
                UIPasteboard.general.string = text
            }
            self.playNotificationFeedback(.success)
            self.showNotice("Latest response copied.", kind: .success, actionTitle: NSLocalizedString("Share", comment: "")) { [weak self] in
                self?.presentShareSheet(items: [text])
            }
        }
    }

    func copyCurrentChatLink() {
        guard let url = webView.url, ["https", "http"].contains(url.scheme?.lowercased() ?? "") else {
            showNotice("Unable to copy chat link.", kind: .warning)
            return
        }
        UIPasteboard.general.string = url.absoluteString
        playNotificationFeedback(.success)
        showNotice("Chat link copied.", kind: .success, actionTitle: NSLocalizedString("Share", comment: "")) { [weak self] in
            self?.presentShareSheet(items: [url])
        }
    }

    func openChatLinks() {
        guard !openingChatLinks, !openingResponseList, !exportingConversation,
              !status.showSettings, !status.showDownloads,
              status.failure == nil, !terminated, interaction.isIdle,
              let route = webView.url, Self.internalURL(route),
              webView.window?.rootViewController?.presentedViewController == nil,
              let root = presenter(),
              Self.presentationTarget(from: root) != nil else { return }
        openingChatLinks = true
        let revision = navigationRevision
        webView.evaluateJavaScript("window.__chatWrapper?.chatLinks?.()") { [weak self, weak root] result, error in
            guard let self else { return }
            self.openingChatLinks = false
            guard let root, self.navigationRevision == revision,
                  self.webView.url == route, !self.terminated, self.status.failure == nil,
                  self.interaction.isIdle, !self.openingResponseList, !self.exportingConversation,
                  !self.status.showSettings, !self.status.showDownloads,
                  self.webView.window?.rootViewController?.presentedViewController == nil,
                  root.viewIfLoaded?.window != nil,
                  let target = Self.presentationTarget(from: root) else { return }
            guard error == nil, let payload = result as? [String: Any],
                  let rawItems = payload["items"] as? [[String: Any]] else {
                self.showNotice("Unable to open this link. Please try again.")
                return
            }

            var seenURLs: Set<URL> = []
            let entries: [ChatLinkEntry] = rawItems.compactMap { item in
                guard let rawURL = item["url"] as? String,
                      let url = Self.parsedExternalBridgeURL(from: rawURL),
                      seenURLs.insert(url).inserted else { return nil }
                let isDownload = item["isDownload"] as? Bool ?? false
                let rawAppScheme = item["isAppScheme"] as? Bool ?? false
                if isDownload {
                    guard ExternalLinkPolicy.directDownloadURL(url) || ExternalLinkPolicy.validatedExternalWebURL(url) != nil else {
                        return nil
                    }
                } else {
                    let validWeb = ExternalLinkPolicy.validatedExternalWebURL(url) != nil
                        && !ExternalLinkPolicy.isInternalURL(url)
                        && !Self.oauthNavigationURL(url, from: route)
                    let validApp = ExternalLinkPolicy.safeExternalAppURL(url) != nil
                    guard validWeb || validApp else { return nil }
                }
                let isAppScheme = !isDownload && (rawAppScheme || ExternalLinkPolicy.safeExternalAppURL(url) != nil)
                let rawTitle = ((item["title"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let rawHost = ((item["host"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let fallbackHost: String
                if isAppScheme {
                    fallbackHost = url.scheme?.lowercased() ?? ""
                } else {
                    let host = (url.host ?? "").lowercased()
                    fallbackHost = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
                }
                let host = rawHost.isEmpty ? fallbackHost : rawHost
                let title = rawTitle.isEmpty ? (host.isEmpty ? url.absoluteString : host) : rawTitle
                return ChatLinkEntry(
                    url: url,
                    title: String(title.prefix(160)),
                    host: String(host.prefix(120)),
                    isDownload: isDownload,
                    isAppScheme: isAppScheme
                )
            }

            let controller = ChatLinksController(
                entries: entries,
                onOpen: { [weak self] entry in
                    guard let self else { return }
                    if entry.isDownload {
                        self.startFileDownload(URLRequest(url: entry.url))
                    } else {
                        self.openExternal(entry.url)
                    }
                },
                onShare: { [weak self] entry in
                    self?.presentShareSheet(items: [entry.url])
                },
                onCopyFeedback: { [weak self] in
                    self?.playNotificationFeedback(.success)
                }
            )
            let nav = UINavigationController(rootViewController: controller)
            nav.modalPresentationStyle = .pageSheet
            let preferredHeight: CGFloat = entries.count < 6
                ? min(560, max(280, 120 + CGFloat(entries.count) * 72))
                : 620
            nav.preferredContentSize = CGSize(width: 540, height: preferredHeight)
            if let sheet = nav.sheetPresentationController {
                let count = entries.count
                if count < 6 && !root.traitCollection.preferredContentSizeCategory.isAccessibilityCategory {
                    let compact = UISheetPresentationController.Detent.Identifier("chatLinksCompact")
                    sheet.detents = [.custom(identifier: compact) { context in
                        min(context.maximumDetentValue * 0.85, max(220, 110 + CGFloat(count) * 72))
                    }, .large()]
                    sheet.selectedDetentIdentifier = compact
                } else {
                    sheet.detents = [.medium(), .large()]
                    sheet.selectedDetentIdentifier = .large
                }
                sheet.prefersGrabberVisible = true
                sheet.preferredCornerRadius = 22
            }
            target.present(nav, animated: true)
            self.playTapFeedback()
        }
    }

    func exportConversation() {
        guard !openingResponseList, !openingChatLinks, !exportingConversation,
              interaction.isIdle, !status.pasting, !status.capturingScreenshot,
              cameraToken == nil, clipboardToken == nil, photoPickerToken == nil,
              !status.showSettings, !status.showDownloads,
              webView.window?.rootViewController?.presentedViewController == nil else { return }
        guard status.failure == nil, !terminated,
              let route = webView.url, Self.internalURL(route) else {
            playNotificationFeedback(.warning)
            showNotice("No conversation messages to export.", kind: .warning)
            return
        }
        let token = UUID()
        exportToken = token
        let revision = navigationRevision
        let userLabel = NSLocalizedString("You", comment: "")
        let assistantLabel = NSLocalizedString("ChatGPT", comment: "")
        webView.callAsyncJavaScript(
            "return window.__chatWrapper?.exportConversation?.(userLabel, assistantLabel)",
            arguments: ["userLabel": userLabel, "assistantLabel": assistantLabel],
            in: nil, in: .page
        ) { [weak self] result in
            guard let self, self.exportToken == token else { return }
            guard self.navigationRevision == revision,
                  self.webView.url == route,
                  !self.terminated,
                  self.status.failure == nil else {
                self.exportToken = nil
                return
            }
            guard case .success(let value) = result,
                  let payload = value as? [String: Any],
                  let exportStatus = payload["status"] as? String else {
                self.exportToken = nil
                self.playNotificationFeedback(.error)
                self.showNotice("Could not export conversation.")
                return
            }
            guard exportStatus == "ok" else {
                self.exportToken = nil
                self.playNotificationFeedback(.warning)
                self.showNotice("No conversation messages to export.", kind: .warning)
                return
            }
            guard let markdown = payload["markdown"] as? String,
                  !markdown.isEmpty,
                  markdown.utf8.count <= 4_000_000 else {
                self.exportToken = nil
                self.playNotificationFeedback(.error)
                self.showNotice("Could not export conversation.")
                return
            }
            let title = (payload["title"] as? String) ?? ""
            let filename = DownloadLibrary.sanitizedMarkdownFilename(title: title)
            #if DEBUG
            let fixtureFolder = self.downloadsFixtureDirectory
            #endif
            Task { @MainActor [weak self] in
                guard let self else { return }
                defer {
                    if self.exportToken == token {
                        self.exportToken = nil
                    }
                }
                do {
                    let destination = try await Task.detached(priority: .userInitiated) { () throws -> URL in
                        let manager = FileManager.default
                        let folder: URL
                        #if DEBUG
                        if let fixtureFolder {
                            folder = fixtureFolder
                        } else {
                            let documents = try manager.url(for: .documentDirectory, in: .userDomainMask,
                                                            appropriateFor: nil, create: true)
                            folder = documents.appendingPathComponent("Downloads", isDirectory: true)
                        }
                        #else
                        let documents = try manager.url(for: .documentDirectory, in: .userDomainMask,
                                                        appropriateFor: nil, create: true)
                        folder = documents.appendingPathComponent("Downloads", isDirectory: true)
                        #endif
                        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
                        let destination = DownloadLibrary.uniqueFileURL(in: folder, filename: filename, fileManager: manager)
                        try Data(markdown.utf8).write(to: destination, options: .atomic)
                        return destination
                    }.value
                    guard self.exportToken == token,
                          self.navigationRevision == revision,
                          self.webView.url == route,
                          !self.terminated,
                          self.status.failure == nil else { return }
                    self.status.download = DownloadedFile(
                        url: destination,
                        title: NSLocalizedString("Conversation exported", comment: "")
                    )
                    self.playNotificationFeedback(.success)
                } catch {
                    guard self.exportToken == token,
                          self.navigationRevision == revision,
                          self.webView.url == route,
                          !self.terminated,
                          self.status.failure == nil else { return }
                    self.playNotificationFeedback(.error)
                    self.showNotice("Could not export conversation.")
                }
            }
        }
    }

    func checkForUpdates() async {
        guard !status.checkingForUpdates else { return }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--update-available-ui-test") {
            status.checkingForUpdates = true
            defer { status.checkingForUpdates = false }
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
        guard !status.isOffline else {
            presentUpdateCheckErrorAlert()
            return
        }
        status.checkingForUpdates = true
        defer { status.checkingForUpdates = false }
        let currentVersion = appVersion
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
        guard interaction.isIdle, !openingResponseList, !openingChatLinks, !exportingConversation,
              cameraToken == nil, clipboardToken == nil, photoPickerToken == nil,
              !status.pasting, !status.capturingScreenshot,
              let root = presenter(),
              root.viewIfLoaded?.window != nil,
              let target = Self.presentationTarget(from: root) else { return }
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
            if update.ipaDownloadURL != nil {
                alert.addAction(UIAlertAction(title: NSLocalizedString("Release notes", comment: ""), style: .default) { [weak self] _ in
                    guard let self else { return }
                    self.status.showSettings = false
                    Task { @MainActor [weak self] in
                        guard let self, await self.waitForPresentedSheetDismissal() else { return }
                        self.openExternal(update.releasePageURL)
                    }
                })
            }
            let downloadAction = UIAlertAction(title: NSLocalizedString("Download", comment: ""), style: .default) { [weak self] _ in
                guard let self else { return }
                self.status.showSettings = false
                if let ipaURL = update.ipaDownloadURL {
                    Task { @MainActor [weak self] in
                        guard let self, await self.waitForPresentedSheetDismissal() else { return }
                        self.startFileDownload(URLRequest(url: ipaURL))
                    }
                } else {
                    Task { @MainActor [weak self] in
                        guard let self, await self.waitForPresentedSheetDismissal() else { return }
                        self.openExternal(update.releasePageURL)
                    }
                }
            }
            alert.addAction(downloadAction)
            alert.preferredAction = downloadAction
            target.present(alert, animated: true)

        case .upToDate(let current, _):
            let alert = UIAlertController(
                title: NSLocalizedString("You're Up to Date", comment: ""),
                message: String(format: NSLocalizedString("ChatGPT Web %@ is the latest version.", comment: ""), current),
                preferredStyle: .alert
            )
            alert.addAction(UIAlertAction(title: NSLocalizedString("OK", comment: ""), style: .default))
            target.present(alert, animated: true)
        }
    }

    private func presentUpdateCheckErrorAlert() {
        guard interaction.isIdle, !openingResponseList, !openingChatLinks, !exportingConversation,
              cameraToken == nil, clipboardToken == nil, photoPickerToken == nil,
              !status.pasting, !status.capturingScreenshot,
              let root = presenter(),
              root.viewIfLoaded?.window != nil,
              let target = Self.presentationTarget(from: root) else { return }
        let alert = UIAlertController(
            title: NSLocalizedString("Update Check Failed", comment: ""),
            message: NSLocalizedString("Could not check for updates. Check your connection and try again.", comment: ""),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: ""), style: .cancel))
        let retryAction = UIAlertAction(title: NSLocalizedString("Try again", comment: ""), style: .default) { [weak self] _ in
            Task { await self?.checkForUpdates() }
        }
        alert.addAction(retryAction)
        alert.preferredAction = retryAction
        target.present(alert, animated: true)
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

    func historyMenuEntries(forward: Bool) -> [BrowserSurfaceView.HistoryMenuItem] {
        let rawItems = forward
            ? Array(webView.backForwardList.forwardList.prefix(12))
            : Array(webView.backForwardList.backList.reversed().prefix(12))
        return rawItems.map { item in
            let label = ConversationSession.historyLabel(title: item.title, url: item.url)
            return BrowserSurfaceView.HistoryMenuItem(title: label.title, subtitle: label.subtitle) { [weak self, weak item] in
                guard let self, let item else { return }
                let liveList = forward ? self.webView.backForwardList.forwardList : self.webView.backForwardList.backList
                guard liveList.contains(where: { $0 === item }) else { return }
                self.webView.endEditing(true)
                _ = self.webView.go(to: item)
            }
        }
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
        guard !openingResponseList, !openingChatLinks, !exportingConversation,
              interaction.isIdle, !status.pasting, cameraToken == nil, clipboardToken == nil,
              photoPickerToken == nil else { return }
        guard let route = Self.attachmentRoute(webView.url), status.failure == nil, !terminated else {
            playNotificationFeedback(.error)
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
            playNotificationFeedback(.warning)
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
        guard !openingResponseList, !openingChatLinks, !exportingConversation,
              !status.pasting, cameraToken == nil, clipboardToken == nil,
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
        guard !openingResponseList, !openingChatLinks, !exportingConversation,
              interaction.isIdle, !status.pasting, cameraToken == nil, clipboardToken == nil else { return }
        guard let route = Self.attachmentRoute(webView.url), status.failure == nil, !terminated else {
            playNotificationFeedback(.error)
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
                self.playNotificationFeedback(.error)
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
                self.playNotificationFeedback(.error)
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
        case "ok", "files-forwarded":
            playNotificationFeedback(.success)
        case "partial":
            playNotificationFeedback(.warning)
            showNotice("Some clipboard content could not be pasted.", kind: .warning)
        case "files-rejected":
            playNotificationFeedback(.error)
            showNotice("ChatGPT did not accept these attachments. Use the attachment menu.", kind: .error)
        case "page-changed":
            playNotificationFeedback(.warning)
            showNotice("Page changed. Paste again in the intended chat.", kind: .warning)
        default:
            playNotificationFeedback(.error)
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
        guard !openingResponseList, !openingChatLinks, !exportingConversation,
              interaction.isIdle, cameraToken == nil, clipboardToken == nil, photoPickerToken == nil,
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
                self.showCameraUnavailableNotice()
                self.playNotificationFeedback(.error)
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
            showCameraUnavailableNotice()
            playNotificationFeedback(.error)
            return false
        case .notDetermined:
            surface.showCameraPreview(session: nil, orientation: cameraOrientation, ready: false, awaitingHardware: true)
            Task { @MainActor [weak self] in
                guard let self else { return }
                let granted = await self.permission(for: .video)
                guard self.cameraToken == token else { return }
                guard granted else {
                    self.cancelQuickCamera()
                    self.showCameraUnavailableNotice()
                    self.playNotificationFeedback(.error)
                    return
                }
                if UIApplication.shared.applicationState == .inactive {
                    for _ in 0..<8 {
                        try? await Task.sleep(nanoseconds: 50_000_000)
                        guard !Task.isCancelled, self.cameraToken == token else { return }
                        if UIApplication.shared.applicationState == .active { break }
                    }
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

    private func showCameraUnavailableNotice() {
        showNotice("Camera access is unavailable. Check Settings to use Quick Camera.", kind: .warning,
                   actionTitle: NSLocalizedString("Settings", comment: "")) { [weak self] in
            self?.openAppSettings()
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
            self.playNotificationFeedback(.error)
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
        playTapFeedback()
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
            playNotificationFeedback(.error)
            showNotice("Camera is still switching or no frame is available. Hold briefly and try again.", kind: .warning)
            return
        }
        let pasteToken = UUID()
        guard interaction.transitionCameraCaptureToPaste(cameraToken: token, pasteToken: pasteToken) else {
            cancelQuickCamera()
            playNotificationFeedback(.error)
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
                self.playNotificationFeedback(.error)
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
        guard !openingResponseList, !openingChatLinks, !exportingConversation,
              interaction.isIdle, !status.capturingScreenshot else { return }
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
            self.playNotificationFeedback(.success)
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
        isSceneActive = (UIApplication.shared.applicationState == .active)
        updateIdleTimer()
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
        showImmediateProgressOnStart = true
        load(url)
    }

    func openHome() {
        navigateToFreshChat(home)
    }

    private func navigateToFreshChat(_ destination: URL) {
        showImmediateProgressOnStart = false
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
            self.showImmediateProgressOnStart = false
            self.webView.endEditing(true)
            self.load(destination)
        }
        save(preservePreviousRoute: true, completion: finish)
        // Keep fresh-chat navigation responsive if WebKit cannot answer the final scroll read.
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
        webView.pageZoom = CGFloat(status.toolbarSettings.webPageZoom)
        let url = ConversationSession.route(webView.url) ?? session.lastRoute ?? home
        restoring = url
        load(url)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        downloadEpoch &+= 1
        openingResponseList = false
        openingChatLinks = false
        exportToken = nil
        startingDownloads = 0
        recentDownloadRequests.removeAll()
        for observer in downloadObservers.values {
            observer.invalidate()
        }
        downloadObservers.removeAll()
        let danglingDownloads = Array(activeDownloads.values)
        activeDownloads.removeAll()
        cancellingDownloads.removeAll()
        rejectedDownloads.removeAll()
        let stagedURLs = Array(downloads.values)
        downloads.removeAll()
        for url in stagedURLs {
            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
        }
        for download in danglingDownloads {
            download.delegate = nil
            download.cancel(nil)
        }
        updateDownloadStatus()
        clearPendingImagePreview()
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
        exportToken = nil
        toolbarSurface?.resetComposerGeometry()
        clearPendingImagePreview()
        cancelClipboardPicker()
        cancelPhotoPicker()
        cancelQuickCamera()
        cancelScreenshot()
        cancelPaste()
        activeNavigation = navigation
        status.failure = nil
        let showImmediate = showImmediateProgressOnStart
        showImmediateProgressOnStart = false
        stopProgress()
        if showImmediate {
            status.progress = max(0.08, webView.estimatedProgress)
        } else {
            let task = DispatchWorkItem { [weak self] in
                guard let self, self.webView.isLoading else { return }
                self.status.progress = self.webView.estimatedProgress
            }
            progressTask = task
            // Fast loads need no indicator; avoid a distracting flash.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: task)
        }
    }

    private func stopProgress() {
        showImmediateProgressOnStart = false
        progressTask?.cancel()
        progressTask = nil
        status.progress = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        refreshHistoryAvailability()
        let targetZoom = CGFloat(status.toolbarSettings.webPageZoom)
        if abs(webView.pageZoom - targetZoom) >= 0.005 {
            webView.pageZoom = targetZoom
        }
        if composerHidden { setComposerHidden(true) }
        toolbarSurface?.syncDockGeometry()
        guard activeNavigation === navigation else { return }
        showImmediateProgressOnStart = false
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
        showImmediateProgressOnStart = false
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
        ExternalLinkPolicy.isInternalURL(url)
    }

    static func validatedExternalWebURL(_ url: URL) -> URL? {
        ExternalLinkPolicy.validatedExternalWebURL(url)
    }

    static func safeExternalAppURL(_ url: URL) -> URL? {
        ExternalLinkPolicy.safeExternalAppURL(url)
    }

    static func parsedExternalBridgeURL(from raw: String) -> URL? {
        ExternalLinkPolicy.parsedExternalBridgeURL(from: raw)
    }

    private static func isOAuthHost(_ host: String) -> Bool {
        host == "appleid.apple.com" ||
            host == "login.microsoftonline.com" ||
            host == "login.live.com" ||
            host.hasSuffix(".microsoftonline.com") ||
            host == "accounts.google.com"
    }

    private static func isAuthenticationPage(_ url: URL?) -> Bool {
        guard let url, url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased() else { return false }
        let path = url.path.lowercased()
        if host == "auth.openai.com" || host == "auth0.openai.com" || isOAuthHost(host) { return true }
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
        ExternalLinkPolicy.directDownloadURL(url)
    }

    private func startFileDownload(_ request: URLRequest) {
        guard let url = request.url,
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.user == nil, url.password == nil,
              (request.httpMethod ?? "GET").uppercased() == "GET" else { return }
        let now = Date()
        recentDownloadRequests = recentDownloadRequests.filter { now.timeIntervalSince($0.value) < 1 }
        guard recentDownloadRequests[url] == nil else { return }
        recentDownloadRequests[url] = now
        let epoch = downloadEpoch
        startingDownloads += 1
        updateDownloadStatus()
        webView.startDownload(using: request) { [weak self] download in
            guard let self else { return }
            guard self.downloadEpoch == epoch else {
                download.delegate = nil
                download.cancel(nil)
                return
            }
            self.startingDownloads = max(0, self.startingDownloads - 1)
            self.trackDownload(download)
        }
    }

    private func trackDownload(_ download: WKDownload) {
        let id = ObjectIdentifier(download)
        guard activeDownloads[id] == nil else { return }
        rejectedDownloads.remove(id)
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
        let activeName: String?
        if startingDownloads == 0 && activeDownloads.count == 1, let id = activeDownloads.keys.first {
            activeName = downloads[id]?.lastPathComponent
        } else {
            activeName = nil
        }
        if status.activeDownloadName != activeName { status.activeDownloadName = activeName }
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
        downloadObservers.removeValue(forKey: id)?.invalidate()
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
                self.rejectedDownloads.remove(id)
            }
        }
        updateDownloadStatus()
    }

    private static func isRegularFileAvailable(at url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && !isDirectory.boolValue
    }

    @discardableResult
    func openDownloadedFile(_ file: DownloadedFile, browsing: [URL] = []) -> Bool {
        guard Self.isRegularFileAvailable(at: file.url) else {
            if status.download?.url == file.url { status.download = nil }
            if !status.showDownloads {
                showNotice("Downloaded file is no longer available.", kind: .warning)
            }
            return false
        }
        if QLPreviewController.canPreview(file.url as NSURL) {
            guard let root = presenter(), root.viewIfLoaded?.window != nil,
                  !Self.hasActiveImagePreview(from: root),
                  let target = Self.presentationTarget(from: root) else {
                return true
            }
            let previewable = browsing.filter {
                Self.isRegularFileAvailable(at: $0) && QLPreviewController.canPreview($0 as NSURL)
            }
            let index = previewable.firstIndex(of: file.url)
            let preview = NativeImagePreviewController(
                files: index == nil ? [file.url] : previewable, initialIndex: index ?? 0
            )
            preview.modalPresentationStyle = .fullScreen
            target.present(preview, animated: true)
            playTapFeedback()
            return true
        }
        presentShareSheet(items: [file.url])
        return true
    }

    var canAttachToActiveChat: Bool {
        interaction.isIdle && !status.pasting &&
            Self.attachmentRoute(webView.url) != nil && !terminated && status.failure == nil
    }

    private func waitForPresentedSheetDismissal(token: UUID? = nil, maxAttempts: Int = 35,
                                                intervalNanoseconds: UInt64 = 40_000_000) async -> Bool {
        for _ in 0..<maxAttempts {
            guard !Task.isCancelled else { return false }
            if let token, pasteToken != token || !interaction.owns(token) { return false }
            guard let root = webView.window?.rootViewController else { return false }
            if root.presentedViewController == nil {
                return true
            }
            try? await Task.sleep(nanoseconds: intervalNanoseconds)
        }
        guard !Task.isCancelled, webView.window?.rootViewController != nil else { return false }
        if let token, pasteToken != token || !interaction.owns(token) { return false }
        return true
    }

    func attachDownloadedFile(_ url: URL) {
        guard interaction.isIdle, !status.pasting, cameraToken == nil, clipboardToken == nil,
              photoPickerToken == nil else { return }
        status.showDownloads = false
        guard let route = Self.attachmentRoute(webView.url), !terminated, status.failure == nil else {
            Task { @MainActor [weak self] in
                guard let self, await self.waitForPresentedSheetDismissal() else { return }
                self.playNotificationFeedback(.error)
                self.showNotice("Unable to paste into the message field.")
            }
            return
        }
        let token = UUID()
        guard interaction.beginPaste(token: token) else { return }
        toolbarSurface?.revealComposerForAttachment()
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
                let prepared = try await Task.detached(priority: .userInitiated) { () throws -> (name: String, mime: String, base64: String) in
                    let attachment = try ImagePreviewFile.prepareAttachmentFile(at: url)
                    return (attachment.name, attachment.mime, attachment.data.base64EncodedString())
                }.value
                guard await self.waitForPresentedSheetDismissal(token: token),
                      UIApplication.shared.applicationState == .active,
                      Self.attachmentRoute(self.webView.url) == route,
                      !self.terminated, self.status.failure == nil else { return }
                let payload = ClipboardPayload.Payload(text: "", files: [[
                    "name": prepared.name,
                    "mime": prepared.mime,
                    "base64": prepared.base64
                ]])
                try await self.deliverClipboardPayload(payload, route: route)
            } catch let error as ImagePreviewFile.AttachmentError {
                guard await self.waitForPresentedSheetDismissal(token: token) else { return }
                if error == .unavailable, self.status.download?.url == url {
                    self.status.download = nil
                }
                self.playNotificationFeedback(.error)
                switch error {
                case .unavailable:
                    self.showNotice("Downloaded file is no longer available.", kind: .warning)
                case .tooLarge:
                    self.showNotice("File exceeds the attachment limit (16 MB).", kind: .warning)
                case .unsupported:
                    self.showNotice("Could not attach this file.", kind: .error)
                }
            } catch {
                guard await self.waitForPresentedSheetDismissal(token: token) else { return }
                self.playNotificationFeedback(.error)
                self.showNotice("Could not attach this file.", kind: .error)
            }
        }
    }

    @discardableResult
    func shareDownloadedFile(_ file: DownloadedFile) -> Bool {
        guard Self.isRegularFileAvailable(at: file.url) else {
            if status.download?.url == file.url { status.download = nil }
            if !status.showDownloads {
                showNotice("Downloaded file is no longer available.", kind: .warning)
            }
            return false
        }
        presentShareSheet(items: [file.url])
        return true
    }

    func deleteDownloadedFile(_ url: URL) throws {
        do {
            try FileManager.default.removeItem(at: url)
        } catch let error as CocoaError where error.code == .fileNoSuchFile {
            // File was already removed externally (e.g., via Files app).
        }
        if status.download?.url == url {
            status.download = nil
        }
        playTapFeedback()
    }

    func deleteAllDownloadedFiles() throws {
        let folder = try downloadsDirectory()
        let entries = try DownloadLibrary.entries(in: folder)
        var firstError: Error?
        var removedAny = false
        for entry in entries {
            do {
                try FileManager.default.removeItem(at: entry.url)
                removedAny = true
                if status.download?.url == entry.url {
                    status.download = nil
                }
            } catch let error as CocoaError where error.code == .fileNoSuchFile {
                if status.download?.url == entry.url {
                    status.download = nil
                }
            } catch {
                if firstError == nil { firstError = error }
            }
        }
        if removedAny { playTapFeedback() }
        if let firstError { throw firstError }
    }

    func deleteAllDownloadedFilesAsync() async throws {
        let folder = try downloadsDirectory()
        let result = try await Task.detached(priority: .userInitiated) { () throws -> (removedURLs: Set<URL>, removedAny: Bool, firstError: Error?) in
            let entries = try DownloadLibrary.entries(in: folder)
            var firstError: Error?
            var removedAny = false
            var removedURLs: Set<URL> = []
            for entry in entries {
                do {
                    try FileManager.default.removeItem(at: entry.url)
                    removedAny = true
                    removedURLs.insert(entry.url)
                } catch let error as CocoaError where error.code == .fileNoSuchFile {
                    removedURLs.insert(entry.url)
                } catch {
                    if firstError == nil { firstError = error }
                }
            }
            return (removedURLs, removedAny, firstError)
        }.value
        if let activeURL = status.download?.url, result.removedURLs.contains(activeURL) {
            status.download = nil
        }
        if result.removedAny { playTapFeedback() }
        if let firstError = result.firstError { throw firstError }
    }

    func openDownloadsHub() {
        guard !openingResponseList, !openingChatLinks, !exportingConversation, !status.showDownloads, !status.showSettings, interaction.isIdle,
              !status.pasting, !status.capturingScreenshot,
              cameraToken == nil, clipboardToken == nil, photoPickerToken == nil,
              webView.window?.rootViewController?.presentedViewController == nil else { return }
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

    private func showLinkFailureNotice(for url: URL) {
        if let copyURL = Self.validatedExternalWebURL(url) ?? Self.safeExternalAppURL(url) {
            showNotice("Unable to open this link. Please try again.", kind: .error,
                       actionTitle: NSLocalizedString("Copy link", comment: "")) { [weak self] in
                UIPasteboard.general.string = copyURL.absoluteString
                self?.playNotificationFeedback(.success)
                self?.showNotice("Link copied.", kind: .success)
            }
        } else {
            showNotice("Unable to open this link. Please try again.", kind: .error)
        }
    }

    private func openSafariSheet(_ url: URL, remainingRetries: Int = 6) {
        guard let validURL = Self.validatedExternalWebURL(url) else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            guard let root = self.presenter(), root.viewIfLoaded?.window != nil else {
                if remainingRetries > 0 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                        self?.openSafariSheet(validURL, remainingRetries: remainingRetries - 1)
                    }
                } else {
                    self.showLinkFailureNotice(for: validURL)
                }
                return
            }
            if Self.isPresentationBusy(on: root) || Self.presentationTarget(from: root) == nil {
                if remainingRetries > 0 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                        self?.openSafariSheet(validURL, remainingRetries: remainingRetries - 1)
                    }
                } else {
                    self.showLinkFailureNotice(for: validURL)
                }
                return
            }
            guard let target = Self.presentationTarget(from: root) else {
                self.showLinkFailureNotice(for: validURL)
                return
            }

            let safari = SFSafariViewController(url: validURL)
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

            target.present(safari, animated: true)
            self.playTapFeedback()
        }
    }

    private func openExternal(_ url: URL) {
        if let webURL = Self.validatedExternalWebURL(url) {
            let now = Date()
            // WKNavigationDelegate and WKUIDelegate can report the same target=_blank tap.
            // Suppress only the duplicate callback, not a later deliberate tap.
            if lastExternalURL == webURL && now.timeIntervalSince(lastExternalOpenAt) < 0.8 { return }
            lastExternalURL = webURL
            lastExternalOpenAt = now
            if status.toolbarSettings.openLinksExternally {
                UIApplication.shared.open(webURL) { [weak self] success in
                    guard !success else { return }
                    DispatchQueue.main.async {
                        self?.openSafariSheet(webURL)
                    }
                }
            } else {
                openSafariSheet(webURL)
            }
            return
        }

        if let appURL = Self.safeExternalAppURL(url) {
            let now = Date()
            if lastExternalURL == appURL && now.timeIntervalSince(lastExternalOpenAt) < 0.8 { return }
            lastExternalURL = appURL
            lastExternalOpenAt = now
            UIApplication.shared.open(appURL) { [weak self] success in
                guard !success else { return }
                DispatchQueue.main.async {
                    self?.showLinkFailureNotice(for: appURL)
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
            if action.navigationType == .linkActivated,
               ExternalLinkPolicy.shouldOpenSubframeLinkExternally(
                   url,
                   sourceURL: action.sourceFrame.request.url,
                   isOAuth: Self.oauthNavigationURL(url, from: webView.url)
               ) {
                openExternal(url)
                decisionHandler(.cancel)
                return
            }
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

    private func showDownloadFailureNotice(request: URLRequest?) {
        let retryableRequest: URLRequest? = request.flatMap { req in
            guard let url = req.url,
                  ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
                  (req.httpMethod ?? "GET").uppercased() == "GET" else { return nil }
            return req
        }
        guard let retryableRequest else {
            showNotice("Download failed. Please try again.")
            return
        }
        showNotice("Download failed. Please try again.", kind: .error,
                   actionTitle: NSLocalizedString("Retry", comment: "")) { [weak self] in
            self?.retryDownload(request: retryableRequest)
        }
    }

    private func retryDownload(request: URLRequest) {
        guard !status.isOffline else {
            showNotice("You're offline. Check your connection and try again.", kind: .warning)
            return
        }
        if let url = request.url {
            recentDownloadRequests.removeValue(forKey: url)
        }
        startFileDownload(request)
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        let id = ObjectIdentifier(download)
        // Never report an HTTP error page as a successful file download.
        let originalIsFile = download.originalRequest?.url.map { Self.directDownloadURL($0) } ?? false
        if let http = response as? HTTPURLResponse,
           !(200...299).contains(http.statusCode) || (http.mimeType?.lowercased() == "text/html" &&
            originalIsFile && !(http.value(forHTTPHeaderField: "Content-Disposition")?.lowercased().hasPrefix("attachment") ?? false)) {
            rejectedDownloads.insert(id)
            untrackDownload(download)
            showDownloadFailureNotice(request: download.originalRequest)
            completionHandler(nil)
            return
        }
        if cancellingDownloads.contains(id) {
            completionHandler(nil)
            return
        }
        // A unique temporary directory avoids collisions and untrusted path traversal.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ChatGPTDownload-" + UUID().uuidString, isDirectory: true)
        let safeName = DownloadLibrary.sanitizedFilename(suggestedFilename)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent(safeName)
            downloads[id] = url
            updateDownloadStatus()
            completionHandler(url)
        } catch {
            rejectedDownloads.insert(id)
            untrackDownload(download)
            showNotice("Could not prepare the download.")
            completionHandler(nil)
        }
    }

    func downloadDidFinish(_ download: WKDownload) {
        let id = ObjectIdentifier(download)
        rejectedDownloads.remove(id)
        if cancellingDownloads.contains(id) { return }
        untrackDownload(download)
        guard let url = downloads.removeValue(forKey: id) else { return }
        let epoch = downloadEpoch
        let targetFolder: URL
        do {
            targetFolder = try downloadsDirectory()
        } catch {
            // Keep the staged file available even if moving to Documents fails.
            status.download = DownloadedFile(url: url)
            showNotice("File downloaded, but could not be saved to Downloads. Open it to save a copy.", kind: .warning)
            return
        }
        let queue = downloadFileQueue
        Task { @MainActor [weak self] in
            do {
                let destination: URL = try await Task.detached(priority: .userInitiated) {
                    try await withCheckedThrowingContinuation { continuation in
                        queue.async {
                            let manager = FileManager.default
                            do {
                                try manager.createDirectory(at: targetFolder, withIntermediateDirectories: true)
                                let filename = url.lastPathComponent
                                var movedURL: URL?
                                for attempt in 0..<8 {
                                    let candidate = DownloadLibrary.uniqueFileURL(
                                        in: targetFolder,
                                        filename: filename,
                                        fileManager: manager
                                    )
                                    do {
                                        try manager.moveItem(at: url, to: candidate)
                                        movedURL = candidate
                                        break
                                    } catch let error as CocoaError where error.code == .fileWriteFileExists && attempt < 7 {
                                        continue
                                    }
                                }
                                guard let destination = movedURL else {
                                    throw CocoaError(.fileWriteFileExists)
                                }
                                try? manager.removeItem(at: url.deletingLastPathComponent())
                                continuation.resume(returning: destination)
                            } catch {
                                continuation.resume(throwing: error)
                            }
                        }
                    }
                }.value
                guard let self, self.downloadEpoch == epoch else { return }
                self.status.download = DownloadedFile(url: destination)
                self.playNotificationFeedback(.success)
            } catch {
                guard let self, self.downloadEpoch == epoch else { return }
                // Keep the staged file available even if moving to Documents fails.
                self.status.download = DownloadedFile(url: url)
                self.showNotice("File downloaded, but could not be saved to Downloads. Open it to save a copy.", kind: .warning)
            }
        }
    }
    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        let id = ObjectIdentifier(download)
        if rejectedDownloads.remove(id) != nil { return }
        if cancellingDownloads.contains(id) { return }
        untrackDownload(download)
        if let url = downloads.removeValue(forKey: id) {
            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
        }
        showDownloadFailureNotice(request: download.originalRequest)
    }

    private static func hasActiveImagePreview(from root: UIViewController) -> Bool {
        var top = root
        var ancestors: Set<ObjectIdentifier> = [ObjectIdentifier(top)]
        while let parent = top.presentingViewController ?? top.parent,
              ancestors.insert(ObjectIdentifier(parent)).inserted {
            top = parent
        }
        var stack: [UIViewController] = [top]
        var visited: Set<ObjectIdentifier> = [ObjectIdentifier(top)]
        while let controller = stack.popLast() {
            if controller is QLPreviewController { return true }
            if let navigation = controller as? UINavigationController {
                for vc in navigation.viewControllers where visited.insert(ObjectIdentifier(vc)).inserted {
                    stack.append(vc)
                }
            }
            if let presented = controller.presentedViewController,
               visited.insert(ObjectIdentifier(presented)).inserted {
                stack.append(presented)
            }
            for child in controller.children where visited.insert(ObjectIdentifier(child)).inserted {
                stack.append(child)
            }
        }
        return false
    }

    private static func isInlineSearchController(_ viewController: UIViewController) -> Bool {
        guard let search = viewController as? UISearchController else { return false }
        return search.searchResultsController == nil
    }

    private static func presentationTarget(from root: UIViewController) -> UIViewController? {
        guard !root.isBeingPresented, !root.isBeingDismissed else { return nil }
        guard let presented = root.presentedViewController else {
            return root
        }
        guard isInlineSearchController(presented),
              !presented.isBeingPresented,
              !presented.isBeingDismissed,
              presented.viewIfLoaded?.window != nil,
              presented.presentedViewController == nil else {
            return nil
        }
        return presented
    }

    private static func isPresentationBusy(on viewController: UIViewController) -> Bool {
        viewController.isBeingDismissed
            || viewController.isBeingPresented
            || viewController.presentedViewController?.isBeingDismissed == true
            || viewController.presentedViewController?.isBeingPresented == true
            || viewController.presentedViewController?.presentedViewController?.isBeingDismissed == true
            || viewController.presentedViewController?.presentedViewController?.isBeingPresented == true
    }

    private func presenter() -> UIViewController? {
        guard let window = webView.window, var current = window.rootViewController else { return nil }
        while true {
            if let presented = current.presentedViewController, !presented.isBeingDismissed {
                if Self.isInlineSearchController(presented) {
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
                    if media == .audio {
                        showNotice("Microphone access is unavailable. Check Settings to use voice.", kind: .warning,
                                   actionTitle: NSLocalizedString("Settings", comment: "")) { [weak self] in
                            self?.openAppSettings()
                        }
                    } else if media == .video {
                        showCameraUnavailableNotice()
                    }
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
