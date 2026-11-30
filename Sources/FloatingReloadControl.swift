import UIKit
import WebKit
import AVFoundation

/// A single UIKit surface owns BOTH WKWebView and the small floating capsule.
/// There is no full-screen toolbar overlay or independent SwiftUI hosting view.
final class BrowserSurfaceView: UIView, UIGestureRecognizerDelegate {
    private let webView: WKWebView
    var reload: () -> Void = {}
    var back: () -> Void = {}
    var forward: () -> Void = {}
    var screenshot: () -> Void = {}
    var paste: () -> Void = {}
    var cameraBegin: () -> Void = {}
    var cameraEnd: (Bool) -> Void = { _ in }
    private var cameraPreview: UIView?
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var cameraHint: UILabel?
    private var cameraButton: UIButton!
    private var cameraHolding = false
    private var cameraViewport: CGSize?
    var cameraPreviewIsLive: Bool { previewLayer?.isPreviewing == true }

    private let defaults = UserDefaults.standard
    private let panel = UIVisualEffectView(effect: UIBlurEffect(style: .systemMaterialDark))
    private let stack = UIStackView()
    private let feedback = UIImpactFeedbackGenerator(style: .light)
    private let panelWidth: CGFloat = 44
    private let margin: CGFloat = 6
    private var storedX: Double
    private var storedY: Double
    private var expanded: Bool
    private var dragOrigin: CGPoint?
    private var dragTranslation: CGPoint = .zero
    private var actionButtons: [UIButton] = []
    private var toggleButton: UIButton!
    private var divider: UIView!
    private var availability: (back: Bool, forward: Bool, capturing: Bool, pasting: Bool)?
    private var laidOutPanelSize: CGSize?
    private var laidOutExpanded: Bool?
    private lazy var clipboardSymbol = UIImage(systemName: "clipboard")
    private lazy var hourglassSymbol = UIImage(systemName: "hourglass")

