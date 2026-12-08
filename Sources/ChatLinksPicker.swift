import UIKit

struct ChatLinkEntry: Equatable {
    let url: URL
    let title: String
    let host: String
    let isDownload: Bool
    let isAppScheme: Bool
}

private final class ChatLinkBadgeLabel: UILabel {
    private let contentInsets = UIEdgeInsets(top: 2, left: 7, bottom: 2, right: 7)

    override func drawText(in rect: CGRect) {
        super.drawText(in: rect.inset(by: contentInsets))
    }

    override var intrinsicContentSize: CGSize {
        let size = super.intrinsicContentSize
        guard !(text?.isEmpty ?? true) else { return size }
        return CGSize(
            width: size.width + contentInsets.left + contentInsets.right,
            height: size.height + contentInsets.top + contentInsets.bottom
        )
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
    }
}

@MainActor
final class ChatLinkCell: UITableViewCell {
    private let badgeView = UIView()
    private let symbolView = UIImageView()
    private let titleLabel = UILabel()
    private let hostLabel = UILabel()
    private let downloadBadge = ChatLinkBadgeLabel()
    private let subtitleStack = UIStackView()
    private let textStack = UIStackView()
    private let copyButton = UIButton(type: .system)
    private var onCopy: (() -> Void)?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        let selectedBackground = UIView()
        selectedBackground.backgroundColor = UIColor.label.withAlphaComponent(0.10)
        selectedBackgroundView = selectedBackground

        badgeView.layer.cornerRadius = 10
        badgeView.layer.cornerCurve = .continuous
        badgeView.layer.borderWidth = 0.5
        badgeView.translatesAutoresizingMaskIntoConstraints = false
        badgeView.isAccessibilityElement = false

        symbolView.contentMode = .scaleAspectFit
        symbolView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        symbolView.translatesAutoresizingMaskIntoConstraints = false
        symbolView.isAccessibilityElement = false
        badgeView.addSubview(symbolView)

