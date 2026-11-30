import UIKit
import WebKit

/// A single UIKit surface owns BOTH WKWebView and the small floating capsule.
/// There is no full-screen toolbar overlay or independent SwiftUI hosting view.
final class BrowserSurfaceView: UIView {
    private let webView: WKWebView
    var reload: () -> Void = {}
    var back: () -> Void = {}
    var screenshot: () -> Void = {}
    var paste: () -> Void = {}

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
    private var canBack = false
    private var capturing = false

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
            button("chevron.left", "Go back", "toolbar.back") { [weak self] in self?.back() }
        ]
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
        panel.addGestureRecognizer(pan)
        refreshExpandedState()
        updateAvailability(canBack: false, capturing: false, pasting: false)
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
            guard let self, self.dragOrigin == nil else { return }
            self.feedback.impactOccurred()
            action()
        }, for: .touchUpInside)
        return button
    }

    func updateAvailability(canBack: Bool, capturing: Bool, pasting: Bool) {
        self.canBack = canBack
        self.capturing = capturing
        actionButtons[1].isEnabled = !pasting
        actionButtons[1].alpha = pasting ? 0.45 : 1
        actionButtons[1].setImage(UIImage(systemName: pasting ? "hourglass" : "clipboard"), for: .normal)
        actionButtons[1].accessibilityLabel = NSLocalizedString(pasting ? "Pasting…" : "Paste", comment: "")
        actionButtons[2].isEnabled = !capturing
        actionButtons[2].alpha = capturing ? 0.35 : 1
        actionButtons[3].isEnabled = canBack
        actionButtons[3].alpha = canBack ? 1 : 0.35
    }

    private var panelHeight: CGFloat {
        guard expanded else { return min(44, bounds.height) }
        return min(208, max(44, bounds.height - margin * 2))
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
        let origin = geometry.position(x: storedX, y: storedY)
        let start = dragOrigin ?? CGPoint(x: CGFloat(origin.x), y: CGFloat(origin.y))
        let point = geometry.bounded(x: Double(start.x + dragTranslation.x),
                                     y: Double(start.y + dragTranslation.y))
        panel.bounds = CGRect(x: 0, y: 0, width: panelWidth, height: panelHeight)
        panel.center = CGPoint(x: CGFloat(point.x), y: CGFloat(point.y))
        panel.layer.cornerRadius = panelWidth / 2
        panel.layoutIfNeeded()
        stack.frame = panel.contentView.bounds.insetBy(dx: 0, dy: expanded ? 4 : 0)
        stack.layoutIfNeeded()
        divider.frame = CGRect(x: 10, y: stack.frame.minY + stack.bounds.height * 4 / 5,
                               width: panelWidth - 20, height: 1 / UIScreen.main.scale)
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
            setNeedsLayout()
        case .changed:
            dragTranslation = recognizer.translation(in: self)
            setNeedsLayout()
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
            setNeedsLayout()
        case .cancelled, .failed:
            dragOrigin = nil
            dragTranslation = .zero
            setNeedsLayout()
        default: break
        }
    }
}
