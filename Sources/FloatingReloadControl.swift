import SwiftUI
import UIKit

/// UIKit handles button touch-up and pan cancellation directly. No competing SwiftUI
/// gestures, and the full-size overlay passes touches outside the capsule to the web.
struct FloatingReloadControl: UIViewRepresentable {
    let reload: () -> Void
    let back: () -> Void
    let screenshot: () -> Void
    let pasteTarget: Browser
    let canBack: Bool
    let capturing: Bool

    func makeUIView(context: Context) -> FloatingToolbarView {
        FloatingToolbarView(frame: .zero)
    }

    func updateUIView(_ view: FloatingToolbarView, context: Context) {
        view.reload = reload
        view.back = back
        view.screenshot = screenshot
        view.pasteTarget = pasteTarget
        view.updateAvailability(canBack: canBack, capturing: capturing)
    }
}

final class FloatingToolbarView: UIView {
    var reload: () -> Void = {}
    var back: () -> Void = {}
    var screenshot: () -> Void = {}
    var pasteTarget: Browser? { didSet { pasteControl?.target = pasteTarget } }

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
    private var actionViews: [UIView] = []
    private var screenshotButton: UIButton!
    private var backButton: UIButton!
    private var pasteControl: UIPasteControl!
    private var toggleButton: UIButton!
    private var divider: UIView!
    private var canBack = false
    private var capturing = false

    override init(frame: CGRect) {
        let initialDefaults = UserDefaults.standard
        storedX = initialDefaults.object(forKey: "floatingReloadX") as? Double ?? 1
        storedY = initialDefaults.object(forKey: "floatingReloadY") as? Double ?? 0.6
        expanded = initialDefaults.bool(forKey: "floatingToolbarExpanded")
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        panel.clipsToBounds = true
        panel.layer.cornerCurve = .continuous
        panel.layer.borderWidth = 1 / UIScreen.main.scale
        panel.layer.borderColor = UIColor.white.withAlphaComponent(0.22).cgColor
        addSubview(panel)
        stack.axis = .vertical
        stack.alignment = .fill
        stack.distribution = .fillEqually
        stack.spacing = 0
        panel.contentView.addSubview(stack)
        let reloadButton = button("arrow.clockwise", "Reload page", "toolbar.reload") { [weak self] in self?.reload() }
        pasteControl = makePasteControl()
        screenshotButton = button("camera.viewfinder", "Capture screenshot", "toolbar.screenshot") { [weak self] in self?.screenshot() }
        backButton = button("chevron.left", "Go back", "toolbar.back") { [weak self] in self?.back() }
        actionViews = [reloadButton, pasteControl, screenshotButton, backButton]
        for view in actionViews { stack.addArrangedSubview(view) }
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
        updateAvailability(canBack: false, capturing: false)
    }

    required init?(coder: NSCoder) { return nil }

    private func makePasteControl() -> UIPasteControl {
        let configuration = UIPasteControl.Configuration()
        configuration.displayMode = .iconOnly
        configuration.baseBackgroundColor = .clear
        configuration.baseForegroundColor = .white
        configuration.cornerStyle = .capsule
        let control = UIPasteControl(configuration: configuration)
        control.accessibilityLabel = NSLocalizedString("Paste", comment: "")
        control.accessibilityHint = NSLocalizedString("Paste text, images, or files from the clipboard", comment: "")
        control.accessibilityIdentifier = "toolbar.paste"
        control.target = pasteTarget
        return control
    }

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

    func updateAvailability(canBack: Bool, capturing: Bool) {
        self.canBack = canBack
        self.capturing = capturing
        screenshotButton.isEnabled = !capturing
        screenshotButton.alpha = capturing ? 0.35 : 1
        backButton.isEnabled = canBack
        backButton.alpha = canBack ? 1 : 0.35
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

    // Crucial for UIViewRepresentable inside a SwiftUI overlay:
    // returning nil from hitTest alone can still leave the representable's
    // hosting wrapper as the hit target. Reject points at pointInside so UIKit
    // can continue hit-testing the WKWebView sibling underneath.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard !isHidden, alpha > 0.01, isUserInteractionEnabled,
              panel.superview === self else { return false }
        return UIBezierPath(roundedRect: panel.frame,
                            cornerRadius: panel.layer.cornerRadius).contains(point)
    }

    private func refreshExpandedState() {
        for view in actionViews { view.isHidden = !expanded }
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