        titleLabel.font = .preferredFont(forTextStyle: .body)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .label
        titleLabel.numberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)

        hostLabel.font = .preferredFont(forTextStyle: .footnote)
        hostLabel.adjustsFontForContentSizeCategory = true
        hostLabel.textColor = .secondaryLabel
        hostLabel.numberOfLines = 1
        hostLabel.lineBreakMode = .byTruncatingMiddle
        hostLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        hostLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        downloadBadge.font = .preferredFont(forTextStyle: .caption2)
        downloadBadge.adjustsFontForContentSizeCategory = true
        downloadBadge.text = NSLocalizedString("Download", comment: "")
        downloadBadge.textColor = .systemTeal
        downloadBadge.backgroundColor = UIColor.systemTeal.withAlphaComponent(0.16)
        downloadBadge.layer.masksToBounds = true
        downloadBadge.setContentHuggingPriority(.required, for: .horizontal)
        downloadBadge.setContentCompressionResistancePriority(.required, for: .horizontal)
        downloadBadge.isAccessibilityElement = false

        subtitleStack.axis = .horizontal
        subtitleStack.alignment = .center
        subtitleStack.spacing = 6
        subtitleStack.addArrangedSubview(hostLabel)
        subtitleStack.addArrangedSubview(downloadBadge)

        textStack.axis = .vertical
        textStack.alignment = .fill
        textStack.spacing = 3
        textStack.addArrangedSubview(titleLabel)
        textStack.addArrangedSubview(subtitleStack)
        textStack.setContentHuggingPriority(.defaultLow, for: .horizontal)

        configureCopyButton()

        let mainStack = UIStackView(arrangedSubviews: [badgeView, textStack, copyButton])
        mainStack.axis = .horizontal
        mainStack.alignment = .center
        mainStack.spacing = 12
        mainStack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(mainStack)

        let copyWidth = copyButton.widthAnchor.constraint(equalToConstant: 44)
        let copyHeight = copyButton.heightAnchor.constraint(equalToConstant: 44)
        copyWidth.priority = UILayoutPriority(999)
        copyHeight.priority = UILayoutPriority(999)

        NSLayoutConstraint.activate([
            badgeView.widthAnchor.constraint(equalToConstant: 36),
            badgeView.heightAnchor.constraint(equalToConstant: 36),
            symbolView.centerXAnchor.constraint(equalTo: badgeView.centerXAnchor),
            symbolView.centerYAnchor.constraint(equalTo: badgeView.centerYAnchor),

            copyWidth,
            copyHeight,

            mainStack.leadingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.leadingAnchor),
            mainStack.trailingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.trailingAnchor),
            mainStack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 8),
            mainStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -8),
            contentView.heightAnchor.constraint(greaterThanOrEqualToConstant: 56)
        ])

        separatorInset = UIEdgeInsets(top: 0, left: 64, bottom: 0, right: 16)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func configureCopyButton() {
        copyButton.tintColor = .secondaryLabel
        copyButton.setPreferredSymbolConfiguration(UIImage.SymbolConfiguration(pointSize: 15, weight: .medium), forImageIn: .normal)
        copyButton.setImage(UIImage(systemName: "doc.on.doc"), for: .normal)
        copyButton.accessibilityLabel = NSLocalizedString("Copy link", comment: "")
        copyButton.setContentHuggingPriority(.required, for: .horizontal)
        copyButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        copyButton.addAction(UIAction { [weak self] _ in
            guard let icon = self?.copyButton.imageView else { return }
            if UIAccessibility.isReduceMotionEnabled {
                icon.alpha = 0.72
            } else {
                UIView.animate(withDuration: MotionTokens.Duration.pressDown, delay: 0,
                               options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) {
                    icon.transform = CGAffineTransform(scaleX: 0.86, y: 0.86)
                    icon.alpha = 0.72
                }
            }
        }, for: .touchDown)
        let restore = UIAction { [weak self] _ in
            guard let icon = self?.copyButton.imageView else { return }
            if UIAccessibility.isReduceMotionEnabled {
                icon.transform = .identity
                icon.alpha = 1
            } else {
                UIView.animate(withDuration: 0.20, delay: 0, usingSpringWithDamping: MotionTokens.Spring.tactileDamping,
                               initialSpringVelocity: 0.3, options: [.beginFromCurrentState, .allowUserInteraction]) {
                    icon.transform = .identity
                    icon.alpha = 1
                }
            }
        }
        copyButton.addAction(restore, for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
        copyButton.addAction(UIAction { [weak self] _ in
            self?.onCopy?()
        }, for: .touchUpInside)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        onCopy = nil
        setActionsEnabled(true)
        copyButton.imageView?.layer.removeAllAnimations()
        copyButton.imageView?.transform = .identity
        copyButton.imageView?.alpha = 1
    }

    func setActionsEnabled(_ enabled: Bool) {
        copyButton.isEnabled = enabled
    }

    func configure(_ entry: ChatLinkEntry, index: Int, actionsEnabled: Bool = true, onCopy: (() -> Void)? = nil) {
        self.onCopy = onCopy
        setActionsEnabled(actionsEnabled)

        let symbolName: String
        let tint: UIColor
        if entry.isDownload {
            symbolName = "arrow.down.circle.fill"
            tint = .systemTeal
        } else if entry.isAppScheme {
            let scheme = entry.url.scheme?.lowercased()
            symbolName = scheme == "mailto" ? "envelope.fill" : "phone.fill"
            tint = .systemIndigo
        } else {
            symbolName = "link"
            tint = .systemBlue
        }

        symbolView.image = UIImage(systemName: symbolName)
        symbolView.tintColor = tint
        badgeView.backgroundColor = tint.withAlphaComponent(0.16)
        badgeView.layer.borderColor = tint.withAlphaComponent(0.28).cgColor

        let isAccessibilitySize = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        titleLabel.numberOfLines = isAccessibilitySize ? 0 : 2
        hostLabel.numberOfLines = isAccessibilitySize ? 0 : 1
        titleLabel.text = entry.title
        hostLabel.text = entry.host
        hostLabel.isHidden = entry.host.isEmpty
        downloadBadge.isHidden = !entry.isDownload
        subtitleStack.isHidden = hostLabel.isHidden && downloadBadge.isHidden

        copyButton.isHidden = isAccessibilitySize || onCopy == nil

        accessibilityIdentifier = "chatLinks.item.\(index)"
        let downloadValue = entry.isDownload ? NSLocalizedString("Download", comment: "") : nil
        let actionHint = entry.isDownload
            ? NSLocalizedString("Download", comment: "")
            : NSLocalizedString("Open link", comment: "")
        accessibilityValue = downloadValue
        accessibilityHint = actionHint
        titleLabel.accessibilityValue = downloadValue
        titleLabel.accessibilityHint = actionHint
        accessibilityLabel = entry.host.isEmpty ? entry.title : "\(entry.title), \(entry.host)"
    }
}

