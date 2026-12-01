import UIKit
import WebKit
import AVFoundation
import OSLog

/// A single UIKit surface owns BOTH WKWebView and the small floating capsule.
/// There is no full-screen toolbar overlay or independent SwiftUI hosting view.
final class BrowserSurfaceView: UIView, UIGestureRecognizerDelegate {
    private let webView: WKWebView
    var reload: () -> Void = {}
    var back: () -> Void = {}
    var forward: () -> Void = {}
    var screenshot: () -> Void = {}
    var paste: () -> Void = {}
    var findOnPage: () -> Void = {}
    var openDownloads: () -> Void = {}
    var openHome: () -> Void = {}
    var cameraBegin: () -> Bool = { false }
    var cameraEnd: (Bool) -> Void = { _ in }
    var cameraZoom: (CGFloat) -> Void = { _ in }
    var composerVisibilityChanged: (Bool) -> Void = { _ in }
    var screenshotAnchorRect: CGRect {
        guard actionButtons.indices.contains(2) else {
            return CGRect(x: webView.bounds.midX, y: webView.bounds.midY, width: 1, height: 1)
        }
        return actionButtons[2].convert(actionButtons[2].bounds, to: webView)
    }
    private enum StyleMenuAction {
        case floating
        case docked
        case findOnPage
        case downloads
        case home
    }
    private var docked = UserDefaults.standard.bool(forKey: "toolbarDocked")
    private var composerHidden = false
    private var composerX: Double?
    private var composerWidth: Double?
    // Reclaim trailing space at most once for a given native viewport.
    // A resize caused by our own correction cannot feed back into the reserve.
    private var measuredTrailingSpace: Double?
    private var stylePicker: UIVisualEffectView?
    private var styleScroll: UIScrollView?
    private var styleRows: [UIButton] = []
    private var styleActions: [StyleMenuAction] = []
    private var styleFingerSelection: Int?
    private var styleFingerOrigin: CGPoint?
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
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var cameraButton: UIButton!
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
    private let stack = UIStackView()
    private let feedback = UIImpactFeedbackGenerator(style: .light)
    private let performanceLogger = Logger(subsystem: "com.quangtruong.chatgptweb", category: "Toolbar")
    private var dragStartedAt: TimeInterval?
    private var expansionAnimationGeneration: UInt64 = 0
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
    private var hairline: CGFloat { 1 / max(1, traitCollection.displayScale) }
    private lazy var clipboardSymbol = UIImage(systemName: "clipboard")
    private lazy var hourglassSymbol = UIImage(systemName: "hourglass")
    private var clipboardRowHeight: CGFloat {
        let title = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: traitCollection)
        let subtitle = UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: traitCollection)
        return max(54, ceil(title.lineHeight + subtitle.lineHeight + 12))
    }

    init(webView: WKWebView) {
        self.webView = webView
        let initialDefaults = UserDefaults.standard
        storedX = initialDefaults.object(forKey: "floatingReloadX") as? Double ?? 1
        storedY = initialDefaults.object(forKey: "floatingReloadY") as? Double ?? 0.6
        expanded = initialDefaults.bool(forKey: "floatingToolbarExpanded")
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--toolbar-ui-test") &&
           !ProcessInfo.processInfo.arguments.contains("--toolbar-layout-ui-test") {
            docked = false
        }
        #endif
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false
        panel.clipsToBounds = true
        panel.backgroundColor = UIColor(white: 0.13, alpha: 0.94)
        panel.layer.cornerCurve = .continuous
        applyPanelBorderAppearance()
        addSubview(webView)
        addSubview(panel)
        stack.axis = .vertical
        stack.alignment = .fill
        stack.distribution = .fillEqually
        stack.spacing = 0
        panel.contentView.addSubview(stack)
        actionButtons = [
            button("arrow.clockwise", "Reload page", "toolbar.reload") { [weak self] in self?.reload() },
            button("clipboard", "Paste", "toolbar.paste") { [weak self] in self?.paste() },
            button("camera.viewfinder", "Capture screenshot", "toolbar.screenshot") { [weak self] in self?.screenshot() },
            button("chevron.left", "Go back", "toolbar.back") { [weak self] in self?.back() },
            button("chevron.right", "Go forward", "toolbar.forward") { [weak self] in self?.forward() }
        ]
        let clipboardHoldRecognizer = UILongPressGestureRecognizer(target: self, action: #selector(clipboardHold(_:)))
        clipboardHoldRecognizer.minimumPressDuration = 0.28
        clipboardHoldRecognizer.allowableMovement = 18
        clipboardHoldRecognizer.cancelsTouchesInView = true
        actionButtons[1].addGestureRecognizer(clipboardHoldRecognizer)
        actionButtons[0].accessibilityHint = NSLocalizedString("Reloads the current page", comment: "")
        actionButtons[1].accessibilityHint = NSLocalizedString("Tap to paste all; hold and slide to select; use actions to choose one item", comment: "")
        actionButtons[2].accessibilityHint = NSLocalizedString("Captures the visible page and opens sharing", comment: "")
        actionButtons[3].accessibilityHint = NSLocalizedString("Navigates to the previous page", comment: "")
        actionButtons[4].accessibilityHint = NSLocalizedString("Navigates to the next page", comment: "")
        actionButtons[1].accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: NSLocalizedString("Choose clipboard item", comment: ""),
                                         target: self, selector: #selector(openClipboardPickerForAccessibility(_:)))
        ]
        cameraButton = button("camera.fill", "Quick camera", "toolbar.camera") { [weak self] in
            guard let self, UIAccessibility.isVoiceOverRunning else { return }
            _ = self.beginAccessibleCameraPreview()
        }
        cameraButton.accessibilityHint = NSLocalizedString("Hold to preview; release to attach photo; use actions for camera controls", comment: "")
        cameraButton.accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: NSLocalizedString("Open camera preview", comment: ""),
                                         target: self, selector: #selector(accessibilityOpenCameraPreview(_:)))
        ]
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(cameraHold(_:)))
        hold.minimumPressDuration = 0.10
        hold.numberOfTouchesRequired = 1
        hold.allowableMovement = 24
        hold.cancelsTouchesInView = true
        cameraButton.addGestureRecognizer(hold)
        actionButtons.append(cameraButton)
        for button in actionButtons { stack.addArrangedSubview(button) }
        toggleButton = button("ellipsis", "Expand toolbar", "toolbar.toggle") { [weak self] in self?.toggle() }
        toggleButton.accessibilityHint = NSLocalizedString("Shows or hides the toolbar actions", comment: "")
        stack.addArrangedSubview(toggleButton)
        let styleHold = UILongPressGestureRecognizer(target: self, action: #selector(toolbarStyleHold(_:)))
        styleHold.minimumPressDuration = 0.32
        styleHold.allowableMovement = 12
        styleHold.cancelsTouchesInView = true
        toggleButton.addGestureRecognizer(styleHold)
        toggleButton.accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: NSLocalizedString("Toolbar layout", comment: ""), target: self, selector: #selector(openToolbarStyle(_:))),
            UIAccessibilityCustomAction(name: NSLocalizedString("Find on page", comment: ""), target: self, selector: #selector(accessibilityFindOnPage(_:))),
            UIAccessibilityCustomAction(name: NSLocalizedString("Downloads", comment: ""), target: self, selector: #selector(accessibilityOpenDownloads(_:))),
            UIAccessibilityCustomAction(name: NSLocalizedString("New chat", comment: ""), target: self, selector: #selector(accessibilityOpenHome(_:)))
        ]
        divider = UIView()
        divider.backgroundColor = UIColor.white.withAlphaComponent(0.18)
        divider.isUserInteractionEnabled = false
        panel.contentView.addSubview(divider)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(didPan(_:)))
        pan.cancelsTouchesInView = true
        pan.delaysTouchesBegan = false
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        pan.require(toFail: clipboardHoldRecognizer)
        pan.require(toFail: styleHold)
        panGesture = pan
        panel.addGestureRecognizer(pan)
        pan.isEnabled = !docked
        refreshExpandedState()
        updateAvailability(canBack: false, canForward: false, capturing: false, pasting: false)
    }

    required init?(coder: NSCoder) { return nil }

    private func applyPanelBorderAppearance() {
        panel.layer.borderWidth = hairline
        let borderAlpha: CGFloat = (UIAccessibility.isDarkerSystemColorsEnabled || traitCollection.accessibilityContrast == .high) ? 0.48 : 0.22
        panel.layer.borderColor = UIColor.white.withAlphaComponent(borderAlpha).cgColor
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        applyPanelBorderAppearance()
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
        guard !busy, stylePicker == nil, cameraPreview == nil, !cameraHolding,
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
            command("s", modifiers: [.command, .shift], titleKey: "Capture screenshot", selector: #selector(handleScreenshotKeyCommand)),
            command("d", modifiers: [.command, .shift], titleKey: "Downloads", selector: #selector(handleDownloadsKeyCommand)),
            command("h", modifiers: [.command, .shift], titleKey: "New chat", selector: #selector(handleHomeKeyCommand))
        ]
        if availability?.back == true {
            commands.append(command("[", titleKey: "Go back", selector: #selector(handleBackKeyCommand)))
        }
        if availability?.forward == true {
            commands.append(command("]", titleKey: "Go forward", selector: #selector(handleForwardKeyCommand)))
        }
        if docked {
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
    @objc private func handleScreenshotKeyCommand() { screenshot() }
    @objc private func handleDownloadsKeyCommand() { openDownloads() }
    @objc private func handleHomeKeyCommand() { openHome() }
    @objc private func handleToggleComposerKeyCommand() { if docked { toggle() } }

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

    private func animatePresentation(_ view: UIView, duration: TimeInterval, initialScale: CGFloat) {
        let reduceMotion = UIAccessibility.isReduceMotionEnabled
        view.alpha = 0
        if !reduceMotion {
            view.transform = CGAffineTransform(scaleX: initialScale, y: initialScale)
        }
        UIView.animate(withDuration: reduceMotion ? 0.12 : duration, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) {
            view.alpha = 1
            view.transform = .identity
        }
    }

    private func animateDismissal(_ view: UIView, duration: TimeInterval, finalScale: CGFloat,
                                  completion: @escaping () -> Void) {
        let reduceMotion = UIAccessibility.isReduceMotionEnabled
        UIView.animate(withDuration: reduceMotion ? 0.10 : duration, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseIn],
                       animations: {
            view.alpha = 0
            if !reduceMotion {
                view.transform = CGAffineTransform(scaleX: finalScale, y: finalScale)
            }
        }, completion: { _ in completion() })
    }

    private func button(_ symbol: String, _ label: String, _ identifier: String,
                        action: @escaping () -> Void) -> UIButton {
        let button = UIButton(type: .system)
        button.tintColor = .white
        button.setPreferredSymbolConfiguration(UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold), forImageIn: .normal)
        button.setImage(UIImage(systemName: symbol), for: .normal)
        button.accessibilityLabel = NSLocalizedString(label, comment: "")
        button.accessibilityIdentifier = identifier
        // Tactile press-down feedback on the glyph only; button hit bounds stay 100% fixed.
        button.addAction(UIAction { [weak button] _ in
            guard let icon = button?.imageView, !UIAccessibility.isReduceMotionEnabled else { return }
            UIView.animate(withDuration: 0.08, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) {
                icon.transform = CGAffineTransform(scaleX: 0.88, y: 0.88)
            }
        }, for: .touchDown)
        let restoreIcon = UIAction { [weak button] _ in
            guard let icon = button?.imageView else { return }
            if UIAccessibility.isReduceMotionEnabled {
                icon.transform = .identity
            } else {
                UIView.animate(withDuration: 0.16, delay: 0, usingSpringWithDamping: 1.0, initialSpringVelocity: 0,
                               options: [.beginFromCurrentState, .allowUserInteraction]) {
                    icon.transform = .identity
                }
            }
        }
        button.addAction(restoreIcon, for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
        button.addAction(UIAction { [weak self] _ in
            guard let self, self.stylePicker == nil, self.dragOrigin == nil, !self.cameraHolding, self.cameraPreview == nil,
                  !self.clipboardHolding, self.clipboardPicker == nil else { return }
            self.feedback.impactOccurred()
            action()
        }, for: .touchUpInside)
        return button
    }

    func updateAvailability(canBack: Bool, canForward: Bool, capturing: Bool, pasting: Bool) {
        // SwiftUI updates this representable for other browser status changes.
        // Touch UIKit properties only when the relevant state actually changes.
        let busy = capturing || pasting
        let busyChanged = availability?.capturing != capturing || availability?.pasting != pasting
        if busyChanged {
            actionButtons[0].isEnabled = !busy
            actionButtons[0].alpha = busy ? 0.45 : 1
            actionButtons[1].isEnabled = !busy
            actionButtons[1].alpha = busy ? 0.45 : 1
            actionButtons[1].setImage(pasting ? hourglassSymbol : clipboardSymbol, for: .normal)
            actionButtons[1].accessibilityLabel = NSLocalizedString(pasting ? "Pasting…" : "Paste", comment: "")
            actionButtons[2].isEnabled = !busy
            actionButtons[2].alpha = busy ? 0.35 : 1
            cameraButton.isEnabled = !busy
            cameraButton.alpha = busy ? 0.45 : 1
            toggleButton.isEnabled = !busy
            toggleButton.alpha = busy ? 0.45 : 1
            if busy { hideStylePicker() }
        }
        if availability?.back != canBack || busyChanged {
            let enabled = canBack && !busy
            actionButtons[3].isEnabled = enabled
            actionButtons[3].alpha = enabled ? 1 : 0.35
        }
        if availability?.forward != canForward || busyChanged {
            let enabled = canForward && !busy
            actionButtons[4].isEnabled = enabled
            actionButtons[4].alpha = enabled ? 1 : 0.35
        }
        availability = (canBack, canForward, capturing, pasting)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        // The camera hold has its own gesture; the other buttons still drag.
        if gestureRecognizer is UIPanGestureRecognizer {
            if docked || stylePicker != nil || cameraHolding || cameraPreview != nil || clipboardHolding || clipboardPicker != nil { return false }
            if let view = touch.view, view === cameraButton || view.isDescendant(of: cameraButton) { return false }
        }
        return true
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
            cameraButton.tintColor = .white
            guard cameraBegin() else {
                cameraHolding = false
                cameraGesture = nil
                cameraOrigin = nil
                cameraButton.tintColor = .white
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
                cameraButton.tintColor = .white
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
        feedback.impactOccurred()
        updateCameraControls()
    }

    func showCameraPreview(session: AVCaptureSession?, orientation: AVCaptureVideoOrientation, ready: Bool) {
        if cameraPreview == nil {
            let preview = UIView()
            preview.backgroundColor = .black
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
            // Hide only the composited pixels, not the UIKit view itself:
            // changing view visibility can resign a focused editor or suspend
            // web media. Keep the live page and its responder state intact.
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            webView.layer.opacity = 0
            CATransaction.commit()
            if UIAccessibility.isVoiceOverRunning {
                UIAccessibility.post(notification: .screenChanged, argument: cancel)
            }
        }
        if let session, previewLayer == nil, let preview = cameraPreview {
            let layer = AVCaptureVideoPreviewLayer(session: session)
            layer.videoGravity = .resizeAspect
            if let connection = layer.connection, connection.isVideoOrientationSupported {
                connection.videoOrientation = orientation
            }
            preview.layer.insertSublayer(layer, at: 0)
            previewLayer = layer
        }
        zoomReady = ready
        updateCameraAccessibilityActions(ready: ready)
        updateCameraControls()
        setNeedsLayout()
        layoutIfNeeded()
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
        cameraButton.tintColor = armed ? .systemRed : .white
        if var config = cameraCancelButton?.configuration {
            let color = armed ? UIColor.systemRed : UIColor(white: 0.15, alpha: 0.88)
            if config.baseBackgroundColor != color {
                config.baseBackgroundColor = color
                cameraCancelButton?.configuration = config
            }
        }
        cameraCancelButton?.accessibilityValue = armed ? NSLocalizedString("Release to cancel", comment: "") : nil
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
        feedback.impactOccurred()
        cameraButton.tintColor = .white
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
        cameraHolding = false
        cameraGesture = nil
        cameraOrigin = nil
        cameraCancelAnchorY = nil
        cameraCancelIntent = CameraCancelIntent()
        zoomReady = false
        cameraCancelButton = nil
        previewLayer?.removeFromSuperlayer()
        previewLayer = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        webView.layer.opacity = 1
        CATransaction.commit()
        let preview = cameraPreview
        preview?.accessibilityElementsHidden = true
        preview?.accessibilityViewIsModal = false
        cameraPreview = nil
        cameraViewport = nil
        cameraSafeAreaInsets = nil
        cameraInterfaceOrientation = nil
        cameraButton.tintColor = .white
        if let preview {
            preview.isUserInteractionEnabled = false
            preview.removeFromSuperview()
        }
        cameraButton.accessibilityValue = nil
        if UIAccessibility.isVoiceOverRunning {
            UIAccessibility.post(notification: .layoutChanged, argument: cameraButton)
        }
    }

    // One continuous touch: press to open, slide into a row, release to paste.
    // The original button's touch-up is cancelled by the long press recognizer.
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
        feedback.impactOccurred()
        hideClipboardPicker()
        clipboardEnd(index)
    }

    func showClipboardPicker(_ choices: [ClipboardPayload.Choice]) {
        guard clipboardHolding else { return }
        let rowHeight = clipboardRowHeight
        let headerFont = UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: traitCollection)
        let preferredHeaderHeight = max(40, ceil(headerFont.lineHeight * 2 + 8))
        let headerHeight = min(preferredHeaderHeight, max(32, bounds.height - 60))
        let anchor = actionButtons[1].convert(actionButtons[1].bounds, to: self)
        let layout = ClipboardPickerLayout(viewWidth: Double(bounds.width), viewHeight: Double(bounds.height),
            panelMinX: Double(panel.frame.minX), panelMaxX: Double(panel.frame.maxX),
            anchorY: Double(anchor.midY), count: choices.count,
            rowHeight: Double(rowHeight), headerHeight: Double(headerHeight),
            safeAreaTop: Double(safeAreaInsets.top), safeAreaBottom: Double(safeAreaInsets.bottom),
            safeAreaLeft: Double(safeAreaInsets.left), safeAreaRight: Double(safeAreaInsets.right))
        let pickerFrame = docked ? popupAbovePanel(anchorX: anchor.midX, preferredHeight: headerHeight + 4 + CGFloat(max(1, choices.count)) * rowHeight) :
            CGRect(x: layout.x, y: layout.y, width: layout.width, height: layout.height)
        guard pickerFrame.width >= 70, pickerFrame.height >= 70 else { hideClipboardPicker(); clipboardEnd(nil); return }
        let picker = UIVisualEffectView(effect: UIBlurEffect(style: .systemMaterialDark))
        picker.frame = pickerFrame
        picker.layer.cornerRadius = 14
        picker.layer.cornerCurve = .continuous
        let borderAlpha: CGFloat = (UIAccessibility.isDarkerSystemColorsEnabled || traitCollection.accessibilityContrast == .high) ? 0.48 : 0.20
        picker.layer.borderColor = UIColor.white.withAlphaComponent(borderAlpha).cgColor
        picker.layer.borderWidth = hairline
        picker.clipsToBounds = true
        picker.accessibilityIdentifier = "clipboard.picker"
        picker.accessibilityViewIsModal = true
        let header = UILabel(frame: CGRect(x: 12, y: 0, width: picker.bounds.width-24, height: headerHeight))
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
        let scroll = UIScrollView(frame: CGRect(x: 4, y: headerHeight, width: picker.bounds.width-8, height: picker.bounds.height-headerHeight-4))
        scroll.contentSize = CGSize(width: scroll.bounds.width, height: CGFloat(choices.count)*rowHeight)
        scroll.showsVerticalScrollIndicator = true
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.bounces = false
        picker.contentView.addSubview(scroll)
        for (index, choice) in choices.enumerated() {
            let row = UIButton(type: .system)
            row.frame = CGRect(x: 0, y: CGFloat(index)*rowHeight, width: scroll.bounds.width, height: rowHeight-2)
            row.layer.cornerRadius = 8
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
        animatePresentation(picker, duration: 0.18, initialScale: 0.97)
        let link = CADisplayLink(target: self, selector: #selector(scrollClipboardIfNeeded))
        link.isPaused = true
        link.add(to: .main, forMode: .common)
        clipboardScrollLink = link
        feedback.impactOccurred()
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
            if let old = clipboardSelected { clipboardRows[old].backgroundColor = .clear }
            clipboardSelected = selected
            if let selected {
                clipboardRows[selected].backgroundColor = UIColor.systemBlue.withAlphaComponent(0.52)
                feedback.impactOccurred()
                feedback.prepare()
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
            animateDismissal(picker, duration: 0.14, finalScale: 0.985) {
                picker.removeFromSuperview()
            }
        }
        if UIAccessibility.isVoiceOverRunning {
            UIAccessibility.post(notification: .layoutChanged, argument: actionButtons[1])
        }
    }

    private var dockLayout: DockedToolbarLayout {
        DockedToolbarLayout(width: Double(bounds.width), height: Double(bounds.height),
                            safeTop: Double(safeAreaInsets.top), safeBottom: Double(safeAreaInsets.bottom),
                            safeLeft: Double(safeAreaInsets.left), safeRight: Double(safeAreaInsets.right),
                            composerX: composerX, composerWidth: composerWidth,
                            trailingSpace: measuredTrailingSpace ?? 0, controlCount: actionButtons.count + 1)
    }

    func resetComposerGeometry() {
        composerX = nil
        composerWidth = nil
        measuredTrailingSpace = nil
        if docked { setNeedsLayout() }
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
        // Reject stale samples from rotation, keyboard transitions or pinch zoom.
        guard abs(scale - 1) < 0.03,
              abs(viewportHeight * scale - Double(webView.bounds.height)) < 4 else { return }
        let newX = x * scale, newWidth = width * scale
        let horizontalChanged = abs((composerX ?? -100) - newX) >= 0.75 ||
            abs((composerWidth ?? -100) - newWidth) >= 0.75
        if horizontalChanged {
            composerX = newX
            composerWidth = newWidth
        }
        var reserveChanged = false
        if measuredTrailingSpace == nil, trailingSpace >= 0,
           trailingSpace <= DockedToolbarLayout.maxTrailingSpace {
            measuredTrailingSpace = trailingSpace * scale
            reserveChanged = (measuredTrailingSpace ?? 0) >= 0.75
        }
        if horizontalChanged || reserveChanged { setNeedsLayout() }
    }

    private var panelHeight: CGFloat {
        if docked { return CGFloat(dockLayout.panelHeight) }
        guard expanded else { return min(44, bounds.height) }
        // Six actions plus the toggle need seven 44 pt rows where the safe viewport permits.
        let usableHeight = bounds.height - safeAreaInsets.top - safeAreaInsets.bottom - margin * 2
        return min(328, max(44, usableHeight))
    }

    private var geometry: FloatingToolbarLayout {
        FloatingToolbarLayout(width: Double(bounds.width), height: Double(bounds.height),
                              panelWidth: Double(panelWidth), panelHeight: Double(panelHeight),
                              margin: Double(margin),
                              safeAreaTop: Double(safeAreaInsets.top), safeAreaBottom: Double(safeAreaInsets.bottom),
                              safeAreaLeft: Double(safeAreaInsets.left), safeAreaRight: Double(safeAreaInsets.right))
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
            measuredTrailingSpace = nil
        }
        lastViewportSize = bounds.size
        lastSafeAreaInsets = safeAreaInsets
        if viewportChanged, dragOrigin != nil {
            dragOrigin = nil
            dragTranslation = .zero
            dragStartedAt = nil
            panGesture?.isEnabled = false
            panGesture?.isEnabled = !docked
        }
        if viewportChanged { hideStylePicker() }
        let webHeight = DockedToolbarLayout.webHeight(docked: docked, viewportHeight: Double(bounds.height), dock: dockLayout)
        let webFrame = CGRect(x: 0, y: 0, width: bounds.width, height: CGFloat(webHeight))
        if webView.frame != webFrame { webView.frame = webFrame }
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
        if let preview = cameraPreview {
            preview.frame = bounds
            previewLayer?.frame = preview.bounds
            let origin = cameraOrigin ?? cameraButton.convert(CGPoint(x: cameraButton.bounds.midX, y: cameraButton.bounds.midY), to: self)
            let cancelWidth: CGFloat = 44
            let side: CGFloat = origin.x >= bounds.midX ? -1 : 1
            let x = min(bounds.width - safeAreaInsets.right - cancelWidth - 8,
                        max(safeAreaInsets.left + 8, origin.x + side * (cancelWidth / 2 + 56) - cancelWidth / 2))
            let desiredY = docked ? panel.frame.minY - 56 : origin.y - 24
            let y = min(bounds.height - safeAreaInsets.bottom - 48, max(safeAreaInsets.top + 8, desiredY))
            cameraCancelButton?.frame = CGRect(x: x, y: y, width: cancelWidth, height: 44)
        }
        let size = CGSize(width: docked ? CGFloat(dockLayout.panelWidth) : panelWidth, height: panelHeight)
        if laidOutPanelSize != size || laidOutExpanded != expanded || laidOutDocked != docked {
            panel.bounds = CGRect(origin: .zero, size: size)
            panel.layer.cornerRadius = docked ? min(24, panelHeight / 2) : panelWidth / 2
            panel.backgroundColor = docked ? UIColor(white: 0.17, alpha: 1) : UIColor(white: 0.13, alpha: 0.94)
            panel.layoutIfNeeded()
            stack.frame = panel.contentView.bounds.insetBy(dx: 0, dy: docked ? 0 : (expanded ? 4 : 0))
            stack.layoutIfNeeded()
            divider.frame = docked ?
                CGRect(x: stack.frame.minX + stack.bounds.width * 6 / 7, y: 10, width: hairline, height: max(0, panelHeight - 20)) :
                CGRect(x: 10, y: stack.frame.minY + stack.bounds.height * 6 / 7, width: panelWidth - 20, height: hairline)
            laidOutPanelSize = size
            laidOutExpanded = expanded
            laidOutDocked = docked
        }
        updatePanelPosition()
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
        let start = dragOrigin ?? CGPoint(x: CGFloat(origin.x), y: CGFloat(origin.y))
        let point = layout.bounded(x: Double(start.x + dragTranslation.x),
                                   y: Double(start.y + dragTranslation.y))
        let center = CGPoint(x: CGFloat(point.x), y: CGFloat(point.y))
        if panel.center != center { panel.center = center }
    }

    // The only frontmost view is the actual capsule, not a screen-sized overlay.
    // Outside it, dispatch directly to WebKit. Gestures live on the panel only.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden, alpha > 0.01, isUserInteractionEnabled,
              bounds.contains(point) else { return nil }
        if let picker = stylePicker {
            let local = convert(point, to: picker)
            if picker.bounds.contains(local) { return picker.hitTest(local, with: event) ?? picker }
            hideStylePicker()
            return self
        }
        if let picker = clipboardPicker {
            let local = convert(point, to: picker)
            if picker.bounds.contains(local) {
                return picker.hitTest(local, with: event) ?? picker
            }
            // Dismiss without replaying this touch onto send/navigation.
            hideClipboardPicker()
            clipboardEnd(nil)
            return self
        }
        if !panel.isHidden, UIBezierPath(roundedRect: panel.frame,
                                        cornerRadius: panel.layer.cornerRadius).contains(point) {
            let local = convert(point, to: panel)
            if let hit = panel.hitTest(local, with: event) { return hit }
        }
        if let preview = cameraPreview { return preview.hitTest(convert(point, to: preview), with: event) ?? preview }
        return webView.hitTest(convert(point, to: webView), with: event)
    }

    private func refreshExpandedState() {
        stack.axis = docked ? .horizontal : .vertical
        for button in actionButtons { button.isHidden = !docked && !expanded }
        divider.isHidden = !docked && !expanded
        toggleButton.setImage(UIImage(systemName: docked ? (composerHidden ? "keyboard" : "keyboard.chevron.compact.down") : (expanded ? "chevron.up" : "ellipsis")), for: .normal)
        toggleButton.accessibilityLabel = NSLocalizedString(docked ? (composerHidden ? "Show composer" : "Hide composer") : (expanded ? "Collapse toolbar" : "Expand toolbar"), comment: "")
        toggleButton.accessibilityValue = NSLocalizedString(docked ? (composerHidden ? "Hidden" : "Visible") : (expanded ? "Expanded" : "Collapsed"), comment: "")
        toggleButton.accessibilityHint = NSLocalizedString("Hold to choose toolbar layout", comment: "")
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
        if UIAccessibility.isReduceMotionEnabled {
            panel.layer.removeAllAnimations()
            stack.layer.removeAllAnimations()
            divider.layer.removeAllAnimations()
            toggleButton.layer.removeAllAnimations()
            for button in actionButtons { button.layer.removeAllAnimations() }
            expanded.toggle()
            defaults.set(expanded, forKey: "floatingToolbarExpanded")
            refreshExpandedState()
            layoutIfNeeded()
            return
        }

        layoutIfNeeded()
        expanded.toggle()
        defaults.set(expanded, forKey: "floatingToolbarExpanded")
        for button in actionButtons {
            button.isHidden = false
            button.alpha = expanded ? 0 : 1
        }
        divider.isHidden = false
        divider.alpha = expanded ? 0 : 1
        toggleButton.setImage(UIImage(systemName: expanded ? "chevron.up" : "ellipsis"), for: .normal)
        toggleButton.accessibilityLabel = NSLocalizedString(expanded ? "Collapse toolbar" : "Expand toolbar", comment: "")
        toggleButton.accessibilityValue = NSLocalizedString(expanded ? "Expanded" : "Collapsed", comment: "")
        setNeedsLayout()
        UIView.animate(withDuration: 0.22, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseInOut],
                       animations: {
            for button in self.actionButtons { button.alpha = self.expanded ? (button.isEnabled ? 1 : 0.35) : 0 }
            self.divider.alpha = self.expanded ? 1 : 0
            self.layoutIfNeeded()
        }, completion: { [weak self] _ in
            guard let self, self.expansionAnimationGeneration == generation else { return }
            for button in self.actionButtons {
                button.isHidden = !self.expanded
                button.alpha = button.isEnabled ? 1 : 0.35
            }
            self.divider.isHidden = !self.expanded
            self.divider.alpha = 1
        })
    }

    func revealComposerForAttachment() {
        if composerHidden { setComposerHidden(false) }
    }

    private func setComposerHidden(_ hidden: Bool) {
        composerHidden = hidden
        measuredTrailingSpace = nil
        composerVisibilityChanged(hidden)
        refreshExpandedState()
    }

    private func popupAbovePanel(anchorX: CGFloat, preferredHeight: CGFloat) -> CGRect {
        let width = min(260, max(0, bounds.width - safeAreaInsets.left - safeAreaInsets.right - 16))
        let height = min(preferredHeight, max(0, panel.frame.minY - safeAreaInsets.top - 16))
        let x = min(bounds.width - safeAreaInsets.right - width - 8, max(safeAreaInsets.left + 8, anchorX - width / 2))
        return CGRect(x: x, y: panel.frame.minY - 8 - height, width: width, height: height)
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
                if selected != nil { feedback.impactOccurred() }
                for (i, row) in styleRows.enumerated() { row.backgroundColor = i == selected ? UIColor.white.withAlphaComponent(0.16) : .clear }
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
        layoutIfNeeded()
        let anchor = toggleButton.convert(toggleButton.bounds, to: self)
        let rowFont = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: traitCollection)
        let rowHeight = max(46, ceil(rowFont.lineHeight + 22))
        let separatorBlockHeight: CGFloat = 10
        let actions: [(action: StyleMenuAction, title: String, symbol: String, identifier: String, selected: Bool)] = [
            (.floating, "Floating toolbar", "rectangle.portrait", "toolbar.layout.0", !docked),
            (.docked, "Docked toolbar", "rectangle.bottomthird.inset.filled", "toolbar.layout.1", docked),
            (.findOnPage, "Find on page", "magnifyingglass", "toolbar.action.find", false),
            (.downloads, "Downloads", "arrow.down.circle", "toolbar.action.downloads", false),
            (.home, "New chat", "square.and.pencil", "toolbar.action.home", false)
        ]
        let contentHeight = CGFloat(actions.count) * rowHeight + separatorBlockHeight + 8
        let popup = ToolbarPopupLayout(
            viewWidth: Double(bounds.width), viewHeight: Double(bounds.height),
            panelMinX: Double(panel.frame.minX), panelMinY: Double(panel.frame.minY),
            panelMaxX: Double(panel.frame.maxX), panelMaxY: Double(panel.frame.maxY),
            anchorX: Double(anchor.midX), anchorY: Double(anchor.midY),
            preferredWidth: 236, preferredHeight: Double(contentHeight),
            docked: docked,
            safeAreaTop: Double(safeAreaInsets.top), safeAreaBottom: Double(safeAreaInsets.bottom),
            safeAreaLeft: Double(safeAreaInsets.left), safeAreaRight: Double(safeAreaInsets.right)
        )
        let frame = CGRect(x: popup.x, y: popup.y, width: popup.width, height: popup.height)
        guard frame.width >= 150, frame.height >= 72 else { return }
        let picker = UIVisualEffectView(effect: UIBlurEffect(style: .systemMaterialDark))
        picker.frame = frame
        picker.layer.cornerRadius = 14
        picker.layer.cornerCurve = .continuous
        picker.layer.borderWidth = hairline
        let borderAlpha: CGFloat = (UIAccessibility.isDarkerSystemColorsEnabled || traitCollection.accessibilityContrast == .high) ? 0.48 : 0.22
        picker.layer.borderColor = UIColor.white.withAlphaComponent(borderAlpha).cgColor
        picker.clipsToBounds = true
        picker.accessibilityIdentifier = "toolbar.layoutPicker"
        picker.accessibilityViewIsModal = true

        let scroll = UIScrollView(frame: picker.contentView.bounds)
        scroll.contentSize = CGSize(width: frame.width, height: contentHeight)
        scroll.showsVerticalScrollIndicator = contentHeight > frame.height + 1
        scroll.isScrollEnabled = contentHeight > frame.height + 1
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.bounces = false
        picker.contentView.addSubview(scroll)

        var y: CGFloat = 4
        for (index, item) in actions.enumerated() {
            if index == 2 {
                let rule = UIView(frame: CGRect(x: 14, y: y + floor(separatorBlockHeight / 2), width: max(0, frame.width - 28), height: hairline))
                rule.backgroundColor = UIColor.white.withAlphaComponent(0.16)
                rule.isUserInteractionEnabled = false
                scroll.addSubview(rule)
                y += separatorBlockHeight
            }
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
            row.addAction(UIAction { [weak self] _ in self?.executeStyleAction(menuAction) }, for: .touchUpInside)
            scroll.addSubview(row)
            styleRows.append(row)
            styleActions.append(menuAction)
            y += rowHeight
        }
        stylePicker = picker
        styleScroll = scroll
        addSubview(picker)
        animatePresentation(picker, duration: 0.18, initialScale: 0.97)
        feedback.impactOccurred()
        if UIAccessibility.isVoiceOverRunning { UIAccessibility.post(notification: .screenChanged, argument: styleRows.first) }
    }

    private func hideStylePicker() {
        stylePicker?.removeFromSuperview()
        stylePicker = nil
        styleScroll = nil
        styleRows.removeAll()
        styleActions.removeAll()
        styleFingerSelection = nil
        styleFingerOrigin = nil
    }

    private func executeStyleAction(_ action: StyleMenuAction) {
        switch action {
        case .floating:
            chooseStyle(docked: false)
        case .docked:
            chooseStyle(docked: true)
        case .findOnPage:
            hideStylePicker()
            guard availability?.capturing != true, availability?.pasting != true else { return }
            feedback.impactOccurred()
            findOnPage()
        case .downloads:
            hideStylePicker()
            guard availability?.capturing != true, availability?.pasting != true else { return }
            feedback.impactOccurred()
            openDownloads()
        case .home:
            hideStylePicker()
            guard availability?.capturing != true, availability?.pasting != true else { return }
            feedback.impactOccurred()
            openHome()
        }
    }

    private func chooseStyle(docked newValue: Bool) {
        hideStylePicker()
        guard docked != newValue, availability?.capturing != true, availability?.pasting != true else { return }
        expansionAnimationGeneration &+= 1
        panel.layer.removeAllAnimations()
        stack.layer.removeAllAnimations()
        for button in actionButtons { button.layer.removeAllAnimations(); button.alpha = button.isEnabled ? 1 : 0.35 }
        divider.alpha = 1
        if !newValue { setComposerHidden(false) }
        docked = newValue
        resetComposerGeometry()
        defaults.set(docked, forKey: "toolbarDocked")
        panGesture?.isEnabled = !docked
        laidOutPanelSize = nil
        refreshExpandedState()
        layoutIfNeeded()
        syncDockGeometry()
        feedback.impactOccurred()
        if UIAccessibility.isVoiceOverRunning { UIAccessibility.post(notification: .layoutChanged, argument: toggleButton) }
    }

    @objc private func didPan(_ recognizer: UIPanGestureRecognizer) {
        switch recognizer.state {
        case .began:
            dragStartedAt = ProcessInfo.processInfo.systemUptime
            feedback.prepare()
            dragOrigin = panel.center
            dragTranslation = recognizer.translation(in: self)
            updatePanelPosition()
        case .changed:
            dragTranslation = recognizer.translation(in: self)
            // Moving the capsule must not relayout the WebView or its buttons.
            updatePanelPosition()
        case .ended:
            let delta = recognizer.translation(in: self)
            let next = geometry.moved(x: storedX, y: storedY, dx: Double(delta.x), dy: Double(delta.y))
            storedX = next.x
            storedY = next.y
            defaults.set(storedX, forKey: "floatingReloadX")
            defaults.set(storedY, forKey: "floatingReloadY")
            dragOrigin = nil
            dragTranslation = .zero
            feedback.impactOccurred()
            if let started = dragStartedAt {
                let elapsed = Int((ProcessInfo.processInfo.systemUptime - started) * 1000)
                performanceLogger.info("Toolbar drag duration=\(elapsed, privacy: .public) ms")
            }
            dragStartedAt = nil
            updatePanelPosition()
        case .cancelled, .failed:
            dragStartedAt = nil
            dragOrigin = nil
            dragTranslation = .zero
            updatePanelPosition()
        default: break
        }
    }
}
