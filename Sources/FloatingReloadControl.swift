import UIKit
import WebKit
import AVFoundation
import OSLog

private final class ToolbarActionsScrollView: UIScrollView {
    override func touchesShouldCancel(in view: UIView) -> Bool {
        view is UIButton || super.touchesShouldCancel(in: view)
    }
}

/// A single UIKit surface owns BOTH WKWebView and the small floating capsule.
/// There is no full-screen toolbar overlay or independent SwiftUI hosting view.
final class BrowserSurfaceView: UIView, UIGestureRecognizerDelegate, UIScrollViewDelegate {
    struct HistoryMenuItem {
        let title: String
        let subtitle: String?
        let select: () -> Void
    }

    private let webView: WKWebView
    var reload: () -> Void = {}
    var back: () -> Void = {}
    var forward: () -> Void = {}
    var historyItems: (Bool) -> [HistoryMenuItem] = { _ in [] }
    var screenshot: () -> Void = {}
    var paste: () -> Void = {}
    var pickPhotos: () -> Void = {}
    var findOnPage: () -> Void = {}
    var openDownloads: () -> Void = {}
    var openHome: () -> Void = {}
    var openTemporaryChat: () -> Void = {}
    var scrollToEdge: (String) -> Void = { _ in }
    var openResponseList: () -> Void = {}
    var copyLastResponse: () -> Void = {}
    var copyChatLink: () -> Void = {}
    var openChatLinks: () -> Void = {}
    var exportChat: () -> Void = {}
    var adjustPageZoom: (Int, Bool) -> Void = { _, _ in }
    var openSettings: () -> Void = {}
    var dockedModeChanged: (Bool) -> Void = { _ in }
    var cameraPrewarm: () -> Void = {}
    var cameraBegin: () -> Bool = { false }
    var cameraEnd: (Bool) -> Void = { _ in }
    var cameraZoom: (CGFloat) -> Void = { _ in }
    var cameraPreviewLiveChanged: (Bool) -> Void = { _ in }
    var composerVisibilityChanged: (Bool) -> Void = { _ in }
    var screenshotAnchorRect: CGRect {
        let anchor = screenshotButton ?? panel
        return anchor.convert(anchor.bounds, to: webView)
    }

    private enum StyleMenuAction {
        case floating
        case docked
        case findOnPage
        case copyLastResponse
        case responseList
        case chatLinks
        case exportChat
        case downloads
        case home
        case temporaryChat
        case settings
    }

    private var docked: Bool
    private var dockedComposerGap: Double
    private var panelOpacity: Double
    private var hapticsEnabled: Bool
    private var webPageZoom: Double
    private var configuredActions: [ToolbarAction] = []
    private var actionButtonsByAction: [ToolbarAction: UIButton] = [:]
    private weak var pasteButton: UIButton?
    private weak var screenshotButton: UIButton?
    private weak var backButton: UIButton?
    private weak var forwardButton: UIButton?
    private weak var cameraButton: UIButton?
    private weak var toggleComposerButton: UIButton?

    private var composerHidden = false
    private var composerX: Double?
    private var composerWidth: Double?
    // Reclaim trailing space at most once for a given native viewport.
    // A resize caused by our own correction cannot feed back into the reserve.
    private var composerSpacing = DockedComposerSpacing()
    private var stylePicker: UIVisualEffectView?
    private var styleScroll: UIScrollView?
    private var styleRows: [UIButton] = []
    private var styleRowRestingColors: [UIColor] = []
    private var styleActions: [StyleMenuAction] = []
    private var styleFingerSelection: Int?
    private var styleFingerOrigin: CGPoint?
    private weak var styleZoomOutButton: UIButton?
    private weak var styleZoomResetButton: UIButton?
    private weak var styleZoomInButton: UIButton?
    private var cameraCancelButton: UIButton?
    private var zoomMinimum: CGFloat = 1
    var clipboardBegin: () -> Bool = { false }
    var clipboardEnd: (Int?) -> Void = { _ in }
    private var clipboardHolding = false
    private var clipboardPicker: UIVisualEffectView?
    private var clipboardScroll: UIScrollView?
    private var clipboardRows: [UIButton] = []
    private var clipboardSelected: Int?
    private var clipboardFinger: CGPoint?
    private var clipboardFingerOrigin: CGPoint?
    private var clipboardScrollLink: CADisplayLink?
    private var clipboardViewport: CGSize?
    private var cameraGesture: HoldZoomGesture?
    private var cameraOrigin: CGPoint?
    private var cameraCancelAnchorY: CGFloat?
    private var cameraCancelIntent = CameraCancelIntent()
    private var zoomMaximum: CGFloat = 1
    private var appliedZoom: CGFloat = 1
    private var requestedZoom: CGFloat = 1
    private var zoomReady = false
    private var cameraPreview: UIView?
    private var cameraLoadingIndicator: UIActivityIndicatorView?
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var cachedPreviewLayer: AVCaptureVideoPreviewLayer?
    private var previewLayerObservation: NSKeyValueObservation?
    private var cameraHolding = false
    private var cameraViewport: CGSize?
    private var cameraSafeAreaInsets: UIEdgeInsets?
    private var cameraInterfaceOrientation: UIInterfaceOrientation?
    private var clipboardSafeAreaInsets: UIEdgeInsets?
    var cameraPreviewIsLive: Bool { previewLayer?.isPreviewing == true }

    private let defaults = UserDefaults.standard
    // Persistent capsule must not resample the moving web page on every
    // compositor frame. A static material keeps contrast without live blur.
    private let panel = UIVisualEffectView(effect: nil)
    private let actionsScrollView = ToolbarActionsScrollView()
    private var actionsScrollMask: CAGradientLayer?
    private var lastActionsScrollFadeState: (fadeLeading: Bool, fadeTrailing: Bool, size: CGSize, docked: Bool)?
    private let stack = UIStackView()
    private var accessibilityObservers: [NSObjectProtocol] = []
    private let feedback = UIImpactFeedbackGenerator(style: .light)
    private let performanceLogger = Logger(subsystem: "com.quangtruong.chatgptweb", category: "Toolbar")
    private var dragStartedAt: TimeInterval?
    private enum PopupSlot {
        case style
        case clipboard
    }