@MainActor
final class ChatLinksController: UITableViewController, UISearchResultsUpdating {
    private let entries: [ChatLinkEntry]
    private var visibleEntries: [ChatLinkEntry]
    private var isFiltering = false
    private let onOpen: (ChatLinkEntry) -> Void
    private let onShare: (ChatLinkEntry) -> Void
    private let onCopyFeedback: (() -> Void)?
    private var selected = false
    private var toastView: UIView?
    private var toastAnimator: UIViewPropertyAnimator?
    private var toastGeneration: UInt64 = 0

    init(entries: [ChatLinkEntry],
         onOpen: @escaping (ChatLinkEntry) -> Void,
         onShare: @escaping (ChatLinkEntry) -> Void,
         onCopyFeedback: (() -> Void)? = nil) {
        self.entries = entries
        self.visibleEntries = entries
        self.onOpen = onOpen
        self.onShare = onShare
        self.onCopyFeedback = onCopyFeedback
        super.init(style: .plain)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = NSLocalizedString("Links in chat", comment: "")
        tableView.accessibilityIdentifier = "chatLinks.list"
        tableView.rowHeight = UITableView.automaticDimension
        navigationItem.largeTitleDisplayMode = .never
        tableView.backgroundColor = .systemBackground
        tableView.estimatedRowHeight = 68
        tableView.sectionHeaderTopPadding = 0
        tableView.cellLayoutMarginsFollowReadableWidth = true
        tableView.keyboardDismissMode = .onDrag
        tableView.contentInset = UIEdgeInsets(top: 0, left: 0, bottom: 12, right: 0)
        tableView.register(ChatLinkCell.self, forCellReuseIdentifier: "chatLink")

        if entries.count >= 6 {
            let search = UISearchController(searchResultsController: nil)
            search.searchResultsUpdater = self
            search.obscuresBackgroundDuringPresentation = false
            search.searchBar.placeholder = NSLocalizedString("Search links", comment: "")
            navigationItem.searchController = search
            navigationItem.hidesSearchBarWhenScrolling = false
            definesPresentationContext = true
        }

        navigationItem.rightBarButtonItem = UIBarButtonItem(
            systemItem: .close,
            primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) }
        )
        updateEmptyState()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if let host = navigationController?.view ?? view {
            _ = host.keyboardLayoutGuide
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        toastGeneration &+= 1
        toastAnimator?.stopAnimation(true)
        toastAnimator = nil
        toastView?.removeFromSuperview()
        toastView = nil
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        visibleEntries.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "chatLink", for: indexPath)
        let entry = visibleEntries[indexPath.row]
        (cell as? ChatLinkCell)?.configure(
            entry,
            index: indexPath.row,
            actionsEnabled: !selected
        ) { [weak self] in
            self?.performCopy(entry)
        }
        return cell
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        guard !visibleEntries.isEmpty else { return nil }
        if isFiltering {
            return "\(visibleEntries.count) / \(entries.count)"
        }
        if entries.count == 1 {
            return NSLocalizedString("1 link", comment: "")
        } else {
            return String.localizedStringWithFormat(NSLocalizedString("%d links", comment: ""), entries.count)
        }
    }

    override func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        guard !selected, visibleEntries.indices.contains(indexPath.row) else { return nil }
        let entry = visibleEntries[indexPath.row]
        let copyAction = UIContextualAction(style: .normal, title: NSLocalizedString("Copy", comment: "")) { [weak self] _, _, completion in
            guard let self, !self.selected else {
                completion(false)
                return
            }
            self.performCopy(entry)
            completion(true)
        }
        copyAction.image = UIImage(systemName: "doc.on.doc")
        copyAction.backgroundColor = .systemBlue

        let shareAction = UIContextualAction(style: .normal, title: NSLocalizedString("Share", comment: "")) { [weak self] _, _, completion in
            guard let self, !self.selected else {
                completion(false)
                return
            }
            completion(true)
            self.performShare(entry)
        }
        shareAction.image = UIImage(systemName: "square.and.arrow.up")
        shareAction.backgroundColor = .systemIndigo

        let configuration = UISwipeActionsConfiguration(actions: [shareAction, copyAction])
        configuration.performsFirstActionWithFullSwipe = false
        return configuration
    }

    override func tableView(_ tableView: UITableView, contextMenuConfigurationForRowAt indexPath: IndexPath, point: CGPoint) -> UIContextMenuConfiguration? {
        guard !selected, visibleEntries.indices.contains(indexPath.row) else { return nil }
        let entry = visibleEntries[indexPath.row]
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            let openAction: UIAction
            if entry.isDownload {
                openAction = UIAction(title: NSLocalizedString("Download", comment: ""), image: UIImage(systemName: "arrow.down.circle")) { _ in
                    self?.selectEntry(entry)
                }
            } else {
                openAction = UIAction(title: NSLocalizedString("Open link", comment: ""), image: UIImage(systemName: "safari")) { _ in
                    self?.selectEntry(entry)
                }
            }
            let copyAction = UIAction(title: NSLocalizedString("Copy link", comment: ""), image: UIImage(systemName: "doc.on.doc")) { _ in
                self?.performCopy(entry)
            }
            let shareAction = UIAction(title: NSLocalizedString("Share", comment: ""), image: UIImage(systemName: "square.and.arrow.up")) { _ in
                self?.performShare(entry)
            }
            return UIMenu(children: [openAction, copyAction, shareAction])
        }
    }

    override func tableView(_ tableView: UITableView, willSelectRowAt indexPath: IndexPath) -> IndexPath? {
        guard !selected else { return nil }
        return indexPath
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        guard visibleEntries.indices.contains(indexPath.row) else { return }
        selectEntry(visibleEntries[indexPath.row], deselecting: indexPath)
    }

    func updateSearchResults(for searchController: UISearchController) {
        let query = (searchController.searchBar.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        isFiltering = !query.isEmpty
        visibleEntries = query.isEmpty ? entries : entries.filter {
            $0.title.localizedStandardContains(query) ||
            $0.host.localizedStandardContains(query) ||
            $0.url.absoluteString.localizedStandardContains(query)
        }
        tableView.reloadData()
        updateEmptyState()
    }

    private func setSelectionLocked(_ locked: Bool) {
        selected = locked
        tableView.allowsSelection = !locked
        for cell in tableView.visibleCells {
            (cell as? ChatLinkCell)?.setActionsEnabled(!locked)
        }
    }

    private func dismissSheet(completion: @escaping () -> Void) {
        if let presenter = navigationController?.presentingViewController {
            presenter.dismiss(animated: true, completion: completion)
        } else if presentingViewController != nil {
            dismiss(animated: true, completion: completion)
        } else {
            completion()
        }
    }

    private func selectEntry(_ entry: ChatLinkEntry, deselecting indexPath: IndexPath? = nil) {
        guard !selected else { return }
        setSelectionLocked(true)
        if let indexPath {
            tableView.deselectRow(at: indexPath, animated: true)
        }
        let openHandler = onOpen
        dismissSheet {
            openHandler(entry)
        }
    }

    private func performShare(_ entry: ChatLinkEntry) {
        guard !selected else { return }
        setSelectionLocked(true)
        let shareHandler = onShare
        dismissSheet {
            shareHandler(entry)
        }
    }

    private func performCopy(_ entry: ChatLinkEntry) {
        guard !selected else { return }
        UIPasteboard.general.string = entry.url.absoluteString
        onCopyFeedback?()
        showToast(NSLocalizedString("Link copied.", comment: ""), success: true)
    }

    private func updateEmptyState() {
        guard visibleEntries.isEmpty else {
            if tableView.backgroundView != nil {
                tableView.backgroundView = nil
            }
            return
        }
        guard tableView.backgroundView == nil else { return }

        let container = UIView(frame: tableView.bounds)
        container.accessibilityIdentifier = "chatLinks.empty"
        let iconBadge = UIView()
        iconBadge.backgroundColor = UIColor.label.withAlphaComponent(0.07)
        iconBadge.layer.cornerRadius = 26
        iconBadge.translatesAutoresizingMaskIntoConstraints = false

        let symbolName: String
        let message: String
        if entries.isEmpty {
            symbolName = "link"
            message = NSLocalizedString("No links in this chat.", comment: "")
        } else {
            symbolName = "magnifyingglass"
            message = NSLocalizedString("No matching links", comment: "")
        }

        let icon = UIImageView(image: UIImage(systemName: symbolName))
        icon.tintColor = .secondaryLabel
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 20, weight: .medium)
        icon.translatesAutoresizingMaskIntoConstraints = false
        iconBadge.addSubview(icon)

        let label = UILabel()
        label.text = message
        label.textColor = .secondaryLabel
        label.font = .preferredFont(forTextStyle: .subheadline)
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        label.textAlignment = .center

        let stack = UIStackView(arrangedSubviews: [iconBadge, label])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)

        let visibleArea = UILayoutGuide()
        container.addLayoutGuide(visibleArea)

        tableView.backgroundView = container

        let keyboardHost: UIView
        if let navView = navigationController?.view, container.isDescendant(of: navView) {
            keyboardHost = navView
        } else if container.isDescendant(of: tableView) {
            keyboardHost = tableView
        } else {
            keyboardHost = container
        }

        let visibleTop = visibleArea.topAnchor.constraint(equalTo: container.safeAreaLayoutGuide.topAnchor)
        visibleTop.priority = UILayoutPriority(999)
        let visibleBottom = visibleArea.bottomAnchor.constraint(equalTo: keyboardHost.keyboardLayoutGuide.topAnchor)
        visibleBottom.priority = UILayoutPriority(998)

        let stackCenterY = stack.centerYAnchor.constraint(equalTo: visibleArea.centerYAnchor)
        stackCenterY.priority = UILayoutPriority(750)
        let stackTop = stack.topAnchor.constraint(greaterThanOrEqualTo: visibleArea.topAnchor, constant: 12)
        stackTop.priority = UILayoutPriority(999)
        let stackBottom = stack.bottomAnchor.constraint(lessThanOrEqualTo: visibleArea.bottomAnchor, constant: -12)
        stackBottom.priority = UILayoutPriority(998)

        let leading = stack.leadingAnchor.constraint(greaterThanOrEqualTo: container.layoutMarginsGuide.leadingAnchor, constant: 20)
        let trailing = stack.trailingAnchor.constraint(lessThanOrEqualTo: container.layoutMarginsGuide.trailingAnchor, constant: -20)
        leading.priority = UILayoutPriority(999)
        trailing.priority = UILayoutPriority(999)

        NSLayoutConstraint.activate([
            visibleArea.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            visibleArea.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            visibleTop,
            visibleBottom,
            iconBadge.widthAnchor.constraint(equalToConstant: 52),
            iconBadge.heightAnchor.constraint(equalToConstant: 52),
            icon.centerXAnchor.constraint(equalTo: iconBadge.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: iconBadge.centerYAnchor),
            stack.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            stackCenterY,
            stackTop,
            stackBottom,
            leading,
            trailing
        ])
    }

    private func showToast(_ text: String, success: Bool) {
        guard let container = navigationController?.view ?? view, container.window != nil else { return }
        toastGeneration &+= 1
        let generation = toastGeneration
        toastAnimator?.stopAnimation(true)
        toastAnimator = nil
        toastView?.removeFromSuperview()

        let reduceTransparency = UIAccessibility.isReduceTransparencyEnabled
        let pill = UIVisualEffectView(effect: reduceTransparency ? nil : UIBlurEffect(style: .systemMaterialDark))
        if reduceTransparency {
            pill.backgroundColor = UIColor(white: 0.16, alpha: 1)
        }
        pill.isUserInteractionEnabled = false
        pill.translatesAutoresizingMaskIntoConstraints = false
        pill.layer.cornerRadius = 18
        pill.layer.cornerCurve = .continuous
        pill.clipsToBounds = true
        pill.layer.borderWidth = 1 / max(1, traitCollection.displayScale)
        pill.layer.borderColor = UIColor.white.withAlphaComponent(0.18).cgColor

        let icon = UIImageView(image: UIImage(systemName: success ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"))
        icon.tintColor = success ? .systemGreen : .systemYellow
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .footnote)
        icon.setContentHuggingPriority(.required, for: .horizontal)
        icon.setContentCompressionResistancePriority(.required, for: .horizontal)

        let label = UILabel()
        label.text = text
        label.font = .preferredFont(forTextStyle: .footnote)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .white
        label.numberOfLines = 2

        let stack = UIStackView(arrangedSubviews: [icon, label])
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        pill.contentView.addSubview(stack)
        container.addSubview(pill)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: pill.contentView.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: pill.contentView.trailingAnchor, constant: -14),
            stack.topAnchor.constraint(equalTo: pill.contentView.topAnchor, constant: 10),
            stack.bottomAnchor.constraint(equalTo: pill.contentView.bottomAnchor, constant: -10),
            pill.centerXAnchor.constraint(equalTo: container.safeAreaLayoutGuide.centerXAnchor),
            pill.leadingAnchor.constraint(greaterThanOrEqualTo: container.safeAreaLayoutGuide.leadingAnchor, constant: 20),
            pill.trailingAnchor.constraint(lessThanOrEqualTo: container.safeAreaLayoutGuide.trailingAnchor, constant: -20),
            pill.bottomAnchor.constraint(equalTo: container.keyboardLayoutGuide.topAnchor, constant: -16)
        ])
        toastView = pill
        pill.alpha = 0
        let reduceMotion = UIAccessibility.isReduceMotionEnabled
        if !reduceMotion {
            pill.transform = CGAffineTransform(translationX: 0, y: 10).scaledBy(x: 0.96, y: 0.96)
        }
        let enterAnimator = reduceMotion
            ? MotionTokens.UIKitMotion.easeOutAnimator(duration: MotionTokens.Duration.reducedMotion) {
                pill.alpha = 1
            }
            : MotionTokens.UIKitMotion.springAnimator(duration: MotionTokens.Duration.enterPopup) {
                pill.alpha = 1
                pill.transform = .identity
            }
        let enterID = ObjectIdentifier(enterAnimator)
        enterAnimator.addCompletion { [weak self] _ in
            guard let self, let current = self.toastAnimator, ObjectIdentifier(current) == enterID else { return }
            self.toastAnimator = nil
        }
        toastAnimator = enterAnimator
        enterAnimator.startAnimation()

        if UIAccessibility.isVoiceOverRunning {
            UIAccessibility.post(notification: .announcement, argument: text)
        }
        let delay: TimeInterval = UIAccessibility.isVoiceOverRunning ? 3.5 : 1.8
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, weak pill] in
            guard let self, let pill, self.toastGeneration == generation else { return }
            self.toastAnimator?.stopAnimation(true)
            self.toastAnimator = nil
            let exitReduceMotion = UIAccessibility.isReduceMotionEnabled
            let exitAnimator = MotionTokens.UIKitMotion.easeOutAnimator(
                duration: exitReduceMotion ? MotionTokens.Duration.reducedMotion : MotionTokens.Duration.exitFast
            ) {
                pill.alpha = 0
                if !exitReduceMotion {
                    pill.transform = CGAffineTransform(translationX: 0, y: 6).scaledBy(x: 0.97, y: 0.97)
                }
            }
            let exitID = ObjectIdentifier(exitAnimator)
            exitAnimator.addCompletion { [weak self, weak pill] _ in
                if let self, let current = self.toastAnimator, ObjectIdentifier(current) == exitID {
                    self.toastAnimator = nil
                }
                guard let pill else { return }
                if self?.toastView === pill { self?.toastView = nil }
                pill.removeFromSuperview()
            }
            self.toastAnimator = exitAnimator
            exitAnimator.startAnimation()
        }
    }
}