    init(webView: WKWebView) {
        self.webView = webView
        let initialDefaults = UserDefaults.standard
        storedX = initialDefaults.object(forKey: "floatingReloadX") as? Double ?? 1
        storedY = initialDefaults.object(forKey: "floatingReloadY") as? Double ?? 0.6
        expanded = initialDefaults.bool(forKey: "floatingToolbarExpanded")
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false
        panel.clipsToBounds = true
        panel.layer.cornerCurve = .continuous
        panel.layer.borderWidth = 1 / UIScreen.main.scale
        panel.layer.borderColor = UIColor.white.withAlphaComponent(0.22).cgColor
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
        cameraButton = button("camera.fill", "Hold to take photo", "toolbar.camera") {}
        cameraButton.accessibilityHint = NSLocalizedString("Hold to preview; release to attach photo", comment: "")
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(cameraHold(_:)))
        hold.minimumPressDuration = 0.10
        hold.numberOfTouchesRequired = 1
        hold.allowableMovement = 24
        hold.cancelsTouchesInView = true
        cameraButton.addGestureRecognizer(hold)
        actionButtons.append(cameraButton)
        for button in actionButtons { stack.addArrangedSubview(button) }
        toggleButton = button("ellipsis", "Expand toolbar", "toolbar.toggle") { [weak self] in self?.toggle() }
        stack.addArrangedSubview(toggleButton)
        divider = UIView()
        divider.backgroundColor = UIColor.white.withAlphaComponent(0.18)
        divider.isUserInteractionEnabled = false
        panel.contentView.addSubview(divider)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(didPan(_:)))
        pan.cancelsTouchesInView = true
        pan.delaysTouchesBegan = false
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        panel.addGestureRecognizer(pan)
        refreshExpandedState()
        updateAvailability(canBack: false, canForward: false, capturing: false, pasting: false)
    }

    required init?(coder: NSCoder) { return nil }

    private func button(_ symbol: String, _ label: String, _ identifier: String,
                        action: @escaping () -> Void) -> UIButton {
        let button = UIButton(type: .system)
        button.tintColor = .white
        button.setPreferredSymbolConfiguration(UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold), forImageIn: .normal)
        button.setImage(UIImage(systemName: symbol), for: .normal)
        button.accessibilityLabel = NSLocalizedString(label, comment: "")
        button.accessibilityIdentifier = identifier
        button.addAction(UIAction { [weak self] _ in
            guard let self, self.dragOrigin == nil, !self.cameraHolding else { return }
            self.feedback.impactOccurred()
            action()
        }, for: .touchUpInside)
        return button
    }

    func updateAvailability(canBack: Bool, canForward: Bool, capturing: Bool, pasting: Bool) {
        // SwiftUI updates this representable for other browser status changes.
        // Touch UIKit properties only when the relevant state actually changes.
        if availability?.pasting != pasting {
            actionButtons[1].isEnabled = !pasting
            actionButtons[1].alpha = pasting ? 0.45 : 1
            actionButtons[1].setImage(pasting ? hourglassSymbol : clipboardSymbol, for: .normal)
            actionButtons[1].accessibilityLabel = NSLocalizedString(pasting ? "Pasting…" : "Paste", comment: "")
        }
        if availability?.capturing != capturing {
            actionButtons[2].isEnabled = !capturing
            actionButtons[2].alpha = capturing ? 0.35 : 1
        }
        if availability?.back != canBack {
            actionButtons[3].isEnabled = canBack
            actionButtons[3].alpha = canBack ? 1 : 0.35
        }
        if availability?.forward != canForward {
            actionButtons[4].isEnabled = canForward
            actionButtons[4].alpha = canForward ? 1 : 0.35
        }
        availability = (canBack, canForward, capturing, pasting)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        // The camera hold has its own gesture; the other buttons still drag.
        if gestureRecognizer is UIPanGestureRecognizer {
            if cameraHolding || cameraPreview != nil { return false }
            if let view = touch.view, view === cameraButton || view.isDescendant(of: cameraButton) { return false }
        }
        return true
    }

    @objc private func cameraHold(_ recognizer: UILongPressGestureRecognizer) {
        switch recognizer.state {
        case .began:
            guard !cameraHolding else { return }
            cameraHolding = true
            cameraButton.tintColor = .systemYellow
            cameraBegin()
        case .changed:
            let point = recognizer.location(in: cameraButton)
            if cameraHolding && !cameraButton.bounds.insetBy(dx: -40, dy: -40).contains(point) {
                cameraHolding = false
                cameraButton.tintColor = .white
                cameraEnd(false)
            }
        case .ended, .cancelled, .failed:
            guard cameraHolding else { return }
            cameraHolding = false
            cameraButton.tintColor = .white
            let point = recognizer.location(in: cameraButton)
            cameraEnd(recognizer.state == .ended && cameraButton.bounds.insetBy(dx: -40, dy: -40).contains(point))
        default: break
        }
    }

    func showCameraPreview(session: AVCaptureSession?, orientation: AVCaptureVideoOrientation, ready: Bool) {
        if cameraPreview == nil {
            let preview = UIView()
            preview.backgroundColor = .black
            preview.clipsToBounds = true
            // Intentionally block chat touches ONLY during camera preview.
            preview.isUserInteractionEnabled = true
            preview.isAccessibilityElement = true
            preview.accessibilityLabel = NSLocalizedString("Camera preview", comment: "")
            cameraViewport = bounds.size
            preview.accessibilityIdentifier = "camera.preview"
            let hint = UILabel()
            hint.textAlignment = .center
            hint.textColor = .white
            hint.backgroundColor = UIColor.black.withAlphaComponent(0.65)
            hint.font = .systemFont(ofSize: 14, weight: .medium)
            hint.numberOfLines = 2
            preview.addSubview(hint)
            insertSubview(preview, belowSubview: panel)
            cameraPreview = preview
            cameraHint = hint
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
        cameraHint?.text = NSLocalizedString(ready ? "Release to attach photo" : "Starting camera…", comment: "")
        cameraPreview?.accessibilityValue = cameraHint?.text
        cameraButton.tintColor = ready ? .systemGreen : .systemYellow
        setNeedsLayout()
        layoutIfNeeded()
    }

    func hideCameraPreview() {
        previewLayer?.removeFromSuperlayer()
        previewLayer = nil
        cameraPreview?.removeFromSuperview()
        cameraPreview = nil
        cameraHint = nil
        cameraViewport = nil
        cameraButton.tintColor = .white
    }

    private var panelHeight: CGFloat {
        guard expanded else { return min(44, bounds.height) }
        return min(288, max(44, bounds.height - margin * 2))
    }

    private var geometry: FloatingToolbarLayout {
        FloatingToolbarLayout(width: Double(bounds.width), height: Double(bounds.height),
                              panelWidth: Double(panelWidth), panelHeight: Double(panelHeight),
                              margin: Double(margin))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }
        if webView.frame != bounds { webView.frame = bounds }
        if let viewport = cameraViewport,
           abs(viewport.width - bounds.width) > 40 || abs(viewport.height - bounds.height) > 80 {
            cameraHolding = false
            cameraEnd(false)
        }
        if let preview = cameraPreview {
            preview.frame = bounds
            previewLayer?.frame = preview.bounds
            cameraHint?.frame = CGRect(x: 12, y: max(0, preview.bounds.height - 78),
                                      width: max(0, preview.bounds.width - 24), height: 44)
        }
        let size = CGSize(width: panelWidth, height: panelHeight)
        if laidOutPanelSize != size || laidOutExpanded != expanded {
            panel.bounds = CGRect(origin: .zero, size: size)
            panel.layer.cornerRadius = panelWidth / 2
            panel.layoutIfNeeded()
            stack.frame = panel.contentView.bounds.insetBy(dx: 0, dy: expanded ? 4 : 0)
            stack.layoutIfNeeded()
            divider.frame = CGRect(x: 10, y: stack.frame.minY + stack.bounds.height * 6 / 7,
                                   width: panelWidth - 20, height: 1 / UIScreen.main.scale)
            laidOutPanelSize = size
            laidOutExpanded = expanded
        }
        updatePanelPosition()
    }

    private func updatePanelPosition() {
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
        if !panel.isHidden, UIBezierPath(roundedRect: panel.frame,
                                        cornerRadius: panel.layer.cornerRadius).contains(point) {
            let local = convert(point, to: panel)
            if let hit = panel.hitTest(local, with: event) { return hit }
        }
        if let preview = cameraPreview { return preview }
        return webView.hitTest(convert(point, to: webView), with: event)
    }

    private func refreshExpandedState() {
        for button in actionButtons { button.isHidden = !expanded }
        divider.isHidden = !expanded
        toggleButton.setImage(UIImage(systemName: expanded ? "chevron.up" : "ellipsis"), for: .normal)
        toggleButton.accessibilityLabel = NSLocalizedString(expanded ? "Collapse toolbar" : "Expand toolbar", comment: "")
        toggleButton.accessibilityValue = NSLocalizedString(expanded ? "Expanded" : "Collapsed", comment: "")
        setNeedsLayout()
    }

    private func toggle() {
        expanded.toggle()
        defaults.set(expanded, forKey: "floatingToolbarExpanded")
        refreshExpandedState()
        // Lay out the new buttons synchronously: one tap changes the actual hit regions.
        layoutIfNeeded()
    }

    @objc private func didPan(_ recognizer: UIPanGestureRecognizer) {
        switch recognizer.state {
        case .began:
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
            updatePanelPosition()
        case .cancelled, .failed:
            dragOrigin = nil
            dragTranslation = .zero
            updatePanelPosition()
        default: break
        }
    }
}