    private var expansionAnimationGeneration: UInt64 = 0
    private var expansionAnimator: UIViewPropertyAnimator?
    private var modeTransitionAnimator: UIViewPropertyAnimator?
    private var dragSettleAnimator: UIViewPropertyAnimator?
    private var dragLiftAnimator: UIViewPropertyAnimator?
    private var stylePickerAnimator: UIViewPropertyAnimator?
    private weak var dismissingStylePicker: UIView?
    private var clipboardPickerAnimator: UIViewPropertyAnimator?
    private weak var dismissingClipboardPicker: UIView?
    private let panelWidth: CGFloat = 44
    private let margin: CGFloat = 6
    private var storedX: Double
    private var storedY: Double
    private var expanded: Bool
    private var dragOrigin: CGPoint?
    private var dragTranslation: CGPoint = .zero
    private weak var panGesture: UIPanGestureRecognizer?
    private var lastViewportSize: CGSize?
    private var lastSafeAreaInsets: UIEdgeInsets?
    private var actionButtons: [UIButton] = []
    private var toggleButton: UIButton!
    private var divider: UIView!
    private var availability: (back: Bool, forward: Bool, capturing: Bool, pasting: Bool)?
    private var laidOutPanelSize: CGSize?
    private var laidOutExpanded: Bool?
    private var laidOutDocked: Bool?
    private var laidOutActionCount: Int?
    private var laidOutDisplayScale: CGFloat?
    private var dismissingTouchTimestamp: TimeInterval?
    private var hairline: CGFloat { 1 / max(1, traitCollection.displayScale) }
    private lazy var clipboardSymbol = UIImage(systemName: "clipboard")
    private lazy var hourglassSymbol = UIImage(systemName: "hourglass")
    private var clipboardRowHeight: CGFloat {
        let title = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: traitCollection)
        let subtitle = UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: traitCollection)
        return max(54, ceil(title.lineHeight + subtitle.lineHeight + 12))
    }

    init(webView: WKWebView, configuration: ToolbarConfiguration = ToolbarConfiguration()) {
        self.webView = webView
        let initialDefaults = UserDefaults.standard
        storedX = initialDefaults.object(forKey: "floatingReloadX") as? Double ?? 1
        storedY = initialDefaults.object(forKey: "floatingReloadY") as? Double ?? 0.6
        expanded = initialDefaults.bool(forKey: "floatingToolbarExpanded")
        docked = configuration.docked
        dockedComposerGap = configuration.dockedComposerGap
        panelOpacity = configuration.panelOpacity
        hapticsEnabled = configuration.hapticsEnabled
        webPageZoom = ToolbarConfiguration.clampPageZoom(configuration.webPageZoom)
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false
        panel.clipsToBounds = true
        panel.layer.cornerCurve = .continuous
        applyPanelAppearance()
        addSubview(webView)
        addSubview(panel)
        actionsScrollView.showsHorizontalScrollIndicator = false
        actionsScrollView.showsVerticalScrollIndicator = false
        actionsScrollView.contentInsetAdjustmentBehavior = .never
        actionsScrollView.alwaysBounceHorizontal = false
        actionsScrollView.alwaysBounceVertical = false
        actionsScrollView.bounces = true
        actionsScrollView.delaysContentTouches = false
        actionsScrollView.canCancelContentTouches = true
        actionsScrollView.clipsToBounds = true
        actionsScrollView.isScrollEnabled = false
        actionsScrollView.delegate = self
        panel.contentView.addSubview(actionsScrollView)

        stack.axis = .vertical
        stack.alignment = .fill
        stack.distribution = .fillEqually
        stack.spacing = 0
        actionsScrollView.addSubview(stack)

        toggleButton = makeButton(symbol: "ellipsis",
                                  label: NSLocalizedString("Expand toolbar", comment: ""),
                                  identifier: "toolbar.toggle") { [weak self] in self?.toggle() }
        toggleButton.accessibilityHint = NSLocalizedString("Shows or hides the toolbar actions", comment: "")
        let styleHold = UILongPressGestureRecognizer(target: self, action: #selector(toolbarStyleHold(_:)))
        styleHold.minimumPressDuration = 0.32
        styleHold.allowableMovement = 12
        styleHold.cancelsTouchesInView = true
        toggleButton.addGestureRecognizer(styleHold)
        toggleButton.accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: NSLocalizedString("Toolbar layout", comment: ""), target: self, selector: #selector(openToolbarStyle(_:))),
            UIAccessibilityCustomAction(name: NSLocalizedString("Find on page", comment: ""), target: self, selector: #selector(accessibilityFindOnPage(_:))),
            UIAccessibilityCustomAction(name: NSLocalizedString("Copy latest response", comment: ""), target: self, selector: #selector(accessibilityCopyLastResponse(_:))),
            UIAccessibilityCustomAction(name: NSLocalizedString("Sent messages", comment: ""), target: self, selector: #selector(accessibilityResponseList(_:))),
            UIAccessibilityCustomAction(name: NSLocalizedString("Links in chat", comment: ""), target: self, selector: #selector(accessibilityOpenChatLinks(_:))),
            UIAccessibilityCustomAction(name: NSLocalizedString("Export chat", comment: ""), target: self, selector: #selector(accessibilityExportChat(_:))),
            UIAccessibilityCustomAction(name: NSLocalizedString("Downloads", comment: ""), target: self, selector: #selector(accessibilityOpenDownloads(_:))),
            UIAccessibilityCustomAction(name: NSLocalizedString("New chat", comment: ""), target: self, selector: #selector(accessibilityOpenHome(_:))),
            UIAccessibilityCustomAction(name: NSLocalizedString("Temporary chat", comment: ""), target: self, selector: #selector(accessibilityOpenTemporaryChat(_:))),
            UIAccessibilityCustomAction(name: NSLocalizedString("Toolbar settings", comment: ""), target: self, selector: #selector(accessibilityOpenSettings(_:)))
        ]
        panel.contentView.addSubview(toggleButton)

        divider = UIView()
        divider.backgroundColor = UIColor.white.withAlphaComponent(0.18)
        divider.isUserInteractionEnabled = false
        panel.contentView.addSubview(divider)

        let pan = UIPanGestureRecognizer(target: self, action: #selector(didPan(_:)))
        pan.cancelsTouchesInView = true
        pan.delaysTouchesBegan = false
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        pan.require(toFail: styleHold)
        panGesture = pan
        panel.addGestureRecognizer(pan)
        pan.isEnabled = !docked

        for name in [UIAccessibility.reduceTransparencyStatusDidChangeNotification,
                     UIAccessibility.darkerSystemColorsStatusDidChangeNotification] {
            accessibilityObservers.append(
                NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    self?.applyPanelAppearance()
                }
            )
        }

        rebuildActionButtons(configuration.actions)
        refreshExpandedState()
        updateAvailability(canBack: false, canForward: false, capturing: false, pasting: false)
    }

    deinit {
        for observer in accessibilityObservers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    required init?(coder: NSCoder) { return nil }

    private func triggerFeedback() {
        guard hapticsEnabled else { return }
        feedback.prepare()
        feedback.impactOccurred()
    }

    private func applyPanelAppearance() {
        applyPanelBorderAppearance()
        let baseWhite: CGFloat = docked ? 0.17 : 0.13
        let alpha: CGFloat
        if UIAccessibility.isReduceTransparencyEnabled {
            alpha = 1.0
        } else {
            alpha = docked ? CGFloat(min(1.0, max(0.82, panelOpacity + 0.06))) : CGFloat(panelOpacity)
        }
        panel.backgroundColor = UIColor(white: baseWhite, alpha: alpha)
    }

    private func applyPanelBorderAppearance() {
        panel.layer.borderWidth = hairline
        let borderAlpha: CGFloat = (UIAccessibility.isDarkerSystemColorsEnabled || traitCollection.accessibilityContrast == .high) ? 0.48 : 0.22
        panel.layer.borderColor = UIColor.white.withAlphaComponent(borderAlpha).cgColor
    }

    func applyConfiguration(_ config: ToolbarConfiguration) {
        let actionsChanged = configuredActions != config.actions
        let gapChanged = abs(dockedComposerGap - config.dockedComposerGap) >= 0.1
        let opacityChanged = abs(panelOpacity - config.panelOpacity) >= 0.005
        let clampedZoom = ToolbarConfiguration.clampPageZoom(config.webPageZoom)
        let zoomChanged = abs(webPageZoom - clampedZoom) >= 0.005
        hapticsEnabled = config.hapticsEnabled
        dockedComposerGap = config.dockedComposerGap
        panelOpacity = config.panelOpacity
        webPageZoom = clampedZoom

        if actionsChanged {
            let previousAvailability = availability
            rebuildActionButtons(config.actions)
            if let previousAvailability {
                availability = nil
                updateAvailability(canBack: previousAvailability.back, canForward: previousAvailability.forward,
                                   capturing: previousAvailability.capturing, pasting: previousAvailability.pasting)
            }
        }
        if docked != config.docked {
            chooseStyle(docked: config.docked, notifyOwner: false, playFeedback: false)
        } else if actionsChanged {
            laidOutPanelSize = nil
            refreshExpandedState()
            setNeedsLayout()
        }
        if opacityChanged {
            applyPanelAppearance()
        }
        if gapChanged {
            setNeedsLayout()
        }
        if zoomChanged, stylePicker != nil {
            updateStylePickerZoomControls()
        }
    }

    private func rebuildActionButtons(_ actions: [ToolbarAction]) {
        expansionAnimationGeneration &+= 1
        expansionAnimator?.stopAnimation(true)
        expansionAnimator = nil
        panel.alpha = 1
        configuredActions = actions
        for old in actionButtons {
            stack.removeArrangedSubview(old)
            old.removeFromSuperview()
        }
        actionButtons.removeAll()
        actionButtonsByAction.removeAll()
        pasteButton = nil
        screenshotButton = nil
        backButton = nil
        forwardButton = nil
        cameraButton = nil
        toggleComposerButton = nil

        for action in actions {
            let button = makeActionButton(for: action)
            actionButtons.append(button)
            actionButtonsByAction[action] = button
            stack.addArrangedSubview(button)
        }
        actionsScrollView.contentOffset = .zero
        lastActionsScrollFadeState = nil
        laidOutActionCount = nil
        laidOutPanelSize = nil
    }

    private func makeActionButton(for action: ToolbarAction) -> UIButton {
        let btn: UIButton
        switch action {
        case .reload:
            btn = makeButton(symbol: action.symbolName, label: action.localizedTitle,
                             identifier: action.accessibilityIdentifier) { [weak self] in self?.reload() }
        case .paste:
            btn = makeButton(symbol: action.symbolName, label: action.localizedTitle,
                             identifier: action.accessibilityIdentifier) { [weak self] in self?.paste() }
            let hold = UILongPressGestureRecognizer(target: self, action: #selector(clipboardHold(_:)))
            hold.minimumPressDuration = 0.28
            hold.allowableMovement = 18
            hold.cancelsTouchesInView = true
            btn.addGestureRecognizer(hold)
            panGesture?.require(toFail: hold)
            btn.accessibilityCustomActions = [
                UIAccessibilityCustomAction(name: NSLocalizedString("Choose clipboard item", comment: ""),
                                             target: self, selector: #selector(openClipboardPickerForAccessibility(_:)))
            ]
            pasteButton = btn
        case .photoPicker:
            btn = makeButton(symbol: action.symbolName, label: action.localizedTitle,
                             identifier: action.accessibilityIdentifier) { [weak self] in self?.pickPhotos() }
        case .screenshot:
            btn = makeButton(symbol: action.symbolName, label: action.localizedTitle,
                             identifier: action.accessibilityIdentifier) { [weak self] in self?.screenshot() }
            screenshotButton = btn
        case .back:
            btn = makeButton(symbol: action.symbolName, label: action.localizedTitle,
                             identifier: action.accessibilityIdentifier) { [weak self] in self?.back() }
            btn.showsMenuAsPrimaryAction = false
            btn.menu = makeHistoryMenu(forward: false)
            backButton = btn
        case .forward:
            btn = makeButton(symbol: action.symbolName, label: action.localizedTitle,
                             identifier: action.accessibilityIdentifier) { [weak self] in self?.forward() }
            btn.showsMenuAsPrimaryAction = false
            btn.menu = makeHistoryMenu(forward: true)
            forwardButton = btn
        case .camera:
            btn = makeButton(symbol: action.symbolName, label: action.localizedTitle,
                             identifier: action.accessibilityIdentifier) { [weak self] in
                guard let self, UIAccessibility.isVoiceOverRunning else { return }
                _ = self.beginAccessibleCameraPreview()
            }
            // Start warming the stopped capture graph at finger touch-down (0 ms) before hold completes.
            btn.addAction(UIAction { [weak self] _ in
                self?.cameraPrewarm()
            }, for: .touchDown)
            btn.accessibilityCustomActions = [
                UIAccessibilityCustomAction(name: NSLocalizedString("Open camera preview", comment: ""),
                                             target: self, selector: #selector(accessibilityOpenCameraPreview(_:)))
            ]
            let hold = UILongPressGestureRecognizer(target: self, action: #selector(cameraHold(_:)))
            hold.minimumPressDuration = 0.08
            hold.numberOfTouchesRequired = 1
            hold.allowableMovement = 24
            hold.cancelsTouchesInView = true
            btn.addGestureRecognizer(hold)
            cameraButton = btn
        case .newChat:
            btn = makeButton(symbol: action.symbolName, label: action.localizedTitle,
                             identifier: action.accessibilityIdentifier) { [weak self] in self?.openHome() }
        case .temporaryChat:
            btn = makeButton(symbol: action.symbolName, label: action.localizedTitle,
                             identifier: action.accessibilityIdentifier) { [weak self] in self?.openTemporaryChat() }
        case .scrollBottom:
            btn = makeButton(symbol: action.symbolName, label: action.localizedTitle,
                             identifier: action.accessibilityIdentifier) { [weak self] in self?.scrollToEdge("bottom") }
        case .scrollTop:
            btn = makeButton(symbol: action.symbolName, label: action.localizedTitle,
                             identifier: action.accessibilityIdentifier) { [weak self] in self?.scrollToEdge("top") }
        case .previousResponse:
            btn = makeButton(symbol: action.symbolName, label: action.localizedTitle,
                             identifier: action.accessibilityIdentifier) { [weak self] in self?.scrollToEdge("previousResponse") }
            let hold = UILongPressGestureRecognizer(target: self, action: #selector(responseListHold(_:)))
            hold.minimumPressDuration = 0.28
            hold.allowableMovement = 12
            hold.cancelsTouchesInView = true
            btn.addGestureRecognizer(hold)
            panGesture?.require(toFail: hold)
            btn.accessibilityCustomActions = [
                UIAccessibilityCustomAction(name: NSLocalizedString("Sent messages", comment: ""),
                                            target: self, selector: #selector(accessibilityResponseList(_:)))
            ]
        case .findOnPage:
            btn = makeButton(symbol: action.symbolName, label: action.localizedTitle,
                             identifier: action.accessibilityIdentifier) { [weak self] in self?.findOnPage() }
        case .downloads:
            btn = makeButton(symbol: action.symbolName, label: action.localizedTitle,
                             identifier: action.accessibilityIdentifier) { [weak self] in self?.openDownloads() }
        case .toggleComposer:
            btn = makeButton(symbol: composerHidden ? "keyboard" : "keyboard.chevron.compact.down",
                             label: NSLocalizedString(composerHidden ? "Show composer" : "Hide composer", comment: ""),
                             identifier: action.accessibilityIdentifier) { [weak self] in
                guard let self else { return }
                self.setComposerHidden(!self.composerHidden)
            }
            toggleComposerButton = btn
        case .copyLastResponse:
            btn = makeButton(symbol: action.symbolName, label: action.localizedTitle,
                             identifier: action.accessibilityIdentifier) { [weak self] in self?.copyLastResponse() }
        case .copyLink:
            btn = makeButton(symbol: action.symbolName, label: action.localizedTitle,
                             identifier: action.accessibilityIdentifier) { [weak self] in self?.copyChatLink() }
        case .chatLinks:
            btn = makeButton(symbol: action.symbolName, label: action.localizedTitle,
                             identifier: action.accessibilityIdentifier) { [weak self] in self?.openChatLinks() }
        case .exportChat:
            btn = makeButton(symbol: action.symbolName, label: action.localizedTitle,
                             identifier: action.accessibilityIdentifier) { [weak self] in self?.exportChat() }
        case .settings:
            btn = makeButton(symbol: action.symbolName, label: action.localizedTitle,
                             identifier: action.accessibilityIdentifier) { [weak self] in self?.openSettings() }
        }
        btn.accessibilityHint = action.localizedAccessibilityHint
        return btn
    }

    private func makeHistoryMenu(forward: Bool) -> UIMenu {
        UIMenu(children: [
            UIDeferredMenuElement.uncached { [weak self] completion in
                guard let self,
                      self.stylePicker == nil, self.dragOrigin == nil, !self.cameraHolding,
                      self.cameraPreview == nil, !self.clipboardHolding, self.clipboardPicker == nil,
                      self.availability?.capturing != true, self.availability?.pasting != true else {
                    completion([])
                    return
                }
                let items = self.historyItems(forward).map { entry in
                    UIAction(title: entry.title, subtitle: entry.subtitle, image: UIImage(systemName: "clock")) { [weak self] _ in
                        self?.triggerFeedback()
                        entry.select()
                    }
                }
                completion(items)
            }
        ])
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        applyPanelBorderAppearance()
        if previousTraitCollection?.displayScale != traitCollection.displayScale {
            setNeedsLayout()
        }
        if previousTraitCollection?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory { hideStylePicker() }
        if previousTraitCollection?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory,
           clipboardPicker != nil {
            // Re-open on demand with the new metrics instead of leaving a picker
            // whose row hit regions no longer match its Dynamic Type layout.
            hideClipboardPicker()
            clipboardEnd(nil)
        }
    }

    override var keyCommands: [UIKeyCommand]? {
        let busy = availability?.capturing == true || availability?.pasting == true
        guard !busy, window?.rootViewController?.presentedViewController == nil,
              stylePicker == nil, cameraPreview == nil, !cameraHolding,
              clipboardPicker == nil, !clipboardHolding else { return nil }
        func command(_ input: String, modifiers: UIKeyModifierFlags = .command,
                     titleKey: String, selector: Selector) -> UIKeyCommand {
            let cmd = UIKeyCommand(title: NSLocalizedString(titleKey, comment: ""),
                                   action: selector, input: input, modifierFlags: modifiers)
            cmd.wantsPriorityOverSystemBehavior = true
            return cmd
        }
        var commands: [UIKeyCommand] = [
            command("r", titleKey: "Reload page", selector: #selector(handleReloadKeyCommand)),
            command("f", titleKey: "Find on page", selector: #selector(handleFindKeyCommand)),
            command("p", modifiers: [.command, .shift], titleKey: "Choose photos", selector: #selector(handlePhotoPickerKeyCommand)),
            command("s", modifiers: [.command, .shift], titleKey: "Capture screenshot", selector: #selector(handleScreenshotKeyCommand)),
            command("c", modifiers: [.command, .shift], titleKey: "Copy latest response", selector: #selector(handleCopyLastResponseKeyCommand)),
            command("l", modifiers: [.command, .shift], titleKey: "Copy chat link", selector: #selector(handleCopyLinkKeyCommand)),
            command("u", modifiers: [.command, .shift], titleKey: "Links in chat", selector: #selector(handleChatLinksKeyCommand)),
            command("e", modifiers: [.command, .shift], titleKey: "Export chat", selector: #selector(handleExportChatKeyCommand)),
            command("j", modifiers: [.command, .shift], titleKey: "Sent messages", selector: #selector(handleResponseListKeyCommand)),
            command(UIKeyCommand.inputUpArrow, modifiers: [.command, .alternate], titleKey: "Previous sent message", selector: #selector(handlePreviousResponseKeyCommand)),
            command("d", modifiers: [.command, .shift], titleKey: "Downloads", selector: #selector(handleDownloadsKeyCommand)),
            command("h", modifiers: [.command, .shift], titleKey: "New chat", selector: #selector(handleHomeKeyCommand)),
            command("t", modifiers: [.command, .shift], titleKey: "Temporary chat", selector: #selector(handleTemporaryChatKeyCommand)),
            command("=", titleKey: "Zoom in", selector: #selector(handleZoomInKeyCommand)),
            command("-", titleKey: "Zoom out", selector: #selector(handleZoomOutKeyCommand)),
            command("0", titleKey: "Reset text size", selector: #selector(handleZoomResetKeyCommand)),
            command(",", titleKey: "Toolbar settings", selector: #selector(handleSettingsKeyCommand))
        ]
        // Also match ⌘+ (US Shift+= and international unshifted +) without duplicating the ⌘ HUD entry.
        let zoomInAliases: [(String, UIKeyModifierFlags)] = [
            ("+", .command),
            ("+", [.command, .shift]),
            ("=", [.command, .shift])
        ]
        for (input, modifiers) in zoomInAliases {
            let alias = UIKeyCommand(title: "", action: #selector(handleZoomInKeyCommand),
                                     input: input, modifierFlags: modifiers)
            alias.wantsPriorityOverSystemBehavior = true
            commands.append(alias)
        }
        if availability?.back == true {
            commands.append(command("[", titleKey: "Go back", selector: #selector(handleBackKeyCommand)))
        }
        if availability?.forward == true {
            commands.append(command("]", titleKey: "Go forward", selector: #selector(handleForwardKeyCommand)))
        }
        if docked || composerHidden || configuredActions.contains(.toggleComposer) {
            commands.append(command("k", modifiers: [.command, .shift],
                                    titleKey: composerHidden ? "Show composer" : "Hide composer",
                                    selector: #selector(handleToggleComposerKeyCommand)))
        }
        return commands
    }

    @objc private func handleReloadKeyCommand() { reload() }
    @objc private func handleBackKeyCommand() { back() }
    @objc private func handleForwardKeyCommand() { forward() }
    @objc private func handleFindKeyCommand() { findOnPage() }
    @objc private func handlePhotoPickerKeyCommand() { pickPhotos() }
    @objc private func handleScreenshotKeyCommand() { screenshot() }
    @objc private func handleCopyLastResponseKeyCommand() { copyLastResponse() }
    @objc private func handleCopyLinkKeyCommand() { copyChatLink() }
    @objc private func handleChatLinksKeyCommand() { openChatLinks() }
    @objc private func handleExportChatKeyCommand() { exportChat() }
    @objc private func handleResponseListKeyCommand() { openResponseList() }
    @objc private func handlePreviousResponseKeyCommand() { scrollToEdge("previousResponse") }
    @objc private func handleDownloadsKeyCommand() { openDownloads() }
    @objc private func handleHomeKeyCommand() { openHome() }
    @objc private func handleTemporaryChatKeyCommand() { openTemporaryChat() }
    @objc private func handleZoomInKeyCommand() { adjustPageZoom(1, true) }
    @objc private func handleZoomOutKeyCommand() { adjustPageZoom(-1, true) }
    @objc private func handleZoomResetKeyCommand() { adjustPageZoom(0, true) }
    @objc private func handleSettingsKeyCommand() { openSettings() }
    @objc private func handleToggleComposerKeyCommand() { setComposerHidden(!composerHidden) }

    override func accessibilityPerformEscape() -> Bool {
        if cameraPreview != nil { cancelCameraFromControl(); return true }
        if clipboardPicker != nil { hideClipboardPicker(); clipboardEnd(nil); return true }
        if stylePicker != nil { hideStylePicker(); UIAccessibility.post(notification: .layoutChanged, argument: toggleButton); return true }
        return super.accessibilityPerformEscape()
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        setNeedsLayout()
    }

    private func popupAnimator(for slot: PopupSlot) -> UIViewPropertyAnimator? {
        switch slot {
        case .style: return stylePickerAnimator
        case .clipboard: return clipboardPickerAnimator
        }
    }

    private func setPopupAnimator(_ animator: UIViewPropertyAnimator?, for slot: PopupSlot) {
        switch slot {
        case .style: stylePickerAnimator = animator
        case .clipboard: clipboardPickerAnimator = animator
        }
    }

    private func dismissingPopup(for slot: PopupSlot) -> UIView? {
        switch slot {
        case .style: return dismissingStylePicker
        case .clipboard: return dismissingClipboardPicker
        }
    }

    private func setDismissingPopup(_ view: UIView?, for slot: PopupSlot) {
        switch slot {
        case .style: dismissingStylePicker = view
        case .clipboard: dismissingClipboardPicker = view
        }
    }

    private func clearDismissingPopup(for slot: PopupSlot) {
        dismissingPopup(for: slot)?.removeFromSuperview()
        setDismissingPopup(nil, for: slot)
    }

    private func untransformedFrame(of view: UIView) -> CGRect {
        let size = view.bounds.size
        return CGRect(
            x: view.center.x - size.width / 2,
            y: view.center.y - size.height / 2,
            width: size.width,
            height: size.height
        )
    }

    private func originTransform(for frame: CGRect, toward origin: CGPoint?, scale: CGFloat) -> CGAffineTransform {
        guard let origin else { return CGAffineTransform(scaleX: scale, y: scale) }
        let dx = (origin.x - frame.midX) * (1 - scale)
        let dy = (origin.y - frame.midY) * (1 - scale)
        return CGAffineTransform(translationX: dx, y: dy).scaledBy(x: scale, y: scale)
    }

    private func animatePresentation(_ view: UIView, slot: PopupSlot, from origin: CGPoint? = nil,
                                     duration: TimeInterval = MotionTokens.Duration.enterPopup,
                                     initialScale: CGFloat = 0.94) {
        popupAnimator(for: slot)?.stopAnimation(true)
        setPopupAnimator(nil, for: slot)
        clearDismissingPopup(for: slot)
        guard window != nil else {
            view.alpha = 1
            view.transform = .identity
            return
        }
        let reduceMotion = UIAccessibility.isReduceMotionEnabled
        view.alpha = 0
        let animator: UIViewPropertyAnimator
        if !reduceMotion {
            view.transform = originTransform(for: untransformedFrame(of: view), toward: origin, scale: initialScale)
            animator = MotionTokens.UIKitMotion.springAnimator(
                duration: duration,
                dampingRatio: MotionTokens.Spring.defaultDamping
            ) {
                view.alpha = 1
                view.transform = .identity
            }
        } else {
            animator = MotionTokens.UIKitMotion.easeOutAnimator(duration: MotionTokens.Duration.reducedMotion) {
                view.alpha = 1
            }
        }
        let animatorID = ObjectIdentifier(animator)
        animator.addCompletion { [weak self] _ in
            guard let self, let current = self.popupAnimator(for: slot), ObjectIdentifier(current) == animatorID else { return }
            self.setPopupAnimator(nil, for: slot)
        }
        setPopupAnimator(animator, for: slot)
        animator.startAnimation()
    }

    private func animateDismissal(_ view: UIView, slot: PopupSlot, to origin: CGPoint? = nil,
                                  duration: TimeInterval = MotionTokens.Duration.exitFast,
                                  finalScale: CGFloat = 0.95,
                                  completion: @escaping () -> Void) {
        let interruptedPresentation: (alpha: CGFloat, transform: CGAffineTransform?)?
        if popupAnimator(for: slot)?.isRunning == true,
           dismissingPopup(for: slot) == nil,
           let presentation = view.layer.presentation() {
            let transform = CATransform3DIsAffine(presentation.transform)
                ? presentation.affineTransform()
                : nil
            interruptedPresentation = (CGFloat(presentation.opacity), transform)
        } else {
            interruptedPresentation = nil
        }
        popupAnimator(for: slot)?.stopAnimation(true)
        setPopupAnimator(nil, for: slot)
        clearDismissingPopup(for: slot)
        guard window != nil else {
            completion()
            return
        }
        if let interruptedPresentation {
            view.alpha = interruptedPresentation.alpha
            if let transform = interruptedPresentation.transform {
                view.transform = transform
            }
        }
        setDismissingPopup(view, for: slot)
        let reduceMotion = UIAccessibility.isReduceMotionEnabled
        let targetTransform = reduceMotion
            ? .identity
            : originTransform(for: untransformedFrame(of: view), toward: origin, scale: finalScale)
        let animator = MotionTokens.UIKitMotion.easeOutAnimator(
            duration: reduceMotion ? 0.10 : duration
        ) {
            view.alpha = 0
            if !reduceMotion {
                view.transform = targetTransform
            }
        }
        let animatorID = ObjectIdentifier(animator)
        animator.addCompletion { [weak self, weak view] _ in
            if let self {
                if let current = self.popupAnimator(for: slot), ObjectIdentifier(current) == animatorID {
                    self.setPopupAnimator(nil, for: slot)
                }
                if let view, self.dismissingPopup(for: slot) === view {
                    self.setDismissingPopup(nil, for: slot)
                }
            }
            completion()
        }
        setPopupAnimator(animator, for: slot)
        animator.startAnimation()
    }

    private func setButtonImage(_ button: UIButton?, image: UIImage?, animated: Bool = true) {
        guard let button, button.image(for: .normal) != image else { return }
        guard animated, window != nil, !UIAccessibility.isReduceMotionEnabled else {
            button.setImage(image, for: .normal)
            return
        }
        UIView.transition(with: button, duration: MotionTokens.Duration.iconSwap,
                          options: [.transitionCrossDissolve, .allowUserInteraction, .beginFromCurrentState]) {
            button.setImage(image, for: .normal)
        }
    }

    private func restingAlpha(for button: UIButton) -> CGFloat {
        if button.isEnabled { return 1 }
        return (button === backButton || button === forwardButton || button === screenshotButton) ? 0.35 : 0.45
    }

    private func makeButton(symbol: String, label: String, identifier: String,
                            action: @escaping () -> Void) -> UIButton {
        let button = UIButton(type: .system)
        button.tintColor = .white
        button.setPreferredSymbolConfiguration(UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold), forImageIn: .normal)
        button.setImage(UIImage(systemName: symbol), for: .normal)
        button.accessibilityLabel = label
        button.accessibilityIdentifier = identifier
        // Tactile press-down feedback on the glyph only; button hit bounds stay 100% fixed.
        button.addAction(UIAction { [weak button] _ in
            guard let icon = button?.imageView else { return }
            if UIAccessibility.isReduceMotionEnabled {
                icon.alpha = 0.78
            } else {
                UIView.animate(withDuration: MotionTokens.Duration.pressDown, delay: 0,
                               options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) {
                    icon.transform = CGAffineTransform(scaleX: 0.88, y: 0.88)
                    icon.alpha = 0.78
                }
            }
        }, for: .touchDown)
        let restoreIcon = UIAction { [weak button] _ in
            guard let icon = button?.imageView else { return }
            if UIAccessibility.isReduceMotionEnabled {
                icon.transform = .identity
                icon.alpha = 1
            } else {
                UIView.animate(withDuration: 0.20, delay: 0,
                               usingSpringWithDamping: MotionTokens.Spring.tactileDamping,
                               initialSpringVelocity: 0.35,
                               options: [.beginFromCurrentState, .allowUserInteraction]) {
                    icon.transform = .identity
                    icon.alpha = 1
                }
            }
        }
        button.addAction(restoreIcon, for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
        button.addAction(UIAction { [weak self] _ in
            guard let self, self.stylePicker == nil, self.dragOrigin == nil, !self.cameraHolding, self.cameraPreview == nil,
                  !self.clipboardHolding, self.clipboardPicker == nil else { return }
            self.triggerFeedback()
            action()
        }, for: .touchUpInside)
        return button
    }

    func updateAvailability(canBack: Bool, canForward: Bool, capturing: Bool, pasting: Bool) {
        // SwiftUI updates this representable for other browser status changes.
        // Touch UIKit properties only when the relevant state actually changes.
        let busy = capturing || pasting
        let busyChanged = availability?.capturing != capturing || availability?.pasting != pasting
        let collapsing = !docked && !expanded && expansionAnimator?.isRunning == true
        if busyChanged {
            for (action, button) in actionButtonsByAction where action != .back && action != .forward {
                button.isEnabled = !busy
                if !collapsing {
                    button.alpha = busy ? (action == .screenshot ? 0.35 : 0.45) : 1
                }
            }
            if let pasteButton {
                setButtonImage(pasteButton, image: pasting ? hourglassSymbol : clipboardSymbol)
                pasteButton.accessibilityLabel = NSLocalizedString(pasting ? "Pasting…" : "Paste", comment: "")
            }
            toggleButton.isEnabled = !busy
            toggleButton.alpha = busy ? 0.45 : 1
            if busy { hideStylePicker() }
        }
        if availability?.back != canBack || busyChanged {
            let enabled = canBack && !busy
            backButton?.isEnabled = enabled
            if !collapsing { backButton?.alpha = enabled ? 1 : 0.35 }
        }
        if availability?.forward != canForward || busyChanged {
            let enabled = canForward && !busy
            forwardButton?.isEnabled = enabled
            if !collapsing { forwardButton?.alpha = enabled ? 1 : 0.35 }
        }
        availability = (canBack, canForward, capturing, pasting)
        syncHistoryMenuAvailability()
    }

    private func syncHistoryMenuAvailability() {
        let allowMenu = cameraPreview == nil && availability?.capturing != true && availability?.pasting != true
        backButton?.isContextMenuInteractionEnabled = allowMenu && (availability?.back == true)
        forwardButton?.isContextMenuInteractionEnabled = allowMenu && (availability?.forward == true)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        // The camera hold has its own gesture; the other buttons still drag.
        if gestureRecognizer is UIPanGestureRecognizer {
            if docked || stylePicker != nil || cameraHolding || cameraPreview != nil || clipboardHolding || clipboardPicker != nil { return false }
            if let cameraButton, let view = touch.view, view === cameraButton || view.isDescendant(of: cameraButton) { return false }
        }
        return true
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === panGesture, !docked, actionsScrollView.isScrollEnabled {
            let point = gestureRecognizer.location(in: actionsScrollView)
            if actionsScrollView.bounds.contains(point), let pan = gestureRecognizer as? UIPanGestureRecognizer {
                let velocity = pan.velocity(in: self)
                return abs(velocity.x) > abs(velocity.y) * 1.15
            }
        }
        return gestureRecognizer.view === self ? super.gestureRecognizerShouldBegin(gestureRecognizer) : true
    }

    @objc private func cameraHold(_ recognizer: UILongPressGestureRecognizer) {
        switch recognizer.state {
        case .began:
            guard stylePicker == nil, !cameraHolding, cameraPreview == nil, !clipboardHolding, clipboardPicker == nil,
                  availability?.capturing != true, availability?.pasting != true else { return }
            cameraHolding = true
            cameraOrigin = recognizer.location(in: self)
            cameraCancelAnchorY = cameraOrigin?.y
            cameraCancelIntent = CameraCancelIntent()
            cameraGesture = HoldZoomGesture(panelCenterY: Double(panel.center.y), height: Double(bounds.height),
                                            startY: Double(cameraOrigin?.y ?? panel.center.y))
            zoomMinimum = 1
            zoomMaximum = 1
            appliedZoom = 1
            requestedZoom = 1
            zoomReady = false
            cameraButton?.tintColor = .white
            guard cameraBegin() else {
                cameraHolding = false
                cameraGesture = nil
                cameraOrigin = nil
                cameraButton?.tintColor = .white
                return
            }
        case .changed:
            guard cameraHolding else { return }
            let point = recognizer.location(in: self)
            updateCameraCancelIntent(at: point)
            if cameraCancelIntent.armed {
                // Keep the preview live; only finger-up can commit cancellation.
                cameraGesture?.rebase(y: Double(point.y))
                return
            }
            guard zoomReady, var gesture = cameraGesture else { return }
            let factor = gesture.update(y: Double(point.y), minimum: Double(zoomMinimum), maximum: Double(zoomMaximum))
            cameraGesture = gesture
            if abs(factor - Double(requestedZoom)) >= 0.005 {
                requestedZoom = CGFloat(factor)
                cameraZoom(CGFloat(factor))
            }
        case .ended, .cancelled, .failed:
            guard cameraHolding else { return }
            let point = recognizer.location(in: self)
            if recognizer.state == .ended { updateCameraCancelIntent(at: point) }
            if !cameraCancelIntent.shouldCapture(released: recognizer.state == .ended) {
                cancelCameraFromControl()
            } else {
                cameraHolding = false
                cameraButton?.tintColor = .white
                cameraEnd(true)
            }
        default: break
        }
    }

    private func updateCameraCancelIntent(at point: CGPoint) {
        guard let origin = cameraOrigin else { return }
        let wasArmed = cameraCancelIntent.armed
        // Track vertical zoom travel before a sideways movement so cancellation
        // remains reachable even after zooming far from the starting position.
        if !wasArmed, abs(point.x - origin.x) < 24 { cameraCancelAnchorY = point.y }
        let overTarget = cameraCancelButton.map {
            $0.convert($0.bounds, to: self).insetBy(dx: -6, dy: -6).contains(point)
        } ?? false
        cameraCancelIntent.update(dx: Double(point.x - origin.x),
                                  dy: Double(point.y - (cameraCancelAnchorY ?? origin.y)),
                                  width: Double(bounds.width), overTarget: overTarget)
        guard wasArmed != cameraCancelIntent.armed else { return }
        if wasArmed {
            cameraCancelAnchorY = point.y
            cameraGesture?.rebase(y: Double(point.y))
        }
        triggerFeedback()
        updateCameraControls()
    }

    /// Bind only after the stopped session graph has been prepared. No sensor
    /// starts here; the layer is detached from the visible view until a hold.
    func prepareCameraPreviewLayer(session: AVCaptureSession) {
        guard cachedPreviewLayer?.session !== session else { return }
        cachedPreviewLayer?.removeFromSuperlayer()
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspect
        cachedPreviewLayer = layer
    }

    func hasPreparedCameraPreviewLayer(session: AVCaptureSession) -> Bool {
        cachedPreviewLayer?.session === session
    }

    func showCameraPreview(session: AVCaptureSession?, orientation: AVCaptureVideoOrientation, ready: Bool,
                           awaitingHardware: Bool = false) {
        if cameraPreview == nil {
            let preview = UIView()
            // For a real session, stay transparent until the first video frame renders so
            // there is no premature black flash before the live camera image paints in.
            preview.backgroundColor = (!awaitingHardware && (session == nil || ready)) ? .black : .clear
            preview.clipsToBounds = true
            // Intentionally block chat touches ONLY during camera preview.
            preview.isUserInteractionEnabled = true
            preview.isAccessibilityElement = false
            preview.accessibilityViewIsModal = true
            cameraViewport = bounds.size
            cameraSafeAreaInsets = safeAreaInsets
            cameraInterfaceOrientation = window?.windowScene?.interfaceOrientation
            preview.accessibilityIdentifier = "camera.preview"
            var config = UIButton.Configuration.filled()
            config.image = UIImage(systemName: "xmark")
            config.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0)
            config.baseBackgroundColor = UIColor(white: 0.15, alpha: 0.88)
            config.baseForegroundColor = .white
            config.cornerStyle = .capsule
            let cancel = UIButton(configuration: config)
            cancel.accessibilityIdentifier = "camera.cancel"
            cancel.accessibilityLabel = NSLocalizedString("Cancel camera", comment: "")
            cancel.addAction(UIAction { [weak self] _ in self?.cancelCameraFromControl() }, for: .touchUpInside)
            preview.addSubview(cancel)
            cameraCancelButton = cancel
            preview.accessibilityElements = [cancel]
            cameraPreview = preview
            insertSubview(preview, belowSubview: panel)
            if awaitingHardware || session != nil {
                let indicator = UIActivityIndicatorView(style: .large)
                indicator.color = .white
                indicator.backgroundColor = UIColor(white: 0.12, alpha: 0.82)
                indicator.layer.cornerRadius = 14
                indicator.isUserInteractionEnabled = false
                indicator.accessibilityElementsHidden = true
                indicator.hidesWhenStopped = true
                indicator.isHidden = true
                preview.addSubview(indicator)
                cameraLoadingIndicator = indicator
                // Keep a fast warm start visually clean; show progress only
                // if the sensor has not produced its preview promptly.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self, weak preview, weak indicator] in
                    guard let self, let preview, let indicator,
                          self.cameraPreview === preview, !self.cameraPreviewIsLive, !self.zoomReady else { return }
                    indicator.startAnimating()
                }
            }
            if !awaitingHardware && (session == nil || ready) {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                webView.layer.opacity = 0
                CATransaction.commit()
            }
            if UIAccessibility.isVoiceOverRunning {
                UIAccessibility.post(notification: .screenChanged, argument: cancel)
            }
        }
        if let session, let preview = cameraPreview {
            prepareCameraPreviewLayer(session: session)
            guard let layer = cachedPreviewLayer else { return }
            if layer.superlayer !== preview.layer {
                layer.removeFromSuperlayer()
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                layer.frame = preview.bounds
                preview.layer.insertSublayer(layer, at: 0)
                CATransaction.commit()
            }
            if let connection = layer.connection, connection.isVideoOrientationSupported,
               connection.videoOrientation != orientation {
                connection.videoOrientation = orientation
            }
            previewLayer = layer
            if previewLayerObservation == nil {
                previewLayerObservation = layer.observe(\.isPreviewing, options: [.initial, .new]) { [weak self] layer, _ in
                    let live = layer.isPreviewing
                    DispatchQueue.main.async { [weak self, weak layer] in
                        guard let self, let layer, self.previewLayer === layer else { return }
                        self.handlePreviewLiveState(live && layer.isPreviewing)
                    }
                }
            }
        }
        if ready || previewLayer?.isPreviewing == true {
            cameraLoadingIndicator?.stopAnimating()
            // Hide only the composited pixels, not the UIKit view itself:
            // changing view visibility can resign a focused editor or suspend
            // web media. Keep the live page and its responder state intact.
            cameraPreview?.backgroundColor = .black
            if webView.layer.opacity != 0 {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                webView.layer.opacity = 0
                CATransaction.commit()
            }
        }
        zoomReady = ready
        syncHistoryMenuAvailability()
        updateCameraAccessibilityActions(ready: ready)
        updateCameraControls()
        setNeedsLayout()
        layoutIfNeeded()
    }

    private func handlePreviewLiveState(_ live: Bool) {
        guard cameraPreview != nil else { return }
        if live {
            cameraLoadingIndicator?.stopAnimating()
            cameraPreview?.backgroundColor = .black
            if webView.layer.opacity != 0 {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                webView.layer.opacity = 0
                CATransaction.commit()
            }
        }
        cameraPreviewLiveChanged(live)
    }

    func releaseCameraPreviewCache() {
        previewLayerObservation?.invalidate()
        previewLayerObservation = nil
        previewLayer?.removeFromSuperlayer()
        previewLayer = nil
        cachedPreviewLayer?.removeFromSuperlayer()
        cachedPreviewLayer = nil
    }

    private func updateCameraAccessibilityActions(ready: Bool) {
        guard let preview = cameraPreview else { return }
        var actions = [
            UIAccessibilityCustomAction(name: NSLocalizedString("Cancel camera", comment: ""),
                                         target: self, selector: #selector(accessibilityCancelCamera(_:)))
        ]
        if ready {
            actions.insert(UIAccessibilityCustomAction(name: NSLocalizedString("Capture photo", comment: ""),
                                                       target: self, selector: #selector(accessibilityCapturePreview(_:))), at: 0)
            actions.append(UIAccessibilityCustomAction(name: NSLocalizedString("Zoom in", comment: ""),
                                                        target: self, selector: #selector(accessibilityZoomIn(_:))))
            actions.append(UIAccessibilityCustomAction(name: NSLocalizedString("Zoom out", comment: ""),
                                                        target: self, selector: #selector(accessibilityZoomOut(_:))))
        }
        preview.accessibilityCustomActions = actions
        cameraCancelButton?.accessibilityCustomActions = actions
    }

    private func updateCameraControls() {
        let armed = cameraCancelIntent.armed
        cameraButton?.tintColor = armed ? .systemRed : .white
        if let cancel = cameraCancelButton {
            if var config = cancel.configuration {
                let color = armed ? UIColor.systemRed : UIColor(white: 0.15, alpha: 0.88)
                if config.baseBackgroundColor != color {
                    config.baseBackgroundColor = color
                    cancel.configuration = config
                }
            }
            let targetTransform = (!UIAccessibility.isReduceMotionEnabled && armed)
                ? CGAffineTransform(scaleX: 1.12, y: 1.12)
                : .identity
            if cancel.transform != targetTransform {
                if UIAccessibility.isReduceMotionEnabled || window == nil {
                    cancel.transform = targetTransform
                } else {
                    UIView.animate(withDuration: 0.18, delay: 0,
                                   usingSpringWithDamping: MotionTokens.Spring.tactileDamping,
                                   initialSpringVelocity: 0.2,
                                   options: [.beginFromCurrentState, .allowUserInteraction]) {
                        cancel.transform = targetTransform
                    }
                }
            }
            cancel.accessibilityValue = armed ? NSLocalizedString("Release to cancel", comment: "") : nil
        }
    }

    @objc private func accessibilityOpenCameraPreview(_ action: UIAccessibilityCustomAction) -> Bool {
        beginAccessibleCameraPreview()
    }

    private func beginAccessibleCameraPreview() -> Bool {
        guard !cameraHolding, !clipboardHolding, cameraPreview == nil, clipboardPicker == nil,
              availability?.capturing != true, availability?.pasting != true else { return false }
        return cameraBegin()
    }

    @objc private func accessibilityCapturePreview(_ action: UIAccessibilityCustomAction) -> Bool {
        guard cameraPreview != nil, zoomReady, !cameraCancelIntent.armed else { return false }
        cameraEnd(true)
        return true
    }

    private func cancelCameraFromControl() {
        guard cameraPreview != nil || cameraHolding else { return }
        cameraHolding = false
        triggerFeedback()
        cameraButton?.tintColor = .white
        cameraEnd(false)
    }

    @objc private func accessibilityCancelCamera(_ action: UIAccessibilityCustomAction) -> Bool {
        guard cameraPreview != nil else { return false }
        cancelCameraFromControl()
        return true
    }

    @objc private func accessibilityZoomIn(_ action: UIAccessibilityCustomAction) -> Bool {
        guard cameraPreview != nil, zoomReady, requestedZoom < zoomMaximum else { return false }
        requestedZoom = min(zoomMaximum, requestedZoom * 1.25)
        cameraZoom(requestedZoom)
        return true
    }

    @objc private func accessibilityZoomOut(_ action: UIAccessibilityCustomAction) -> Bool {
        guard cameraPreview != nil, zoomReady, requestedZoom > zoomMinimum else { return false }
        requestedZoom = max(zoomMinimum, requestedZoom / 1.25)
        cameraZoom(requestedZoom)
        return true
    }

    func setCameraZoomRange(_ range: ClosedRange<CGFloat>) {
        zoomMinimum = range.lowerBound.isFinite ? max(0.01, range.lowerBound) : 1
        zoomMaximum = range.upperBound.isFinite ? max(zoomMinimum, range.upperBound) : 1
        requestedZoom = min(zoomMaximum, max(zoomMinimum, 1))
        showAppliedZoom(requestedZoom)
    }

    func showAppliedZoom(_ factor: CGFloat, lens: String? = nil) {
        guard cameraPreview != nil, factor.isFinite else { return }
        appliedZoom = max(zoomMinimum, min(zoomMaximum, factor))
        // The virtual camera's primary constituent changes asynchronously.
        // No per-frame label, layout invalidation or haptic on lens changes.
        if UIAccessibility.isVoiceOverRunning {
            let value = String(format: "%.1f×", Double(appliedZoom))
            cameraCancelButton?.accessibilityHint = lens.map { value + " · " + NSLocalizedString($0, comment: "") } ?? value
        }
        // Keep requestedZoom as the gesture's target; a delayed callback
        // must not overwrite a newer finger position.
    }

    func hideCameraPreview() {
        guard cameraPreview != nil || cameraHolding || cameraViewport != nil || cameraGesture != nil else { return }
        let wasReady = zoomReady
        cameraHolding = false
        cameraGesture = nil
        cameraOrigin = nil
        cameraCancelAnchorY = nil
        cameraCancelIntent = CameraCancelIntent()
        zoomReady = false
        cameraCancelButton?.removeFromSuperview()
        cameraCancelButton = nil
        cameraLoadingIndicator?.stopAnimating()
        cameraLoadingIndicator?.removeFromSuperview()
        cameraLoadingIndicator = nil
        previewLayerObservation?.invalidate()
        previewLayerObservation = nil
        previewLayer?.removeFromSuperlayer()
        previewLayer = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        webView.layer.opacity = 1
        CATransaction.commit()
        let preview = cameraPreview
        preview?.accessibilityElements = []
        preview?.accessibilityElementsHidden = true
        preview?.accessibilityViewIsModal = false
        cameraPreview = nil
        cameraViewport = nil
        cameraSafeAreaInsets = nil
        cameraInterfaceOrientation = nil
        cameraButton?.tintColor = .white
        syncHistoryMenuAvailability()
        if let preview {
            preview.isUserInteractionEnabled = false
            if wasReady && window != nil && !UIAccessibility.isReduceMotionEnabled {
                let animator = MotionTokens.UIKitMotion.easeOutAnimator(duration: MotionTokens.Duration.exitFast) {
                    preview.alpha = 0
                }
                animator.addCompletion { _ in preview.removeFromSuperview() }
                animator.startAnimation()
            } else {
                preview.removeFromSuperview()
            }
        }
        cameraButton?.accessibilityValue = nil
        if UIAccessibility.isVoiceOverRunning, let cameraButton {
            UIAccessibility.post(notification: .layoutChanged, argument: cameraButton)
        }
    }

    // One continuous touch: press to open, slide into a row, release to paste.
    // The original button's touch-up is cancelled by the long press recognizer.
    @objc private func responseListHold(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began else { return }
        _ = accessibilityResponseList(nil)
    }

    @objc private func accessibilityResponseList(_ action: UIAccessibilityCustomAction?) -> Bool {
        guard stylePicker == nil, dragOrigin == nil, !cameraHolding, cameraPreview == nil,
              !clipboardHolding, clipboardPicker == nil,
              availability?.capturing != true, availability?.pasting != true else { return false }
        triggerFeedback()
        openResponseList()
        return true
    }

    @objc private func clipboardHold(_ recognizer: UILongPressGestureRecognizer) {
        switch recognizer.state {
        case .began:
            guard stylePicker == nil, !cameraHolding, cameraPreview == nil, !clipboardHolding, availability?.capturing != true, availability?.pasting != true else { return }
            clipboardHolding = true
            clipboardFinger = recognizer.location(in: self)
            clipboardFingerOrigin = clipboardFinger
            guard clipboardBegin() else { hideClipboardPicker(); return }
        case .changed:
            guard clipboardHolding else { return }
            clipboardFinger = recognizer.location(in: self)
            updateClipboardSelection()
        case .ended, .cancelled, .failed:
            guard clipboardHolding else { return }
            clipboardFinger = recognizer.location(in: self)
            updateClipboardSelection()
            let selection = recognizer.state == .ended ? clipboardSelected : nil
            hideClipboardPicker()
            clipboardEnd(selection)
        default: break
        }
    }

    @objc private func openClipboardPickerForAccessibility(_ action: UIAccessibilityCustomAction) -> Bool {
        guard stylePicker == nil, !cameraHolding, cameraPreview == nil, !clipboardHolding,
              clipboardPicker == nil, availability?.capturing != true, availability?.pasting != true else { return false }
        clipboardHolding = true
        clipboardFinger = nil
        clipboardFingerOrigin = nil
        guard clipboardBegin() else {
            hideClipboardPicker()
            return false
        }
        return true
    }

    @objc private func accessibilityCancelClipboardPicker(_ action: UIAccessibilityCustomAction) -> Bool {
        guard clipboardHolding, clipboardPicker != nil else { return false }
        hideClipboardPicker()
        clipboardEnd(nil)
        return true
    }

    private func commitClipboardSelection(_ index: Int) {
        guard clipboardHolding, clipboardRows.indices.contains(index) else { return }
        triggerFeedback()
        hideClipboardPicker()
        clipboardEnd(index)
    }

    func showClipboardPicker(_ choices: [ClipboardPayload.Choice]) {
        guard clipboardHolding else { return }
        resetPanelDragLift(animated: false)
        layoutIfNeeded()
        let rowHeight = clipboardRowHeight
        let headerFont = UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: traitCollection)
        let preferredHeaderHeight = max(40, ceil(headerFont.lineHeight * 2 + 8))
        let headerHeight = min(preferredHeaderHeight, max(32, bounds.height - 60))
        let anchorView = pasteButton ?? panel
        let anchor = anchorView.convert(anchorView.bounds, to: self)
        let preferredContentHeight: CGFloat = choices.isEmpty
            ? headerHeight + 8
            : headerHeight + 4 + CGFloat(choices.count) * rowHeight
        let pickerFrame: CGRect
        if docked {
            let popup = ToolbarPopupLayout(
                viewWidth: Double(bounds.width), viewHeight: Double(bounds.height),
                panelMinX: Double(panel.frame.minX), panelMinY: Double(panel.frame.minY),
                panelMaxX: Double(panel.frame.maxX), panelMaxY: Double(panel.frame.maxY),
                anchorX: Double(anchor.midX), anchorY: Double(anchor.midY),
                preferredWidth: 260, preferredHeight: Double(preferredContentHeight),
                docked: true,
                safeAreaTop: Double(safeAreaInsets.top), safeAreaBottom: Double(safeAreaInsets.bottom),
                safeAreaLeft: Double(safeAreaInsets.left), safeAreaRight: Double(safeAreaInsets.right)
            )
            if choices.isEmpty {
                let compactHeight = min(CGFloat(popup.height), preferredContentHeight)
                let adjustedY: CGFloat
                if CGFloat(popup.y + popup.height) <= panel.frame.minY + 0.5 {
                    adjustedY = CGFloat(popup.y + popup.height) - compactHeight
                } else if CGFloat(popup.y) >= panel.frame.maxY - 0.5 {
                    adjustedY = CGFloat(popup.y)
                } else {
                    adjustedY = CGFloat(popup.y) + (CGFloat(popup.height) - compactHeight) / 2
                }
                pickerFrame = CGRect(x: CGFloat(popup.x), y: adjustedY, width: CGFloat(popup.width), height: compactHeight)
            } else {
                pickerFrame = CGRect(x: popup.x, y: popup.y, width: popup.width, height: popup.height)
            }
        } else {
            let layout = ClipboardPickerLayout(viewWidth: Double(bounds.width), viewHeight: Double(bounds.height),
                panelMinX: Double(panel.frame.minX), panelMaxX: Double(panel.frame.maxX),
                anchorY: Double(anchor.midY), count: choices.count,
                rowHeight: Double(rowHeight), headerHeight: Double(headerHeight),
                safeAreaTop: Double(safeAreaInsets.top), safeAreaBottom: Double(safeAreaInsets.bottom),
                safeAreaLeft: Double(safeAreaInsets.left), safeAreaRight: Double(safeAreaInsets.right))
            if choices.isEmpty {
                let compactHeight = min(CGFloat(layout.height), preferredContentHeight)
                let minY = safeAreaInsets.top + 8
                let maxY = max(minY, bounds.height - safeAreaInsets.bottom - 8 - compactHeight)
                let adjustedY = max(minY, min(maxY, anchor.midY - compactHeight / 2))
                pickerFrame = CGRect(x: CGFloat(layout.x), y: adjustedY, width: CGFloat(layout.width), height: compactHeight)
            } else {
                pickerFrame = CGRect(x: layout.x, y: layout.y, width: layout.width, height: layout.height)
            }
        }
        let minHeight: CGFloat = choices.isEmpty ? max(40, headerHeight) : 70
        guard pickerFrame.width >= 70, pickerFrame.height >= minHeight else { hideClipboardPicker(); clipboardEnd(nil); return }
        let picker = UIVisualEffectView(effect: UIAccessibility.isReduceTransparencyEnabled ? nil : UIBlurEffect(style: .systemMaterialDark))
        if UIAccessibility.isReduceTransparencyEnabled {
            picker.backgroundColor = UIColor(white: 0.14, alpha: 1)
        }
        picker.frame = pickerFrame
        picker.layer.cornerRadius = 14
        picker.layer.cornerCurve = .continuous
        let borderAlpha: CGFloat = (UIAccessibility.isDarkerSystemColorsEnabled || traitCollection.accessibilityContrast == .high) ? 0.48 : 0.20
        picker.layer.borderColor = UIColor.white.withAlphaComponent(borderAlpha).cgColor
        picker.layer.borderWidth = hairline
        picker.clipsToBounds = true
        picker.accessibilityIdentifier = "clipboard.picker"
        picker.accessibilityViewIsModal = true
        let headerY: CGFloat = choices.isEmpty ? min(4, max(0, (pickerFrame.height - headerHeight) / 2)) : 0
        let header = UILabel(frame: CGRect(x: 12, y: headerY, width: picker.bounds.width-24, height: headerHeight))
        header.font = headerFont
        header.adjustsFontForContentSizeCategory = true
        header.numberOfLines = 2
        header.lineBreakMode = .byTruncatingTail
        header.textColor = .secondaryLabel
        header.text = choices.isEmpty ? NSLocalizedString("Clipboard is empty or paste access was denied.", comment: "") :
            "\(NSLocalizedString("Clipboard", comment: "")) · \(choices.count)"
        header.adjustsFontSizeToFitWidth = false
        header.accessibilityIdentifier = "clipboard.header"
        header.isAccessibilityElement = true
        header.accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: NSLocalizedString("Cancel clipboard selection", comment: ""),
                                         target: self, selector: #selector(accessibilityCancelClipboardPicker(_:)))
        ]
        picker.contentView.addSubview(header)
        let scroll = UIScrollView(frame: CGRect(x: 4, y: headerHeight, width: picker.bounds.width-8, height: max(0, picker.bounds.height-headerHeight-4)))
        scroll.contentSize = CGSize(width: scroll.bounds.width, height: CGFloat(choices.count)*rowHeight)
        scroll.showsVerticalScrollIndicator = !choices.isEmpty
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.bounces = false
        picker.contentView.addSubview(scroll)
        for (index, choice) in choices.enumerated() {
            let row = UIButton(type: .system)
            row.frame = CGRect(x: 0, y: CGFloat(index)*rowHeight, width: scroll.bounds.width, height: rowHeight-2)
            row.layer.cornerRadius = 9
            row.layer.cornerCurve = .continuous
            row.accessibilityIdentifier = "clipboard.item.\(index)"
            row.configuration = clipboardConfiguration(choice)
            row.accessibilityLabel = "\(choice.title), \(choice.subtitle)"
            row.accessibilityHint = NSLocalizedString("Pastes only this clipboard item", comment: "")
            row.addAction(UIAction { [weak self] _ in self?.commitClipboardSelection(index) }, for: .touchUpInside)
            scroll.addSubview(row)
            clipboardRows.append(row)
        }
        clipboardPicker = picker
        clipboardScroll = scroll
        clipboardViewport = bounds.size
        clipboardSafeAreaInsets = safeAreaInsets
        addSubview(picker)
        animatePresentation(picker, slot: .clipboard, from: CGPoint(x: anchor.midX, y: anchor.midY))
        let link = CADisplayLink(target: self, selector: #selector(scrollClipboardIfNeeded))
        link.isPaused = true
        link.add(to: .main, forMode: .common)
        clipboardScrollLink = link
        triggerFeedback()
        updateClipboardSelection()
        if UIAccessibility.isVoiceOverRunning {
            UIAccessibility.post(notification: .screenChanged, argument: header)
        }
    }

    private func clipboardConfiguration(_ choice: ClipboardPayload.Choice) -> UIButton.Configuration {
        var config = UIButton.Configuration.plain()
        let titleFont = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: traitCollection)
        let subtitleFont = UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: traitCollection)
        config.title = choice.title
        config.subtitle = choice.subtitle
        config.image = choice.thumbnail?.withRenderingMode(.alwaysOriginal) ?? UIImage(systemName: choice.symbol)
        config.imagePadding = 9
        config.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 9, bottom: 4, trailing: 8)
        config.titleAlignment = .leading
        config.baseForegroundColor = .white
        config.titleLineBreakMode = .byTruncatingTail
        config.subtitleLineBreakMode = .byTruncatingTail
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { value in
            var result = value; result.font = titleFont; return result
        }
        config.subtitleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { value in
            var result = value; result.font = subtitleFont; result.foregroundColor = .secondaryLabel; return result
        }
        return config
    }

    func updateClipboardChoice(_ index: Int, choice: ClipboardPayload.Choice) {
        guard clipboardRows.indices.contains(index) else { return }
        clipboardRows[index].configuration = clipboardConfiguration(choice)
        clipboardRows[index].accessibilityLabel = "\(choice.title), \(choice.subtitle)"
    }

    private func updateClipboardSelection() {
        guard let scroll = clipboardScroll, let finger = clipboardFinger else { return }
        let point = convert(finger, to: scroll)
        // If a constrained popup must overlap the anchor, a stationary
        // long press must never select an item by accident.
        let moved = clipboardFingerOrigin.map { hypot(finger.x - $0.x, finger.y - $0.y) >= 12 } ?? true
        let inside = moved && scroll.bounds.contains(point)
        let index = inside ? Int(floor(point.y / clipboardRowHeight)) : -1
        let selected = clipboardRows.indices.contains(index) ? index : nil
        if clipboardSelected != selected {
            let old = clipboardSelected
            clipboardSelected = selected
            UIView.animate(withDuration: MotionTokens.Duration.microHighlight, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) {
                if let old, self.clipboardRows.indices.contains(old) { self.clipboardRows[old].backgroundColor = .clear }
                if let selected, self.clipboardRows.indices.contains(selected) {
                    self.clipboardRows[selected].backgroundColor = UIColor.systemBlue.withAlphaComponent(0.52)
                }
            }
            if selected != nil {
                triggerFeedback()
                if hapticsEnabled { feedback.prepare() }
            }
        }
        let edge = point.y-scroll.bounds.minY
        clipboardScrollLink?.isPaused = !inside || scroll.contentSize.height <= scroll.bounds.height ||
            (edge >= 26 && edge <= scroll.bounds.height-26)
    }

    @objc private func scrollClipboardIfNeeded() {
        guard let scroll = clipboardScroll, let finger = clipboardFinger else { return }
        let local = convert(finger, to: scroll)
        guard scroll.bounds.contains(local) else { clipboardScrollLink?.isPaused = true; return }
        let edge = local.y-scroll.bounds.minY
        let distance = edge < 26 ? edge - 26 : (edge > scroll.bounds.height - 26 ? edge - (scroll.bounds.height - 26) : 0)
        // Scale by elapsed frame duration, so 120 Hz does not scroll twice as fast.
        let dt = CGFloat(clipboardScrollLink?.targetTimestamp ?? 0) - CGFloat(clipboardScrollLink?.timestamp ?? 0)
        let delta = distance / 26 * 300 * min(1.0 / 30.0, max(1.0 / 120.0, dt))
        let y = max(0, min(scroll.contentSize.height-scroll.bounds.height, scroll.contentOffset.y+delta))
        if y != scroll.contentOffset.y { scroll.contentOffset.y = y; updateClipboardSelection() }
        else { clipboardScrollLink?.isPaused = true }
    }

    func hideClipboardPicker() {
        guard clipboardPicker != nil || clipboardHolding || clipboardScrollLink != nil || !clipboardRows.isEmpty else { return }
        clipboardHolding = false
        clipboardScrollLink?.invalidate()
        clipboardScrollLink = nil
        let picker = clipboardPicker
        picker?.accessibilityElementsHidden = true
        picker?.accessibilityViewIsModal = false
        clipboardPicker = nil
        clipboardScroll = nil
        clipboardRows.removeAll()
        clipboardSelected = nil
        clipboardFinger = nil
        clipboardFingerOrigin = nil
        clipboardViewport = nil
        clipboardSafeAreaInsets = nil
        if let picker {
            picker.isUserInteractionEnabled = false
            let anchorView = pasteButton ?? panel
            let anchor = anchorView.convert(anchorView.bounds, to: self)
            animateDismissal(picker, slot: .clipboard, to: CGPoint(x: anchor.midX, y: anchor.midY)) {
                picker.removeFromSuperview()
            }
        }
        if UIAccessibility.isVoiceOverRunning, let pasteButton {
            UIAccessibility.post(notification: .layoutChanged, argument: pasteButton)
        }
    }

    private var dockLayout: DockedToolbarLayout {
        DockedToolbarLayout(width: Double(bounds.width), height: Double(bounds.height),
                            safeTop: Double(safeAreaInsets.top), safeBottom: Double(safeAreaInsets.bottom),
                            safeLeft: Double(safeAreaInsets.left), safeRight: Double(safeAreaInsets.right),
                            composerX: composerX, composerWidth: composerWidth,
                            trailingSpace: composerSpacing.trailingSpace,
                            controlCount: actionButtons.count + 1,
                            composerGap: dockedComposerGap)
    }

    func resetComposerGeometry() {
        composerX = nil
        composerWidth = nil
        composerSpacing = DockedComposerSpacing()
        if docked {
            if bounds.width > 0, bounds.height > 0 {
                composerSpacing.updateViewport(bounds.inset(by: safeAreaInsets))
            }
            setNeedsLayout()
        }
    }

    func syncDockGeometry() {
        webView.evaluateJavaScript("window.__nativeDockGeometry?.(\(docked ? "true" : "false"))", completionHandler: nil)
    }

    func receiveComposerGeometry(x: Double, width: Double, viewportWidth: Double,
                                 viewportHeight: Double, trailingSpace: Double) {
        guard docked, !composerHidden, lastViewportSize == bounds.size,
              viewportWidth > 0, viewportHeight > 0, width > 0, x >= -1,
              x + width <= viewportWidth + 1,
              [x, width, viewportWidth, viewportHeight, trailingSpace].allSatisfy({ $0.isFinite }) else { return }
        let scale = Double(webView.bounds.width) / viewportWidth
        let expectedScale = max(0.5, Double(webView.pageZoom))
        // Reject stale samples from rotation, keyboard transitions or pinch zoom.
        guard abs(scale - expectedScale) < max(0.03, 0.03 * expectedScale),
              abs(viewportHeight * scale - Double(webView.bounds.height)) < max(4, 4 * expectedScale) else { return }
        let newX = x * scale, newWidth = width * scale
        let horizontalChanged = abs((composerX ?? -100) - newX) >= 0.75 ||
            abs((composerWidth ?? -100) - newWidth) >= 0.75
        if horizontalChanged {
            composerX = newX
            composerWidth = newWidth
        }
        let scaledTrailingSpace = trailingSpace * scale
        let reserveChanged = trailingSpace >= 0 &&
            (trailingSpace <= DockedToolbarLayout.maxTrailingSpace ||
             scaledTrailingSpace <= DockedToolbarLayout.maxTrailingSpace) &&
            composerSpacing.record(min(DockedToolbarLayout.maxTrailingSpace, scaledTrailingSpace))
        if horizontalChanged || reserveChanged { setNeedsLayout() }
    }

    private var panelHeight: CGFloat {
        if docked { return CGFloat(dockLayout.panelHeight) }
        guard expanded else { return min(44, bounds.height) }
        // Give each visible button >= 46 pt vertical height where the safe viewport permits.
        let preferred = CGFloat(actionButtons.count + 1) * 46 + 8
        let usableHeight = bounds.height - safeAreaInsets.top - safeAreaInsets.bottom - margin * 2
        return min(preferred, max(44, usableHeight))
    }

    private var geometry: FloatingToolbarLayout {
        FloatingToolbarLayout(width: Double(bounds.width), height: Double(bounds.height),
                              panelWidth: Double(panelWidth), panelHeight: Double(panelHeight),
                              margin: Double(margin),
                              safeAreaTop: Double(safeAreaInsets.top), safeAreaBottom: Double(safeAreaInsets.bottom),
                              safeAreaLeft: Double(safeAreaInsets.left), safeAreaRight: Double(safeAreaInsets.right))
    }

    private func applyWebViewFrame() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let webHeight = DockedToolbarLayout.webHeight(docked: docked, viewportHeight: Double(bounds.height), dock: dockLayout)
        let webFrame = CGRect(x: 0, y: 0, width: bounds.width, height: CGFloat(webHeight))
        if webView.frame != webFrame { webView.frame = webFrame }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }
        let viewportChanged = (lastViewportSize != nil && lastViewportSize != bounds.size) ||
            (lastSafeAreaInsets != nil && lastSafeAreaInsets != safeAreaInsets)
        if viewportChanged {
            if lastViewportSize?.width != bounds.width ||
                lastSafeAreaInsets?.left != safeAreaInsets.left ||
                lastSafeAreaInsets?.right != safeAreaInsets.right {
                composerX = nil
                composerWidth = nil
            }
        }
        lastViewportSize = bounds.size
        lastSafeAreaInsets = safeAreaInsets
        if docked { composerSpacing.updateViewport(bounds.inset(by: safeAreaInsets)) }
        if viewportChanged, dragOrigin != nil {
            dragOrigin = nil
            dragTranslation = .zero
            dragStartedAt = nil
            resetPanelDragLift(animated: false)
            panGesture?.isEnabled = false
            panGesture?.isEnabled = !docked
        }
        if viewportChanged { hideStylePicker() }
        applyWebViewFrame()
        if let viewport = cameraViewport,
           viewport != bounds.size ||
            cameraSafeAreaInsets != safeAreaInsets ||
            cameraInterfaceOrientation != window?.windowScene?.interfaceOrientation {
            cameraHolding = false
            cameraEnd(false)
        }
        if let viewport = clipboardViewport,
           viewport != bounds.size || clipboardSafeAreaInsets != safeAreaInsets {
            hideClipboardPicker()
            clipboardEnd(nil)
        }
        let displayScale = traitCollection.displayScale
        let size = CGSize(width: docked ? CGFloat(dockLayout.panelWidth) : panelWidth, height: panelHeight)
        if laidOutPanelSize != size || laidOutExpanded != expanded || laidOutDocked != docked || laidOutActionCount != actionButtons.count || laidOutDisplayScale != displayScale {
            panel.bounds = CGRect(origin: .zero, size: size)
            panel.layer.cornerRadius = docked ? min(24, panelHeight / 2) : panelWidth / 2
            applyPanelAppearance()
            panel.layoutIfNeeded()
            let total = max(1, actionButtons.count + 1)
            if docked {
                if actionButtons.isEmpty {
                    actionsScrollView.frame = .zero
                    actionsScrollView.contentSize = .zero
                    actionsScrollView.isScrollEnabled = false
                    divider.frame = .zero
                    toggleButton.frame = CGRect(origin: .zero, size: size)
                } else {
                    let naturalSlot = size.width / CGFloat(total)
                    let overflows = naturalSlot < 44
                    let toggleWidth = overflows ? min(46, size.width) : naturalSlot
                    let scrollWidth = max(0, size.width - toggleWidth)
                    let contentWidth = overflows ? CGFloat(actionButtons.count) * 44 : scrollWidth
                    actionsScrollView.frame = CGRect(x: 0, y: 0, width: scrollWidth, height: size.height)
                    actionsScrollView.contentSize = CGSize(width: contentWidth, height: size.height)
                    actionsScrollView.isScrollEnabled = contentWidth > scrollWidth + 0.5
                    let maxOffsetX = max(0, contentWidth - scrollWidth)
                    let clampedX = actionsScrollView.isScrollEnabled ? min(maxOffsetX, max(0, actionsScrollView.contentOffset.x)) : 0
                    if actionsScrollView.contentOffset.x != clampedX || actionsScrollView.contentOffset.y != 0 {
                        actionsScrollView.contentOffset = CGPoint(x: clampedX, y: 0)
                    }
                    stack.frame = CGRect(x: 0, y: 0, width: contentWidth, height: size.height)
                    stack.layoutIfNeeded()
                    divider.frame = CGRect(x: scrollWidth, y: 10, width: hairline, height: max(0, size.height - 20))
                    toggleButton.frame = CGRect(x: scrollWidth, y: 0, width: toggleWidth, height: size.height)
                }
            } else if !expanded || actionButtons.isEmpty {
                actionsScrollView.frame = CGRect(x: 0, y: 0, width: size.width, height: 0)
                actionsScrollView.contentSize = .zero
                actionsScrollView.isScrollEnabled = false
                if actionsScrollView.contentOffset != .zero { actionsScrollView.contentOffset = .zero }
                divider.frame = CGRect(x: 10, y: 0, width: max(0, size.width - 20), height: hairline)
                toggleButton.frame = CGRect(origin: .zero, size: size)
            } else {
                let metrics = floatingExpandedMetrics(for: size)
                actionsScrollView.frame = CGRect(x: 0, y: metrics.insetY, width: size.width, height: metrics.scrollHeight)
                actionsScrollView.contentSize = CGSize(width: size.width, height: metrics.contentHeight)
                actionsScrollView.isScrollEnabled = metrics.contentHeight > metrics.scrollHeight + 0.5
                let maxOffsetY = max(0, metrics.contentHeight - metrics.scrollHeight)
                let clampedY = actionsScrollView.isScrollEnabled ? min(maxOffsetY, max(0, actionsScrollView.contentOffset.y)) : 0
                if actionsScrollView.contentOffset.x != 0 || actionsScrollView.contentOffset.y != clampedY {
                    actionsScrollView.contentOffset = CGPoint(x: 0, y: clampedY)
                }
                stack.frame = CGRect(x: 0, y: 0, width: size.width, height: metrics.contentHeight)
                stack.layoutIfNeeded()
                divider.frame = CGRect(x: 10, y: metrics.insetY + metrics.scrollHeight, width: max(0, size.width - 20), height: hairline)
                toggleButton.frame = CGRect(x: 0, y: metrics.insetY + metrics.scrollHeight, width: size.width, height: metrics.toggleHeight)
            }
            laidOutPanelSize = size
            laidOutExpanded = expanded
            laidOutDocked = docked
            laidOutActionCount = actionButtons.count
            laidOutDisplayScale = displayScale
            updateActionsScrollFade()
        }
        updatePanelPosition()
        if let preview = cameraPreview {
            preview.frame = bounds
            cameraLoadingIndicator?.frame = CGRect(x: preview.bounds.midX - 30, y: preview.bounds.midY - 30, width: 60, height: 60)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            previewLayer?.frame = preview.bounds
            CATransaction.commit()
            let fallbackAnchor = cameraButton ?? panel
            let origin = cameraOrigin ?? fallbackAnchor.convert(CGPoint(x: fallbackAnchor.bounds.midX, y: fallbackAnchor.bounds.midY), to: self)
            let cancelWidth: CGFloat = 44
            let side: CGFloat = origin.x >= bounds.midX ? -1 : 1
            let x = min(bounds.width - safeAreaInsets.right - cancelWidth - 8,
                        max(safeAreaInsets.left + 8, origin.x + side * (cancelWidth / 2 + 56) - cancelWidth / 2))
            let desiredY = docked ? panel.frame.minY - 56 : origin.y - 24
            let y = min(bounds.height - safeAreaInsets.bottom - 48, max(safeAreaInsets.top + 8, desiredY))
            cameraCancelButton?.frame = CGRect(x: x, y: y, width: cancelWidth, height: 44)
        }
    }

    private func floatingExpandedMetrics(for size: CGSize) -> (insetY: CGFloat, toggleHeight: CGFloat, scrollHeight: CGFloat, contentHeight: CGFloat) {
        let total = max(1, actionButtons.count + 1)
        let insetY: CGFloat = 4
        let innerHeight = max(0, size.height - insetY * 2)
        let naturalSlot = innerHeight / CGFloat(total)
        let overflows = naturalSlot < 44
        let toggleHeight = overflows ? min(46, innerHeight) : naturalSlot
        let scrollHeight = max(0, innerHeight - toggleHeight)
        let contentHeight = overflows ? CGFloat(actionButtons.count) * 44 : scrollHeight
        return (insetY, toggleHeight, scrollHeight, contentHeight)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if scrollView === actionsScrollView {
            updateActionsScrollFade()
        }
    }

    private func updateActionsScrollFade() {
        guard actionsScrollView.isScrollEnabled,
              actionsScrollView.bounds.width > 0, actionsScrollView.bounds.height > 0 else {
            if actionsScrollView.layer.mask != nil {
                actionsScrollView.layer.mask = nil
            }
            actionsScrollMask = nil
            lastActionsScrollFadeState = nil
            return
        }
        let fadeLeading: Bool
        let fadeTrailing: Bool
        let edge: Double
        if docked {
            let maxOffset = max(0, actionsScrollView.contentSize.width - actionsScrollView.bounds.width)
            fadeLeading = actionsScrollView.contentOffset.x > 2
            fadeTrailing = actionsScrollView.contentOffset.x < maxOffset - 2
            edge = min(0.18, Double(14 / max(1, actionsScrollView.bounds.width)))
        } else {
            let maxOffset = max(0, actionsScrollView.contentSize.height - actionsScrollView.bounds.height)
            fadeLeading = actionsScrollView.contentOffset.y > 2
            fadeTrailing = actionsScrollView.contentOffset.y < maxOffset - 2
            edge = min(0.18, Double(14 / max(1, actionsScrollView.bounds.height)))
        }
        guard fadeLeading || fadeTrailing else {
            if actionsScrollView.layer.mask != nil {
                actionsScrollView.layer.mask = nil
            }
            lastActionsScrollFadeState = nil
            return
        }
        let mask = actionsScrollMask ?? {
            let layer = CAGradientLayer()
            actionsScrollMask = layer
            return layer
        }()
        let nextState = (fadeLeading: fadeLeading, fadeTrailing: fadeTrailing, size: actionsScrollView.bounds.size, docked: docked)
        let styleMatches = lastActionsScrollFadeState.map {
            $0.fadeLeading == nextState.fadeLeading &&
            $0.fadeTrailing == nextState.fadeTrailing &&
            $0.size == nextState.size &&
            $0.docked == nextState.docked
        } ?? false
        let frameMatches = mask.frame == actionsScrollView.bounds
        if styleMatches && frameMatches && actionsScrollView.layer.mask === mask {
            return
        }
        let opaque = UIColor.black.cgColor
        let clear = UIColor.clear.cgColor
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if !frameMatches {
            mask.frame = actionsScrollView.bounds
        }
        if !styleMatches {
            mask.startPoint = docked ? CGPoint(x: 0, y: 0.5) : CGPoint(x: 0.5, y: 0)
            mask.endPoint = docked ? CGPoint(x: 1, y: 0.5) : CGPoint(x: 0.5, y: 1)
            mask.colors = [fadeLeading ? clear : opaque, opaque, opaque, fadeTrailing ? clear : opaque]
            mask.locations = [0, NSNumber(value: edge), NSNumber(value: 1 - edge), 1]
            lastActionsScrollFadeState = nextState
        }
        if actionsScrollView.layer.mask !== mask {
            actionsScrollView.layer.mask = mask
        }
        CATransaction.commit()
    }

    private func updatePanelPosition() {
        if docked {
            let layout = dockLayout
            let center = CGPoint(x: CGFloat(layout.panelX + layout.panelWidth / 2),
                                 y: CGFloat(layout.panelTop + layout.panelHeight / 2))
            if panel.center != center { panel.center = center }
            return
        }
        let layout = geometry
        let origin = layout.position(x: storedX, y: storedY)
        let point: (x: Double, y: Double)
        if let start = dragOrigin {
            point = layout.rubberbanded(x: Double(start.x + dragTranslation.x),
                                        y: Double(start.y + dragTranslation.y))
        } else {
            point = origin
        }
        let center = CGPoint(x: CGFloat(point.x), y: CGFloat(point.y))
        if panel.center != center { panel.center = center }
    }

    // The only frontmost view is the actual capsule, not a screen-sized overlay.
    // Outside it, dispatch directly to WebKit. Gestures live on the panel only.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden, alpha > 0.01, isUserInteractionEnabled,
              bounds.contains(point) else { return nil }
        if let timestamp = dismissingTouchTimestamp,
           let event, event.type == .touches, event.timestamp == timestamp {
            return self
        }
        if let picker = stylePicker {
            let local = convert(point, to: picker)
            if picker.bounds.contains(local) { return picker.hitTest(local, with: event) ?? picker }
            return self
        }
        if let picker = clipboardPicker {
            let local = convert(point, to: picker)
            if picker.bounds.contains(local) {
                return picker.hitTest(local, with: event) ?? picker
            }
            return self
        }
        if !panel.isHidden,
           MotionTokens.Geometry.point(point, inRoundedRect: panel.frame, cornerRadius: panel.layer.cornerRadius) {
            let local = convert(point, to: panel)
            if let hit = panel.hitTest(local, with: event) { return hit }
        }
        if let preview = cameraPreview { return preview.hitTest(convert(point, to: preview), with: event) ?? preview }
        return webView.hitTest(convert(point, to: webView), with: event)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        guard let touch = touches.first else { return }
        let touchTimestamp = event?.timestamp ?? touch.timestamp
        if dismissingTouchTimestamp != touchTimestamp {
            dismissingTouchTimestamp = nil
        }
        if let picker = stylePicker {
            let local = touch.location(in: picker)
            if !picker.bounds.contains(local) {
                dismissingTouchTimestamp = touchTimestamp
                hideStylePicker()
            }
        } else if let picker = clipboardPicker {
            let local = touch.location(in: picker)
            if !picker.bounds.contains(local) {
                dismissingTouchTimestamp = touchTimestamp
                hideClipboardPicker()
                clipboardEnd(nil)
            }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        if let timestamp = dismissingTouchTimestamp,
           event?.timestamp == timestamp || touches.contains(where: { $0.timestamp == timestamp }) {
            dismissingTouchTimestamp = nil
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        if let timestamp = dismissingTouchTimestamp,
           event?.timestamp == timestamp || touches.contains(where: { $0.timestamp == timestamp }) {
            dismissingTouchTimestamp = nil
        }
    }

    private func refreshExpandedState(animatedIcons: Bool = false) {
        stack.axis = docked ? .horizontal : .vertical
        actionsScrollView.isHidden = !docked && !expanded
        for button in actionButtons { button.isHidden = !docked && !expanded }
        divider.isHidden = actionButtons.isEmpty || (!docked && !expanded)
        let toggleSymbol = docked ? (composerHidden ? "keyboard" : "keyboard.chevron.compact.down") : (expanded ? "chevron.up" : "ellipsis")
        setButtonImage(toggleButton, image: UIImage(systemName: toggleSymbol), animated: animatedIcons)
        toggleButton.accessibilityLabel = NSLocalizedString(docked ? (composerHidden ? "Show composer" : "Hide composer") : (expanded ? "Collapse toolbar" : "Expand toolbar"), comment: "")
        toggleButton.accessibilityValue = NSLocalizedString(docked ? (composerHidden ? "Hidden" : "Visible") : (expanded ? "Expanded" : "Collapsed"), comment: "")
        toggleButton.accessibilityHint = NSLocalizedString("Hold to choose toolbar layout", comment: "")
        if let toggleComposerButton {
            setButtonImage(toggleComposerButton, image: UIImage(systemName: composerHidden ? "keyboard" : "keyboard.chevron.compact.down"), animated: animatedIcons)
            toggleComposerButton.accessibilityLabel = NSLocalizedString(composerHidden ? "Show composer" : "Hide composer", comment: "")
        }
        setNeedsLayout()
    }

    private func toggle() {
        guard stylePicker == nil, !cameraHolding, cameraPreview == nil, !clipboardHolding, clipboardPicker == nil,
              dragOrigin == nil, availability?.capturing != true, availability?.pasting != true else { return }
        if docked {
            setComposerHidden(!composerHidden)
            return
        }
        expansionAnimationGeneration &+= 1
        let generation = expansionAnimationGeneration
        let wasInterrupting = expansionAnimator?.isRunning == true
            || dragSettleAnimator?.isRunning == true
            || modeTransitionAnimator?.isRunning == true
        expansionAnimator?.stopAnimation(true)
        expansionAnimator = nil
        dragSettleAnimator?.stopAnimation(true)
        dragSettleAnimator = nil
        modeTransitionAnimator?.stopAnimation(true)
        modeTransitionAnimator = nil
        panel.alpha = 1
        resetPanelDragLift(animated: false)
        if UIAccessibility.isReduceMotionEnabled {
            expanded.toggle()
            defaults.set(expanded, forKey: "floatingToolbarExpanded")
            guard window != nil else {
                refreshExpandedState(animatedIcons: false)
                layoutIfNeeded()
                return
            }
            UIView.performWithoutAnimation {
                self.refreshExpandedState(animatedIcons: false)
                self.layoutIfNeeded()
                self.panel.alpha = 0
            }
            let animator = MotionTokens.UIKitMotion.easeOutAnimator(duration: MotionTokens.Duration.reducedMotion) { [weak self] in
                self?.panel.alpha = 1
            }
            animator.addCompletion { [weak self] _ in
                guard let self, self.expansionAnimationGeneration == generation else { return }
                self.expansionAnimator = nil
                self.panel.alpha = 1
            }
            expansionAnimator = animator
            animator.startAnimation()
            return
        }

        if !wasInterrupting {
            layoutIfNeeded()
        }
        let wasHidden = actionsScrollView.isHidden
        expanded.toggle()
        defaults.set(expanded, forKey: "floatingToolbarExpanded")
        actionsScrollView.isHidden = false
        for button in actionButtons {
            button.isHidden = false
            if wasHidden {
                button.alpha = 0
            }
        }
        divider.isHidden = actionButtons.isEmpty
        if wasHidden {
            divider.alpha = 0
        }
        if expanded && !actionButtons.isEmpty {
            let targetSize = CGSize(width: panelWidth, height: panelHeight)
            let metrics = floatingExpandedMetrics(for: targetSize)
            UIView.performWithoutAnimation {
                if self.actionsScrollView.frame.width != targetSize.width {
                    self.actionsScrollView.frame = CGRect(x: 0, y: 0, width: targetSize.width, height: 0)
                }
                self.actionsScrollView.contentSize = CGSize(width: targetSize.width, height: metrics.contentHeight)
                self.actionsScrollView.isScrollEnabled = metrics.contentHeight > metrics.scrollHeight + 0.5
                if wasHidden {
                    self.actionsScrollView.contentOffset = .zero
                }
                self.stack.frame = CGRect(x: 0, y: 0, width: targetSize.width, height: metrics.contentHeight)
                self.stack.layoutIfNeeded()
            }
        }
        setButtonImage(toggleButton, image: UIImage(systemName: expanded ? "chevron.up" : "ellipsis"), animated: true)
        toggleButton.accessibilityLabel = NSLocalizedString(expanded ? "Collapse toolbar" : "Expand toolbar", comment: "")
        toggleButton.accessibilityValue = NSLocalizedString(expanded ? "Expanded" : "Collapsed", comment: "")
        setNeedsLayout()
        let duration = expanded ? MotionTokens.Duration.expand : MotionTokens.Duration.collapse
        let damping = expanded ? MotionTokens.Spring.defaultDamping : MotionTokens.Spring.briskDamping
        let animator = MotionTokens.UIKitMotion.springAnimator(duration: duration, dampingRatio: damping) { [weak self] in
            guard let self else { return }
            for button in self.actionButtons {
                button.alpha = self.expanded ? self.restingAlpha(for: button) : 0
            }
            self.divider.alpha = self.expanded ? 1 : 0
            self.layoutIfNeeded()
        }
        animator.addCompletion { [weak self] _ in
            guard let self, self.expansionAnimationGeneration == generation else { return }
            self.expansionAnimator = nil
            self.actionsScrollView.isHidden = !self.expanded
            for button in self.actionButtons {
                button.isHidden = !self.expanded
                button.alpha = self.restingAlpha(for: button)
            }
            self.divider.isHidden = self.actionButtons.isEmpty || !self.expanded
            self.divider.alpha = 1
        }
        expansionAnimator = animator
        animator.startAnimation()
    }

    func revealComposerForAttachment() {
        if composerHidden { setComposerHidden(false) }
    }

    private func setComposerHidden(_ hidden: Bool, refresh: Bool = true) {
        composerHidden = hidden
        composerVisibilityChanged(hidden)
        if refresh {
            refreshExpandedState(animatedIcons: true)
        }
    }

    @objc private func openToolbarStyle(_ action: UIAccessibilityCustomAction) -> Bool {
        showStylePicker()
        return stylePicker != nil
    }

    @objc private func accessibilityFindOnPage(_ action: UIAccessibilityCustomAction) -> Bool {
        guard availability?.capturing != true, availability?.pasting != true else { return false }
        findOnPage()
        return true
    }

    @objc private func accessibilityOpenDownloads(_ action: UIAccessibilityCustomAction) -> Bool {
        guard availability?.capturing != true, availability?.pasting != true else { return false }
        openDownloads()
        return true
    }

    @objc private func accessibilityOpenHome(_ action: UIAccessibilityCustomAction) -> Bool {
        guard availability?.capturing != true, availability?.pasting != true else { return false }
        openHome()
        return true
    }

    @objc private func accessibilityOpenSettings(_ action: UIAccessibilityCustomAction) -> Bool {
        guard availability?.capturing != true, availability?.pasting != true else { return false }
        openSettings()
        return true
    }

    @objc private func accessibilityCopyLastResponse(_ action: UIAccessibilityCustomAction) -> Bool {
        guard availability?.capturing != true, availability?.pasting != true else { return false }
        copyLastResponse()
        return true
    }

    @objc private func accessibilityOpenTemporaryChat(_ action: UIAccessibilityCustomAction) -> Bool {
        guard availability?.capturing != true, availability?.pasting != true else { return false }
        openTemporaryChat()
        return true
    }

    @objc private func accessibilityExportChat(_ action: UIAccessibilityCustomAction) -> Bool {
        guard availability?.capturing != true, availability?.pasting != true else { return false }
        exportChat()
        return true
    }

    @objc private func accessibilityOpenChatLinks(_ action: UIAccessibilityCustomAction) -> Bool {
        guard availability?.capturing != true, availability?.pasting != true else { return false }
        openChatLinks()
        return true
    }

    @objc private func toolbarStyleHold(_ recognizer: UILongPressGestureRecognizer) {
        switch recognizer.state {
        case .began:
            showStylePicker()
            styleFingerOrigin = recognizer.location(in: self)
        case .changed, .ended:
            let point = recognizer.location(in: self)
            let moved = styleFingerOrigin.map { hypot(point.x - $0.x, point.y - $0.y) >= 12 } ?? false
            let insidePicker: Bool = {
                guard let scroll = styleScroll else { return true }
                return scroll.bounds.contains(convert(point, to: scroll))
            }()
            let selected = (moved && insidePicker) ? styleRows.firstIndex { $0.convert($0.bounds, to: self).contains(point) } : nil
            if selected != styleFingerSelection {
                styleFingerSelection = selected
                if selected != nil { triggerFeedback() }
                UIView.animate(withDuration: MotionTokens.Duration.microHighlight, delay: 0,
                               options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) {
                    for (i, row) in self.styleRows.enumerated() {
                        let resting = self.styleRowRestingColors.indices.contains(i) ? self.styleRowRestingColors[i] : .clear
                        row.backgroundColor = i == selected ? UIColor.white.withAlphaComponent(0.32) : resting
                    }
                }
            }
            if recognizer.state == .ended, let selected, styleActions.indices.contains(selected) {
                executeStyleAction(styleActions[selected])
            }
        case .cancelled, .failed:
            hideStylePicker()
        default: break
        }
    }

    private func showStylePicker() {
        guard stylePicker == nil, cameraPreview == nil, !cameraHolding, clipboardPicker == nil,
              !clipboardHolding, dragOrigin == nil, availability?.capturing != true, availability?.pasting != true else { return }
        resetPanelDragLift(animated: false)
        layoutIfNeeded()
        let anchor = toggleButton.convert(toggleButton.bounds, to: self)
        let rowFont = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: traitCollection)
        let tileFont = UIFont.preferredFont(forTextStyle: .caption2, compatibleWith: traitCollection)
        let rowHeight = max(44, ceil(rowFont.lineHeight + 20))
        let separatorBlockHeight: CGFloat = 10
        let actions: [(action: StyleMenuAction, title: String, symbol: String, identifier: String, selected: Bool)] = [
            (.floating, "Floating toolbar", "rectangle.portrait", "toolbar.layout.0", !docked),
            (.docked, "Docked toolbar", "rectangle.bottomthird.inset.filled", "toolbar.layout.1", docked),
            (.findOnPage, "Find on page", "magnifyingglass", "toolbar.action.find", false),
            (.copyLastResponse, "Copy latest response", ToolbarAction.copyLastResponse.symbolName, "toolbar.action.copyLastResponse", false),
            (.responseList, "Sent messages", "text.bubble", "toolbar.action.responseList", false),
            (.chatLinks, "Links in chat", ToolbarAction.chatLinks.symbolName, "toolbar.action.chatLinks", false),
            (.exportChat, "Export chat", ToolbarAction.exportChat.symbolName, "toolbar.action.exportChat", false),
            (.downloads, "Downloads", "arrow.down.circle", "toolbar.action.downloads", false),
            (.home, "New chat", "square.and.pencil", "toolbar.action.home", false),
            (.temporaryChat, "Temporary chat", ToolbarAction.temporaryChat.symbolName, "toolbar.action.temporaryChat", false),
            (.settings, "Toolbar settings", "gearshape", "toolbar.action.settings", false)
        ]
        let compactModeSwitcher = !traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        let boldTileFont = UIFont.systemFont(ofSize: tileFont.pointSize, weight: .semibold)
        let preferredPopupWidth: Double = 252
        let probeLayout = ToolbarPopupLayout(
            viewWidth: Double(bounds.width), viewHeight: Double(bounds.height),
            panelMinX: Double(panel.frame.minX), panelMinY: Double(panel.frame.minY),
            panelMaxX: Double(panel.frame.maxX), panelMaxY: Double(panel.frame.maxY),
            anchorX: Double(anchor.midX), anchorY: Double(anchor.midY),
            preferredWidth: preferredPopupWidth, preferredHeight: Double(CGFloat(actions.count) * rowHeight + separatorBlockHeight * 3 + 64),
            docked: docked,
            safeAreaTop: Double(safeAreaInsets.top), safeAreaBottom: Double(safeAreaInsets.bottom),
            safeAreaLeft: Double(safeAreaInsets.left), safeAreaRight: Double(safeAreaInsets.right)
        )
        let candidateWidth = CGFloat(probeLayout.width)
        let candidateTileWidth = max(44, (candidateWidth - 12 - 6 - 4) / 2)
        let candidateTextWidth = max(24, candidateTileWidth - 12)
        let modeTitles = actions.prefix(2).map { NSLocalizedString($0.title, comment: "") }
        let measuredTileTextHeight = modeTitles.reduce(CGFloat(0)) { partial, title in
            let rect = (title as NSString).boundingRect(
                with: CGSize(width: candidateTextWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: boldTileFont],
                context: nil
            )
            return max(partial, ceil(rect.height))
        }
        let maxTwoLineHeight = ceil(boldTileFont.lineHeight * 2.15)
        let useSideBySideMode = compactModeSwitcher && candidateWidth >= 220 && measuredTileTextHeight <= maxTwoLineHeight
        let tileHeight = max(64, ceil(measuredTileTextHeight + 38))
        let trayHeight = tileHeight + 6
        let zoomLabelText = NSLocalizedString("Text size", comment: "")
        let percentFont = UIFont.monospacedDigitSystemFont(ofSize: rowFont.pointSize, weight: .semibold)
        let percentSampleWidth = ceil(("140%" as NSString).size(withAttributes: [.font: percentFont]).width)
        let zoomLabelWidth = ceil((zoomLabelText as NSString).size(withAttributes: [.font: rowFont]).width)
        let inlineResetWidth = max(48, percentSampleWidth + 10)
        let inlineStepWidth: CGFloat = 34
        let inlineGap: CGFloat = 2
        let inlineControlsWidth = inlineStepWidth * 2 + inlineResetWidth + inlineGap * 2
        let useInlineZoomRow = compactModeSwitcher && (zoomLabelWidth + 10 + inlineControlsWidth <= max(0, candidateWidth - 22))
        let zoomLabelHeight = ceil(rowFont.lineHeight)
        let zoomControlHeight: CGFloat = useInlineZoomRow ? 36 : max(40, ceil(percentFont.lineHeight + 12))
        let zoomBlockHeight: CGFloat = useInlineZoomRow
            ? rowHeight
            : (6 + zoomLabelHeight + 6 + zoomControlHeight + 6)
        let topPadding: CGFloat = useSideBySideMode ? 6 : 4
        let bottomPadding: CGFloat = useSideBySideMode ? 6 : 4
        let nonLayoutCount = actions.count - 2
        let layoutSectionHeight: CGFloat = useSideBySideMode ? trayHeight : CGFloat(2) * rowHeight
        let actualContentHeight: CGFloat = topPadding + layoutSectionHeight + separatorBlockHeight * 3 + CGFloat(nonLayoutCount) * rowHeight + zoomBlockHeight + bottomPadding
        let popup = ToolbarPopupLayout(
            viewWidth: Double(bounds.width), viewHeight: Double(bounds.height),
            panelMinX: Double(panel.frame.minX), panelMinY: Double(panel.frame.minY),
            panelMaxX: Double(panel.frame.maxX), panelMaxY: Double(panel.frame.maxY),
            anchorX: Double(anchor.midX), anchorY: Double(anchor.midY),
            preferredWidth: preferredPopupWidth, preferredHeight: Double(actualContentHeight),
            docked: docked,
            safeAreaTop: Double(safeAreaInsets.top), safeAreaBottom: Double(safeAreaInsets.bottom),
            safeAreaLeft: Double(safeAreaInsets.left), safeAreaRight: Double(safeAreaInsets.right)
        )
        let frame = CGRect(x: popup.x, y: popup.y, width: popup.width, height: popup.height)
        guard frame.width >= 150, frame.height >= 72 else { return }

        let picker = UIVisualEffectView(effect: UIAccessibility.isReduceTransparencyEnabled ? nil : UIBlurEffect(style: .systemMaterialDark))
        if UIAccessibility.isReduceTransparencyEnabled {
            picker.backgroundColor = UIColor(white: 0.14, alpha: 1)
        }
        picker.frame = frame
        picker.layer.cornerRadius = 15
        picker.layer.cornerCurve = .continuous
        picker.layer.borderWidth = hairline
        let borderAlpha: CGFloat = (UIAccessibility.isDarkerSystemColorsEnabled || traitCollection.accessibilityContrast == .high) ? 0.48 : 0.22
        picker.layer.borderColor = UIColor.white.withAlphaComponent(borderAlpha).cgColor
        picker.clipsToBounds = true
        picker.accessibilityIdentifier = "toolbar.layoutPicker"
        picker.accessibilityViewIsModal = true

        let scroll = UIScrollView(frame: picker.contentView.bounds)
        scroll.contentSize = CGSize(width: frame.width, height: actualContentHeight)
        scroll.showsVerticalScrollIndicator = actualContentHeight > frame.height + 1
        scroll.isScrollEnabled = actualContentHeight > frame.height + 1
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.bounces = false
        picker.contentView.addSubview(scroll)

        func addRule(at ruleY: CGFloat) {
            let rule = UIView(frame: CGRect(x: 14, y: ruleY + floor(separatorBlockHeight / 2), width: max(0, frame.width - 28), height: hairline))
            rule.backgroundColor = UIColor.white.withAlphaComponent(0.14)
            rule.isUserInteractionEnabled = false
            scroll.addSubview(rule)
        }

        var y: CGFloat = topPadding
        if useSideBySideMode {
            let tray = UIView(frame: CGRect(x: 6, y: y, width: frame.width - 12, height: trayHeight))
            tray.backgroundColor = UIColor.white.withAlphaComponent(0.07)
            tray.layer.cornerRadius = 11
            tray.layer.cornerCurve = .continuous
            scroll.addSubview(tray)

            let tileGap: CGFloat = 4
            let tileWidth = max(44, (tray.bounds.width - 6 - tileGap) / 2)
            for (slot, item) in actions.prefix(2).enumerated() {
                var config = UIButton.Configuration.plain()
                config.title = NSLocalizedString(item.title, comment: "")
                config.image = UIImage(systemName: item.symbol)
                config.imagePlacement = .top
                config.imagePadding = 4
                config.baseForegroundColor = item.selected ? .white : UIColor.white.withAlphaComponent(0.76)
                config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 6, bottom: 6, trailing: 6)
                config.titleAlignment = .center
                config.titleLineBreakMode = .byWordWrapping
                config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
                config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { value in
                    var result = value
                    result.font = UIFont.systemFont(ofSize: tileFont.pointSize, weight: item.selected ? .semibold : .medium)
                    return result
                }
                let tile = UIButton(configuration: config)
                tile.frame = CGRect(
                    x: 3 + CGFloat(slot) * (tileWidth + tileGap),
                    y: 3,
                    width: tileWidth,
                    height: tileHeight
                )
                let resting: UIColor = item.selected ? UIColor.white.withAlphaComponent(0.18) : .clear
                tile.backgroundColor = resting
                tile.layer.cornerRadius = 8.5
                tile.layer.cornerCurve = .continuous
                if item.selected {
                    tile.accessibilityTraits.insert(.selected)
                    tile.layer.borderWidth = hairline
                    tile.layer.borderColor = UIColor.white.withAlphaComponent(0.22).cgColor
                }
                tile.accessibilityIdentifier = item.identifier
                let menuAction = item.action
                tile.addAction(UIAction { [weak self] _ in self?.executeStyleAction(menuAction) }, for: .touchUpInside)
                tray.addSubview(tile)
                styleRows.append(tile)
                styleRowRestingColors.append(resting)
                styleActions.append(menuAction)
            }
            y += trayHeight
        } else {
            for index in 0..<2 {
                let item = actions[index]
                var config = UIButton.Configuration.plain()
                config.title = NSLocalizedString(item.title, comment: "")
                config.image = UIImage(systemName: item.symbol)
                config.imagePadding = 10
                config.baseForegroundColor = .white
                config.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 10, bottom: 0, trailing: item.selected ? 32 : 12)
                config.titleLineBreakMode = .byTruncatingTail
                config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { value in
                    var result = value; result.font = rowFont; return result
                }
                let row = UIButton(configuration: config)
                row.contentHorizontalAlignment = .leading
                row.frame = CGRect(x: 4, y: y, width: frame.width - 8, height: rowHeight)
                row.layer.cornerRadius = 9
                row.layer.cornerCurve = .continuous
                row.accessibilityIdentifier = item.identifier
                if item.selected {
                    row.accessibilityTraits.insert(.selected)
                    let check = UIImageView(image: UIImage(systemName: "checkmark"))
                    check.tintColor = .white
                    check.frame = CGRect(x: row.bounds.width - 26, y: (rowHeight - 18) / 2, width: 18, height: 18)
                    check.contentMode = .scaleAspectFit
                    check.isUserInteractionEnabled = false
                    row.addSubview(check)
                }
                let menuAction = item.action
                row.configurationUpdateHandler = { [weak self] button in
                    guard self?.styleFingerSelection == nil else { return }
                    button.backgroundColor = button.isHighlighted ? UIColor.white.withAlphaComponent(0.18) : .clear
                }
                row.addAction(UIAction { [weak self] _ in self?.executeStyleAction(menuAction) }, for: .touchUpInside)
                scroll.addSubview(row)
                styleRows.append(row)
                styleRowRestingColors.append(.clear)
                styleActions.append(menuAction)
                y += rowHeight
            }
        }

        func addActionRow(_ item: (action: StyleMenuAction, title: String, symbol: String, identifier: String, selected: Bool)) {
            var config = UIButton.Configuration.plain()
            config.title = NSLocalizedString(item.title, comment: "")
            config.image = UIImage(systemName: item.symbol)
            config.imagePadding = 10
            config.baseForegroundColor = .white
            config.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 10, bottom: 0, trailing: 12)
            config.titleLineBreakMode = .byTruncatingTail
            config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { value in
                var result = value; result.font = rowFont; return result
            }
            let row = UIButton(configuration: config)
            row.contentHorizontalAlignment = .leading
            row.frame = CGRect(x: 4, y: y, width: frame.width - 8, height: rowHeight)
            row.layer.cornerRadius = 9
            row.layer.cornerCurve = .continuous
            row.accessibilityIdentifier = item.identifier
            row.configurationUpdateHandler = { [weak self] button in
                guard self?.styleFingerSelection == nil else { return }
                button.backgroundColor = button.isHighlighted ? UIColor.white.withAlphaComponent(0.18) : .clear
            }
            let menuAction = item.action
            row.addAction(UIAction { [weak self] _ in self?.executeStyleAction(menuAction) }, for: .touchUpInside)
            scroll.addSubview(row)
            styleRows.append(row)
            styleRowRestingColors.append(.clear)
            styleActions.append(menuAction)
            y += rowHeight
        }

        addRule(at: y)
        y += separatorBlockHeight
        for index in 2..<(actions.count - 1) {
            addActionRow(actions[index])
        }
        addRule(at: y)
        y += separatorBlockHeight

        // Keep the Text size stepper out of `styleRows` so long-press drag selection cannot trigger zoom.
        let zoomRow = UIView(frame: CGRect(x: 4, y: y, width: frame.width - 8, height: zoomBlockHeight))
        zoomRow.accessibilityIdentifier = "toolbar.zoomRow"
        scroll.addSubview(zoomRow)

        let zoomLabel = UILabel()
        zoomLabel.font = rowFont
        zoomLabel.adjustsFontForContentSizeCategory = true
        zoomLabel.textColor = .white
        zoomLabel.text = zoomLabelText
        zoomLabel.lineBreakMode = .byTruncatingTail
        zoomLabel.accessibilityIdentifier = "toolbar.zoomLabel"
        zoomRow.addSubview(zoomLabel)

        func makeZoomStepButton(symbol: String?, title: String?, label: String, identifier: String, delta: Int) -> UIButton {
            var config = UIButton.Configuration.plain()
            if let symbol {
                config.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold))
                config.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0)
            }
            if let title {
                config.title = title
                config.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 2, bottom: 0, trailing: 2)
                config.titleLineBreakMode = .byClipping
                config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { value in
                    var result = value
                    result.font = percentFont
                    return result
                }
            }
            config.baseForegroundColor = .white
            let button = UIButton(configuration: config)
            button.backgroundColor = UIColor.white.withAlphaComponent(symbol == nil ? 0.07 : 0.12)
            button.layer.cornerRadius = 8
            button.layer.cornerCurve = .continuous
            button.accessibilityLabel = label
            button.accessibilityIdentifier = identifier
            button.addAction(UIAction { [weak self] _ in self?.handleStylePickerZoomTap(delta) }, for: .touchUpInside)
            return button
        }

        let currentPercent = "\(Int((ToolbarConfiguration.clampPageZoom(webPageZoom) * 100).rounded()))%"
        let zoomOutButton = makeZoomStepButton(
            symbol: "minus",
            title: nil,
            label: NSLocalizedString("Zoom out", comment: ""),
            identifier: "toolbar.zoomOut",
            delta: -1
        )
        let zoomResetButton = makeZoomStepButton(
            symbol: nil,
            title: currentPercent,
            label: NSLocalizedString("Reset text size", comment: ""),
            identifier: "toolbar.zoomReset",
            delta: 0
        )
        let zoomInButton = makeZoomStepButton(
            symbol: "plus",
            title: nil,
            label: NSLocalizedString("Zoom in", comment: ""),
            identifier: "toolbar.zoomIn",
            delta: 1
        )
        zoomRow.addSubview(zoomOutButton)
        zoomRow.addSubview(zoomResetButton)
        zoomRow.addSubview(zoomInButton)

        if useInlineZoomRow {
            let controlsX = zoomRow.bounds.width - 6 - inlineControlsWidth
            zoomLabel.frame = CGRect(x: 10, y: 0, width: max(0, controlsX - 18), height: zoomBlockHeight)
            let controlY = (zoomBlockHeight - zoomControlHeight) / 2
            zoomOutButton.frame = CGRect(x: controlsX, y: controlY, width: inlineStepWidth, height: zoomControlHeight)
            zoomResetButton.frame = CGRect(x: zoomOutButton.frame.maxX + inlineGap, y: controlY, width: inlineResetWidth, height: zoomControlHeight)
            zoomInButton.frame = CGRect(x: zoomResetButton.frame.maxX + inlineGap, y: controlY, width: inlineStepWidth, height: zoomControlHeight)
        } else {
            zoomLabel.frame = CGRect(x: 10, y: 6, width: max(0, zoomRow.bounds.width - 20), height: zoomLabelHeight)
            let stripX: CGFloat = 6
            let stripWidth = max(0, zoomRow.bounds.width - stripX * 2)
            let stripY = 6 + zoomLabelHeight + 6
            let gap: CGFloat = 4
            let targetResetWidth = min(max(inlineResetWidth, percentSampleWidth + 14), max(48, stripWidth * 0.44))
            let stepWidth = max(32, floor((stripWidth - targetResetWidth - gap * 2) / 2))
            let resetWidth = max(44, stripWidth - stepWidth * 2 - gap * 2)
            zoomOutButton.frame = CGRect(x: stripX, y: stripY, width: stepWidth, height: zoomControlHeight)
            zoomResetButton.frame = CGRect(x: zoomOutButton.frame.maxX + gap, y: stripY, width: resetWidth, height: zoomControlHeight)
            zoomInButton.frame = CGRect(x: zoomResetButton.frame.maxX + gap, y: stripY, width: stepWidth, height: zoomControlHeight)
        }

        styleZoomOutButton = zoomOutButton
        styleZoomResetButton = zoomResetButton
        styleZoomInButton = zoomInButton
        updateStylePickerZoomControls()
        y += zoomBlockHeight

        addRule(at: y)
        y += separatorBlockHeight
        addActionRow(actions[actions.count - 1])

        stylePicker = picker
        styleScroll = scroll
        addSubview(picker)
        animatePresentation(picker, slot: .style, from: CGPoint(x: anchor.midX, y: anchor.midY))
        triggerFeedback()
        if UIAccessibility.isVoiceOverRunning { UIAccessibility.post(notification: .screenChanged, argument: styleRows.first) }
    }

    private func updateStylePickerZoomControls() {
        let clamped = ToolbarConfiguration.clampPageZoom(webPageZoom)
        let percent = "\(Int((clamped * 100).rounded()))%"
        if let reset = styleZoomResetButton {
            var config = reset.configuration ?? UIButton.Configuration.plain()
            config.title = percent
            reset.configuration = config
            reset.accessibilityValue = percent
            reset.isEnabled = abs(clamped - ToolbarConfiguration.defaultPageZoom) >= 0.005
        }
        if let zoomOut = styleZoomOutButton {
            let enabled = clamped > ToolbarConfiguration.minPageZoom + 0.005
            zoomOut.isEnabled = enabled
            zoomOut.backgroundColor = UIColor.white.withAlphaComponent(enabled ? 0.12 : 0.05)
        }
        if let zoomIn = styleZoomInButton {
            let enabled = clamped < ToolbarConfiguration.maxPageZoom - 0.005
            zoomIn.isEnabled = enabled
            zoomIn.backgroundColor = UIColor.white.withAlphaComponent(enabled ? 0.12 : 0.05)
        }
    }

    private func handleStylePickerZoomTap(_ delta: Int) {
        guard stylePicker != nil,
              availability?.capturing != true,
              availability?.pasting != true else { return }
        let next = delta == 0
            ? ToolbarConfiguration.defaultPageZoom
            : ToolbarConfiguration.clampPageZoom(webPageZoom + Double(delta) * ToolbarConfiguration.pageZoomStep)
        if abs(next - webPageZoom) >= 0.005 {
            webPageZoom = next
            updateStylePickerZoomControls()
        }
        adjustPageZoom(delta, false)
    }

    private func hideStylePicker() {
        let picker = stylePicker
        stylePicker = nil
        styleScroll = nil
        styleRows.removeAll()
        styleRowRestingColors.removeAll()
        styleActions.removeAll()
        styleFingerSelection = nil
        styleFingerOrigin = nil
        styleZoomOutButton = nil
        styleZoomResetButton = nil
        styleZoomInButton = nil
        guard let picker else { return }
        picker.isUserInteractionEnabled = false
        picker.accessibilityElementsHidden = true
        picker.accessibilityViewIsModal = false
        let anchor = toggleButton.convert(toggleButton.bounds, to: self)
        animateDismissal(picker, slot: .style, to: CGPoint(x: anchor.midX, y: anchor.midY)) {
            picker.removeFromSuperview()
        }
    }

    private func executeStyleAction(_ action: StyleMenuAction) {
        switch action {
        case .floating:
            chooseStyle(docked: false, notifyOwner: true, playFeedback: true)
        case .docked:
            chooseStyle(docked: true, notifyOwner: true, playFeedback: true)
        case .findOnPage:
            hideStylePicker()
            guard availability?.capturing != true, availability?.pasting != true else { return }
            triggerFeedback()
            findOnPage()
        case .downloads:
            hideStylePicker()
            guard availability?.capturing != true, availability?.pasting != true else { return }
            triggerFeedback()
            openDownloads()
        case .home:
            hideStylePicker()
            guard availability?.capturing != true, availability?.pasting != true else { return }
            triggerFeedback()
            openHome()
        case .copyLastResponse:
            hideStylePicker()
            guard availability?.capturing != true, availability?.pasting != true else { return }
            triggerFeedback()
            copyLastResponse()
        case .temporaryChat:
            hideStylePicker()
            guard availability?.capturing != true, availability?.pasting != true else { return }
            triggerFeedback()
            openTemporaryChat()
        case .responseList:
            hideStylePicker()
            guard availability?.capturing != true, availability?.pasting != true else { return }
            triggerFeedback()
            openResponseList()
        case .chatLinks:
            hideStylePicker()
            guard availability?.capturing != true, availability?.pasting != true else { return }
            triggerFeedback()
            openChatLinks()
        case .exportChat:
            hideStylePicker()
            guard availability?.capturing != true, availability?.pasting != true else { return }
            triggerFeedback()
            exportChat()
        case .settings:
            hideStylePicker()
            guard availability?.capturing != true, availability?.pasting != true else { return }
            triggerFeedback()
            openSettings()
        }
    }

    private func chooseStyle(docked newValue: Bool, notifyOwner: Bool, playFeedback: Bool) {
        hideStylePicker()
        guard docked != newValue, availability?.capturing != true, availability?.pasting != true else { return }
        expansionAnimationGeneration &+= 1
        expansionAnimator?.stopAnimation(true)
        expansionAnimator = nil
        modeTransitionAnimator?.stopAnimation(true)
        modeTransitionAnimator = nil
        dragSettleAnimator?.stopAnimation(true)
        dragSettleAnimator = nil
        panel.alpha = 1
        resetPanelDragLift(animated: false)
        for button in actionButtons {
            button.layer.removeAllAnimations()
            button.alpha = restingAlpha(for: button)
        }
        divider.alpha = 1
        docked = newValue
        if !newValue { setComposerHidden(false, refresh: false) }
        actionsScrollView.contentOffset = .zero
        resetComposerGeometry()
        defaults.set(docked, forKey: "toolbarDocked")
        if notifyOwner { dockedModeChanged(docked) }
        panGesture?.isEnabled = !docked
        laidOutPanelSize = nil
        refreshExpandedState(animatedIcons: playFeedback)
        if playFeedback && window != nil {
            // Commit the WKWebView frame once without animation so mode switching
            // morphs only the toolbar panel instead of relayouting WebKit every tick.
            UIView.performWithoutAnimation {
                self.applyWebViewFrame()
                self.webView.layoutIfNeeded()
            }
            if UIAccessibility.isReduceMotionEnabled {
                UIView.performWithoutAnimation {
                    self.layoutIfNeeded()
                    self.panel.alpha = 0
                }
                let animator = MotionTokens.UIKitMotion.easeOutAnimator(duration: MotionTokens.Duration.reducedMotion) { [weak self] in
                    self?.panel.alpha = 1
                }
                let animatorID = ObjectIdentifier(animator)
                animator.addCompletion { [weak self] _ in
                    guard let self, let current = self.modeTransitionAnimator, ObjectIdentifier(current) == animatorID else { return }
                    self.modeTransitionAnimator = nil
                    self.panel.alpha = 1
                }
                modeTransitionAnimator = animator
                animator.startAnimation()
            } else {
                let animator = MotionTokens.UIKitMotion.springAnimator(
                    duration: MotionTokens.Duration.layoutMorph,
                    dampingRatio: MotionTokens.Spring.defaultDamping
                ) { [weak self] in
                    self?.layoutIfNeeded()
                }
                let animatorID = ObjectIdentifier(animator)
                animator.addCompletion { [weak self] _ in
                    guard let self, let current = self.modeTransitionAnimator, ObjectIdentifier(current) == animatorID else { return }
                    self.modeTransitionAnimator = nil
                }
                modeTransitionAnimator = animator
                animator.startAnimation()
            }
        } else {
            layoutIfNeeded()
        }
        syncDockGeometry()
        if playFeedback { triggerFeedback() }
        if UIAccessibility.isVoiceOverRunning { UIAccessibility.post(notification: .layoutChanged, argument: toggleButton) }
    }

    private func applyPanelDragLift() {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        dragLiftAnimator?.stopAnimation(true)
        let animator = MotionTokens.UIKitMotion.springAnimator(
            duration: 0.16,
            dampingRatio: MotionTokens.Spring.defaultDamping
        ) { [weak self] in
            self?.panel.transform = CGAffineTransform(scaleX: 1.03, y: 1.03)
        }
        let animatorID = ObjectIdentifier(animator)
        animator.addCompletion { [weak self] _ in
            guard let self, let current = self.dragLiftAnimator, ObjectIdentifier(current) == animatorID else { return }
            self.dragLiftAnimator = nil
        }
        dragLiftAnimator = animator
        animator.startAnimation()
    }

    private func resetPanelDragLift(animated: Bool) {
        dragLiftAnimator?.stopAnimation(true)
        dragLiftAnimator = nil
        guard panel.transform != .identity else { return }
        guard animated, window != nil, !UIAccessibility.isReduceMotionEnabled else {
            panel.transform = .identity
            return
        }
        let animator = MotionTokens.UIKitMotion.springAnimator(
            duration: 0.18,
            dampingRatio: MotionTokens.Spring.defaultDamping
        ) { [weak self] in
            self?.panel.transform = .identity
        }
        let animatorID = ObjectIdentifier(animator)
        animator.addCompletion { [weak self] _ in
            guard let self, let current = self.dragLiftAnimator, ObjectIdentifier(current) == animatorID else { return }
            self.dragLiftAnimator = nil
        }
        dragLiftAnimator = animator
        animator.startAnimation()
    }

    @objc private func didPan(_ recognizer: UIPanGestureRecognizer) {
        switch recognizer.state {
        case .began:
            dragStartedAt = ProcessInfo.processInfo.systemUptime
            if hapticsEnabled { feedback.prepare() }
            if dragSettleAnimator?.isRunning == true {
                dragSettleAnimator?.stopAnimation(true)
                dragSettleAnimator = nil
            }
            if expansionAnimator?.isRunning == true || modeTransitionAnimator?.isRunning == true {
                expansionAnimationGeneration &+= 1
                expansionAnimator?.stopAnimation(true)
                expansionAnimator = nil
                modeTransitionAnimator?.stopAnimation(true)
                modeTransitionAnimator = nil
                panel.alpha = 1
                laidOutPanelSize = nil
                refreshExpandedState(animatedIcons: false)
                for button in actionButtons {
                    button.alpha = restingAlpha(for: button)
                }
                divider.alpha = 1
                layoutIfNeeded()
            }
            dragOrigin = panel.center
            dragTranslation = recognizer.translation(in: self)
            applyPanelDragLift()
            updatePanelPosition()
        case .changed:
            dragTranslation = recognizer.translation(in: self)
            // Moving the capsule must not relayout the WebView or its buttons.
            updatePanelPosition()
        case .ended:
            let delta = recognizer.translation(in: self)
            let velocity = recognizer.velocity(in: self)
            let restingOrigin = geometry.position(x: storedX, y: storedY)
            let activeOrigin = dragOrigin ?? CGPoint(x: CGFloat(restingOrigin.x), y: CGFloat(restingOrigin.y))
            let effectiveDX = Double(activeOrigin.x) - restingOrigin.x + Double(delta.x)
            let effectiveDY = Double(activeOrigin.y) - restingOrigin.y + Double(delta.y)
            let next = geometry.moved(x: storedX, y: storedY, dx: effectiveDX, dy: effectiveDY)
            storedX = next.x
            storedY = next.y
            defaults.set(storedX, forKey: "floatingReloadX")
            defaults.set(storedY, forKey: "floatingReloadY")
            dragOrigin = nil
            dragTranslation = .zero
            resetPanelDragLift(animated: true)
            triggerFeedback()
            if let started = dragStartedAt {
                let elapsed = Int((ProcessInfo.processInfo.systemUptime - started) * 1000)
                performanceLogger.info("Toolbar drag duration=\(elapsed, privacy: .public) ms")
            }
            dragStartedAt = nil
            settleDraggedPanel(velocity: velocity)
        case .cancelled, .failed:
            dragStartedAt = nil
            dragOrigin = nil
            dragTranslation = .zero
            resetPanelDragLift(animated: true)
            settleDraggedPanel(velocity: .zero)
        default: break
        }
    }

    private func settleDraggedPanel(velocity: CGPoint) {
        dragSettleAnimator?.stopAnimation(true)
        dragSettleAnimator = nil
        let target = geometry.position(x: storedX, y: storedY)
        let targetCenter = CGPoint(x: CGFloat(target.x), y: CGFloat(target.y))
        let dx = targetCenter.x - panel.center.x
        let dy = targetCenter.y - panel.center.y
        let distance = hypot(dx, dy)
        guard distance > 0.5, window != nil, !UIAccessibility.isReduceMotionEnabled else {
            updatePanelPosition()
            return
        }
        // Decompose 2D release velocity independently along X and Y so edge
        // rebounds inherit the finger's true directional momentum.
        let vx = abs(dx) > 0.5 ? max(-8, min(8, velocity.x / dx)) : 0
        let vy = abs(dy) > 0.5 ? max(-8, min(8, velocity.y / dy)) : 0
        let animator = MotionTokens.UIKitMotion.springAnimator(
            duration: MotionTokens.Duration.settle,
            dampingRatio: MotionTokens.Spring.settleDamping,
            initialVelocity: CGVector(dx: vx, dy: vy)
        ) { [weak self] in
            self?.updatePanelPosition()
        }
        let animatorID = ObjectIdentifier(animator)
        animator.addCompletion { [weak self] _ in
            guard let self, let current = self.dragSettleAnimator, ObjectIdentifier(current) == animatorID else { return }
            self.dragSettleAnimator = nil
        }
        dragSettleAnimator = animator
        animator.startAnimation()
    }
}
