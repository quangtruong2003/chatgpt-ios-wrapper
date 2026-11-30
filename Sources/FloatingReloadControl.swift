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
    var cameraZoom: (CGFloat) -> Void = { _ in }
    var clipboardBegin: () -> Void = {}
    var clipboardEnd: (Int?) -> Void = { _ in }
    private var clipboardHolding = false
    private var clipboardPicker: UIVisualEffectView?
    private var clipboardScroll: UIScrollView?
    private var clipboardRows: [UIButton] = []
    private var clipboardSelected: Int?
    private var clipboardFinger: CGPoint?
    private var clipboardScrollLink: CADisplayLink?
    private var clipboardViewport: CGSize?
    private var cameraGesture: HoldZoomGesture?
    private var cameraOrigin: CGPoint?
    private var zoomMaximum: CGFloat = 1
    private var zoomLabel: UILabel?
    private var zoomReady = false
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
        let clipboardHoldRecognizer = UILongPressGestureRecognizer(target: self, action: #selector(clipboardHold(_:)))
        clipboardHoldRecognizer.minimumPressDuration = 0.28
        clipboardHoldRecognizer.allowableMovement = 18
        clipboardHoldRecognizer.cancelsTouchesInView = true
        actionButtons[1].addGestureRecognizer(clipboardHoldRecognizer)
        actionButtons[1].accessibilityHint = NSLocalizedString("Tap to paste all; hold and slide to select", comment: "")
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
        pan.require(toFail: clipboardHoldRecognizer)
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
            guard let self, self.dragOrigin == nil, !self.cameraHolding, !self.clipboardHolding, self.clipboardPicker == nil else { return }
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
            if cameraHolding || cameraPreview != nil || clipboardHolding || clipboardPicker != nil { return false }
            if let view = touch.view, view === cameraButton || view.isDescendant(of: cameraButton) { return false }
        }
        return true
    }

    @objc private func cameraHold(_ recognizer: UILongPressGestureRecognizer) {
        switch recognizer.state {
        case .began:
            guard !cameraHolding, !clipboardHolding, clipboardPicker == nil else { return }
            cameraHolding = true
            cameraOrigin = recognizer.location(in: self)
            cameraGesture = HoldZoomGesture(panelCenterY: Double(panel.center.y), height: Double(bounds.height),
                                            startY: Double(cameraOrigin?.y ?? panel.center.y))
            zoomMaximum = 1
            zoomReady = false
            cameraButton.tintColor = .systemYellow
            cameraBegin()
        case .changed:
            guard cameraHolding, let origin = cameraOrigin else { return }
            let point = recognizer.location(in: self)
            if HoldZoomGesture.shouldCancel(dx: Double(point.x-origin.x), dy: Double(point.y-origin.y), width: Double(bounds.width)) {
                cameraHolding = false
                cameraButton.tintColor = .white
                cameraEnd(false)
                return
            }
            guard zoomReady, var gesture = cameraGesture else { return }
            let factor = gesture.update(y: Double(point.y), minimum: 1, maximum: Double(zoomMaximum))
            cameraGesture = gesture
            cameraZoom(CGFloat(factor))
        case .ended, .cancelled, .failed:
            guard cameraHolding else { return }
            cameraHolding = false
            cameraButton.tintColor = .white
            cameraEnd(recognizer.state == .ended)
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
            let zoom = UILabel()
            zoom.textAlignment = .center
            zoom.textColor = .white
            zoom.font = .monospacedDigitSystemFont(ofSize: 19, weight: .semibold)
            zoom.backgroundColor = UIColor.black.withAlphaComponent(0.65)
            zoom.layer.cornerRadius = 16
            zoom.clipsToBounds = true
            zoom.accessibilityIdentifier = "camera.zoom"
            zoom.text = "1.0×"
            preview.addSubview(zoom)
            zoomLabel = zoom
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
        zoomReady = ready
        let direction = cameraGesture?.direction ?? -1
        let hint = ready ? (direction < 0 ? "Slide up to zoom · Release to capture" : "Slide down to zoom · Release to capture") : "Starting camera…"
        cameraHint?.text = NSLocalizedString(hint, comment: "")
        cameraPreview?.accessibilityValue = cameraHint?.text
        cameraButton.tintColor = ready ? .systemGreen : .systemYellow
        setNeedsLayout()
        layoutIfNeeded()
    }

    func setCameraZoomMaximum(_ maximum: CGFloat) {
        zoomMaximum = max(1, maximum)
    }

    func showAppliedZoom(_ factor: CGFloat) {
        guard cameraPreview != nil else { return }
        let text = String(format: "%.1f×", Double(factor))
        if zoomLabel?.text != text { zoomLabel?.text = text }
        cameraPreview?.accessibilityValue = "\(cameraHint?.text ?? "") · \(text)"
    }

    func hideCameraPreview() {
        cameraHolding = false
        cameraGesture = nil
        cameraOrigin = nil
        zoomReady = false
        zoomLabel = nil
        previewLayer?.removeFromSuperlayer()
        previewLayer = nil
        cameraPreview?.removeFromSuperview()
        cameraPreview = nil
        cameraHint = nil
        cameraViewport = nil
        cameraButton.tintColor = .white
    }

    // One continuous touch: press to open, slide into a row, release to paste.
    // The original button's touch-up is cancelled by the long press recognizer.
    @objc private func clipboardHold(_ recognizer: UILongPressGestureRecognizer) {
        switch recognizer.state {
        case .began:
            guard !cameraHolding, cameraPreview == nil, !clipboardHolding, availability?.pasting != true else { return }
            clipboardHolding = true
            clipboardFinger = recognizer.location(in: self)
            clipboardBegin()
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

    func showClipboardPicker(_ choices: [ClipboardPayload.Choice]) {
        guard clipboardHolding else { return }
        let anchor = actionButtons[1].convert(actionButtons[1].bounds, to: self)
        let layout = ClipboardPickerLayout(viewWidth: Double(bounds.width), viewHeight: Double(bounds.height),
            panelMinX: Double(panel.frame.minX), panelMaxX: Double(panel.frame.maxX),
            anchorY: Double(anchor.midY), count: choices.count)
        guard layout.width >= 70, layout.height >= 70 else { hideClipboardPicker(); clipboardEnd(nil); return }
        let picker = UIVisualEffectView(effect: UIBlurEffect(style: .systemMaterialDark))
        picker.frame = CGRect(x: layout.x, y: layout.y, width: layout.width, height: layout.height)
        picker.layer.cornerRadius = 14
        picker.layer.cornerCurve = .continuous
        picker.layer.borderColor = UIColor.white.withAlphaComponent(0.20).cgColor
        picker.layer.borderWidth = 1 / UIScreen.main.scale
        picker.clipsToBounds = true
        picker.accessibilityIdentifier = "clipboard.picker"
        let header = UILabel(frame: CGRect(x: 12,y: 0,width: picker.bounds.width-24,height: 36))
        header.font = .systemFont(ofSize: 12, weight: .semibold)
        header.textColor = .secondaryLabel
        header.text = choices.isEmpty ? NSLocalizedString("Clipboard is empty or paste access was denied.", comment: "") :
            "\(NSLocalizedString("Clipboard", comment: "")) · \(choices.count)"
        header.adjustsFontSizeToFitWidth = true
        picker.contentView.addSubview(header)
        let scroll = UIScrollView(frame: CGRect(x: 4, y: 36, width: picker.bounds.width-8, height: picker.bounds.height-40))
        scroll.contentSize = CGSize(width: scroll.bounds.width, height: CGFloat(choices.count)*54)
        scroll.showsVerticalScrollIndicator = true
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.bounces = false
        picker.contentView.addSubview(scroll)
        for (index, choice) in choices.enumerated() {
            let row = UIButton(type: .system)
            row.frame = CGRect(x: 0, y: CGFloat(index)*54, width: scroll.bounds.width, height: 52)
            row.layer.cornerRadius = 8
            row.accessibilityIdentifier = "clipboard.item.\(index)"
            row.configuration = clipboardConfiguration(choice)
            row.accessibilityLabel = "\(choice.title), \(choice.subtitle)"
            scroll.addSubview(row)
            clipboardRows.append(row)
        }
        clipboardPicker = picker
        clipboardScroll = scroll
        clipboardViewport = bounds.size
        addSubview(picker)
        let link = CADisplayLink(target: self, selector: #selector(scrollClipboardIfNeeded))
        link.isPaused = true
        link.add(to: .main, forMode: .common)
        clipboardScrollLink = link
        feedback.impactOccurred()
        updateClipboardSelection()
    }

    private func clipboardConfiguration(_ choice: ClipboardPayload.Choice) -> UIButton.Configuration {
        var config = UIButton.Configuration.plain()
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
            var result = value; result.font = .systemFont(ofSize: 14, weight: .semibold); return result
        }
        config.subtitleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { value in
            var result = value; result.font = .systemFont(ofSize: 11); result.foregroundColor = .secondaryLabel; return result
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
        let inside = scroll.bounds.contains(point)
        let index = inside ? Int(floor(point.y / 54)) : -1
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
        let delta: CGFloat = edge < 26 ? -4 : (edge > scroll.bounds.height-26 ? 4 : 0)
        let y = max(0, min(scroll.contentSize.height-scroll.bounds.height, scroll.contentOffset.y+delta))
        if y != scroll.contentOffset.y { scroll.contentOffset.y = y; updateClipboardSelection() }
        else { clipboardScrollLink?.isPaused = true }
    }

    func hideClipboardPicker() {
        clipboardHolding = false
        clipboardScrollLink?.invalidate()
        clipboardScrollLink = nil
        clipboardPicker?.removeFromSuperview()
        clipboardPicker = nil
        clipboardScroll = nil
        clipboardRows.removeAll()
        clipboardSelected = nil
        clipboardFinger = nil
        clipboardViewport = nil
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
        if let viewport = clipboardViewport, viewport != bounds.size {
            hideClipboardPicker()
            clipboardEnd(nil)
        }
        if let preview = cameraPreview {
            preview.frame = bounds
            previewLayer?.frame = preview.bounds
            cameraHint?.frame = CGRect(x: 12, y: max(0, preview.bounds.height - 78),
                                      width: max(0, preview.bounds.width - 24), height: 44)
            zoomLabel?.frame = CGRect(x: (preview.bounds.width-80)/2, y: 18, width: 80, height: 36)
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
        if let picker = clipboardPicker {
            let local = convert(point, to: picker)
            return picker.hitTest(local, with: event) ?? picker
        }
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
