import UIKit

struct ResponseListEntry {
    let index: Int
    let preview: String
    let hasAttachment: Bool
}

private final class SentMessageBadgeLabel: UILabel {
    private let contentInsets = UIEdgeInsets(top: 2, left: 6, bottom: 2, right: 6)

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
}

@MainActor
final class SentMessageCell: UITableViewCell {
    private let activeBar = UIView()
    private let numberLabel = SentMessageBadgeLabel()
    private let previewLabel = UILabel()
    private let attachmentIcon = UIImageView(image: UIImage(systemName: "paperclip"))
    private let insertButton = UIButton(type: .system)
    private let copyButton = UIButton(type: .system)
    private let actionsStack = UIStackView()
    private var onInsert: (() -> Void)?
    private var onCopy: (() -> Void)?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        let selectedBackground = UIView()
        selectedBackground.backgroundColor = UIColor.label.withAlphaComponent(0.10)
        selectedBackgroundView = selectedBackground

        activeBar.backgroundColor = .systemBlue
        activeBar.layer.cornerRadius = 1.5
        activeBar.layer.cornerCurve = .continuous
        activeBar.translatesAutoresizingMaskIntoConstraints = false
        activeBar.isHidden = true
        activeBar.isAccessibilityElement = false
        contentView.addSubview(activeBar)

        numberLabel.adjustsFontForContentSizeCategory = true
        numberLabel.textColor = .secondaryLabel
        numberLabel.textAlignment = .center
        numberLabel.layer.cornerRadius = 6
        numberLabel.layer.cornerCurve = .continuous
        numberLabel.layer.masksToBounds = true
        numberLabel.setContentHuggingPriority(.required, for: .horizontal)
        numberLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        previewLabel.font = .preferredFont(forTextStyle: .body)
        previewLabel.adjustsFontForContentSizeCategory = true
        previewLabel.textColor = .label
        previewLabel.numberOfLines = 2
        previewLabel.lineBreakMode = .byTruncatingTail
        previewLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)

        attachmentIcon.tintColor = .secondaryLabel
        attachmentIcon.contentMode = .scaleAspectFit
        attachmentIcon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .footnote)
        attachmentIcon.setContentHuggingPriority(.required, for: .horizontal)

        configureActionButton(
            insertButton,
            symbol: "text.append",
            tint: .systemIndigo,
            label: NSLocalizedString("Insert in composer", comment: "")
        ) { [weak self] in
            self?.onInsert?()
        }
        configureActionButton(
            copyButton,
            symbol: "doc.on.doc",
            tint: .secondaryLabel,
            label: NSLocalizedString("Copy", comment: "")
        ) { [weak self] in
            self?.onCopy?()
        }

        actionsStack.axis = .horizontal
        actionsStack.alignment = .center
        actionsStack.spacing = 0
        actionsStack.addArrangedSubview(insertButton)
        actionsStack.addArrangedSubview(copyButton)
        actionsStack.setContentHuggingPriority(.required, for: .horizontal)
        actionsStack.setContentCompressionResistancePriority(.required, for: .horizontal)

        let stack = UIStackView(arrangedSubviews: [numberLabel, previewLabel, attachmentIcon, actionsStack])
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)

        let activeBarTrailing = activeBar.trailingAnchor.constraint(
            equalTo: contentView.layoutMarginsGuide.leadingAnchor,
            constant: -6
        )
        activeBarTrailing.priority = UILayoutPriority(999)
        let insertWidth = insertButton.widthAnchor.constraint(equalToConstant: 44)
        let insertHeight = insertButton.heightAnchor.constraint(equalToConstant: 44)
        let copyWidth = copyButton.widthAnchor.constraint(equalToConstant: 44)
        let copyHeight = copyButton.heightAnchor.constraint(equalToConstant: 44)
        for constraint in [insertWidth, insertHeight, copyWidth, copyHeight] {
            constraint.priority = UILayoutPriority(999)
        }

        NSLayoutConstraint.activate([
            activeBar.leadingAnchor.constraint(greaterThanOrEqualTo: contentView.leadingAnchor, constant: 3),
            activeBarTrailing,
            activeBar.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 8),
            activeBar.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -8),
            activeBar.widthAnchor.constraint(equalToConstant: 3),

            numberLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 28),
            numberLabel.heightAnchor.constraint(greaterThanOrEqualToConstant: 22),

            insertWidth,
            insertHeight,
            copyWidth,
            copyHeight,

            stack.leadingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -8),
            contentView.heightAnchor.constraint(greaterThanOrEqualToConstant: 52)
        ])
        separatorInset = UIEdgeInsets(top: 0, left: 54, bottom: 0, right: 16)
        numberLabel.isAccessibilityElement = false
        attachmentIcon.isAccessibilityElement = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func configureActionButton(_ button: UIButton, symbol: String, tint: UIColor,
                                       label: String, action: @escaping () -> Void) {
        button.tintColor = tint
        button.setPreferredSymbolConfiguration(UIImage.SymbolConfiguration(pointSize: 15, weight: .medium), forImageIn: .normal)
        button.setImage(UIImage(systemName: symbol), for: .normal)
        button.accessibilityLabel = label
        button.addAction(UIAction { [weak button] _ in
            guard let icon = button?.imageView else { return }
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
        let restore = UIAction { [weak button] _ in
            guard let icon = button?.imageView else { return }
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
        button.addAction(restore, for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        onInsert = nil
        onCopy = nil
        setActionsEnabled(true)
        for button in [insertButton, copyButton] {
            button.imageView?.layer.removeAllAnimations()
            button.imageView?.transform = .identity
            button.imageView?.alpha = 1
        }
    }

    func setActionsEnabled(_ enabled: Bool) {
        insertButton.isEnabled = enabled
        copyButton.isEnabled = enabled
    }

    func configure(_ entry: ResponseListEntry, isActive: Bool = false,
                   actionsEnabled: Bool = true,
                   onInsert: (() -> Void)? = nil, onCopy: (() -> Void)? = nil) {
        self.onInsert = onInsert
        self.onCopy = onCopy
        setActionsEnabled(actionsEnabled)
        activeBar.isHidden = !isActive
        backgroundColor = isActive ? UIColor.systemBlue.withAlphaComponent(0.08) : .clear
        numberLabel.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(
            for: .monospacedDigitSystemFont(ofSize: 13, weight: isActive ? .semibold : .regular))
        numberLabel.text = String(entry.index + 1)
        numberLabel.textColor = isActive ? .systemBlue : .secondaryLabel
        numberLabel.backgroundColor = isActive ? UIColor.systemBlue.withAlphaComponent(0.18) : UIColor.label.withAlphaComponent(0.06)
        let isAccessibilitySize = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        previewLabel.numberOfLines = isAccessibilitySize ? 0 : 2
        previewLabel.text = entry.preview.isEmpty
            ? (entry.hasAttachment ? NSLocalizedString("Message with attachments", comment: "") : NSLocalizedString("Sent message", comment: ""))
            : entry.preview
        attachmentIcon.isHidden = !entry.hasAttachment

        let showInline = !isAccessibilitySize && !entry.preview.isEmpty
        insertButton.isHidden = !(showInline && onInsert != nil)
        copyButton.isHidden = !(showInline && onCopy != nil)
        actionsStack.isHidden = insertButton.isHidden && copyButton.isHidden

        let activeValue = isActive ? NSLocalizedString("Current", comment: "") : nil
        let jumpHint = NSLocalizedString("Jump to sent message", comment: "")
        accessibilityIdentifier = "responses.item.\(entry.index)"
        accessibilityValue = activeValue
        accessibilityHint = jumpHint
        previewLabel.accessibilityValue = activeValue
        previewLabel.accessibilityHint = jumpHint
    }
}

@MainActor
final class ResponseListController: UITableViewController, UISearchResultsUpdating {
    private let entries: [ResponseListEntry]
    private let activeIndex: Int?
    private var visibleEntries: [ResponseListEntry]
    private var isFiltering = false
    private var didScrollToActive = false
    private let choose: (Int) -> Void
    private let copyEntry: ((Int, @escaping (Bool, String) -> Void) -> Void)?
    private let insertEntry: ((Int, @escaping (Bool, String, (() -> Void)?) -> Void) -> Void)?
    private var selected = false
    private var isInserting = false
    private let clear: () -> Void
    private var toastView: UIView?
    private var toastAnimator: UIViewPropertyAnimator?
    private var toastGeneration: UInt64 = 0
    private var jumpToCurrentItem: UIBarButtonItem?
    private var savedRightBarButtonItem: UIBarButtonItem?
    private var insertingSpinnerItem: UIBarButtonItem?

    init(entries: [ResponseListEntry], activeIndex: Int? = nil,
         choose: @escaping (Int) -> Void, copy: ((Int, @escaping (Bool, String) -> Void) -> Void)? = nil,
         insert: ((Int, @escaping (Bool, String, (() -> Void)?) -> Void) -> Void)? = nil,
         clear: @escaping () -> Void) {
        self.entries = entries
        self.activeIndex = activeIndex
        self.visibleEntries = entries
        self.choose = choose
        self.copyEntry = copy
        self.insertEntry = insert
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
        tableView.cellLayoutMarginsFollowReadableWidth = true
        tableView.keyboardDismissMode = .onDrag
        tableView.contentInset = UIEdgeInsets(top: 0, left: 0, bottom: 12, right: 0)
        tableView.register(SentMessageCell.self, forCellReuseIdentifier: "sentMessage")
        if entries.count >= 8 {
            let search = UISearchController(searchResultsController: nil)
            search.searchResultsUpdater = self
            search.obscuresBackgroundDuringPresentation = false
            search.searchBar.placeholder = NSLocalizedString("Search sent messages", comment: "")
            navigationItem.searchController = search
            navigationItem.hidesSearchBarWhenScrolling = false
            definesPresentationContext = true

            if activeIndex != nil {
                let jumpCurrent = UIBarButtonItem(
                    image: UIImage(systemName: "scope"),
                    primaryAction: UIAction { [weak self] _ in self?.scrollToActiveRow(animated: true) }
                )
                jumpCurrent.accessibilityLabel = NSLocalizedString("Jump to current", comment: "")
                jumpToCurrentItem = jumpCurrent
                navigationItem.leftBarButtonItem = jumpCurrent
                updateJumpToCurrentAvailability()
            }
        }
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // Pre-warm the persistent host keyboardLayoutGuide before search opens the keyboard
        // so empty-search centering reflects the active keyboard immediately on first render.
        if let host = navigationController?.view ?? view {
            _ = host.keyboardLayoutGuide
        }
    }

    private func updateJumpToCurrentAvailability() {
        guard let jumpToCurrentItem else { return }
        if let activeIndex {
            jumpToCurrentItem.isEnabled = visibleEntries.contains(where: { $0.index == activeIndex })
        } else {
            jumpToCurrentItem.isEnabled = false
        }
    }

    private func scrollToActiveRow(animated: Bool) {
        guard let activeIndex,
              let row = visibleEntries.firstIndex(where: { $0.index == activeIndex }),
              tableView.numberOfRows(inSection: 0) > row else { return }
        tableView.scrollToRow(
            at: IndexPath(row: row, section: 0),
            at: .middle,
            animated: animated && !UIAccessibility.isReduceMotionEnabled
        )
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard !didScrollToActive, entries.count >= 8, tableView.bounds.height > 0,
              tableView.numberOfRows(inSection: 0) == visibleEntries.count else { return }
        didScrollToActive = true
        guard let activeIndex,
              let row = visibleEntries.firstIndex(where: { $0.index == activeIndex }),
              row > 0 else { return }
        tableView.scrollToRow(at: IndexPath(row: row, section: 0), at: .middle, animated: false)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        toastGeneration &+= 1
        toastAnimator?.stopAnimation(true)
        toastAnimator = nil
        toastView?.removeFromSuperview()
        toastView = nil
        if !selected && (isBeingDismissed || navigationController?.isBeingDismissed == true || view.window == nil) {
            clear()
        }
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        visibleEntries.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "sentMessage", for: indexPath)
        let entry = visibleEntries[indexPath.row]
        let insertHandler: (() -> Void)? = insertEntry != nil ? { [weak self] in
            self?.performInsert(entry.index)
        } : nil
        let copyHandler: (() -> Void)? = copyEntry != nil ? { [weak self] in
            self?.performCopy(entry.index)
        } : nil
        (cell as? SentMessageCell)?.configure(
            entry,
            isActive: entry.index == activeIndex,
            actionsEnabled: !selected && !isInserting,
            onInsert: insertHandler,
            onCopy: copyHandler
        )
        return cell
    }

    private func updateInsertionInteractionState() {
        let enabled = !selected && !isInserting
        tableView.allowsSelection = enabled
        for cell in tableView.visibleCells {
            (cell as? SentMessageCell)?.setActionsEnabled(enabled)
        }
        if isInserting {
            if insertingSpinnerItem == nil {
                savedRightBarButtonItem = navigationItem.rightBarButtonItem
                let spinner = UIActivityIndicatorView(style: .medium)
                spinner.hidesWhenStopped = false
                spinner.startAnimating()
                let item = UIBarButtonItem(customView: spinner)
                insertingSpinnerItem = item
                navigationItem.rightBarButtonItem = item
            }
        } else if let spinnerItem = insertingSpinnerItem {
            (spinnerItem.customView as? UIActivityIndicatorView)?.stopAnimating()
            if navigationItem.rightBarButtonItem === spinnerItem {
                navigationItem.rightBarButtonItem = savedRightBarButtonItem
            }
            savedRightBarButtonItem = nil
            insertingSpinnerItem = nil
        }
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        guard !visibleEntries.isEmpty else { return nil }
        if isFiltering {
            return "\(visibleEntries.count) / \(entries.count)"
        }
        return "\(NSLocalizedString("Newest first", comment: "")) · \(entries.count)"
    }

    override func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        guard !selected, !isInserting, visibleEntries.indices.contains(indexPath.row) else { return nil }
        let entry = visibleEntries[indexPath.row]
        guard !entry.preview.isEmpty else { return nil }
        var actions: [UIContextualAction] = []
        if copyEntry != nil {
            let copyAction = UIContextualAction(style: .normal, title: NSLocalizedString("Copy", comment: "")) { [weak self] _, _, completion in
                guard let self, !self.selected, !self.isInserting else {
                    completion(false)
                    return
                }
                self.performCopy(entry.index)
                completion(true)
            }
            copyAction.image = UIImage(systemName: "doc.on.doc")
            copyAction.backgroundColor = .systemBlue
            actions.append(copyAction)
        }
        if insertEntry != nil {
            let insertAction = UIContextualAction(style: .normal, title: NSLocalizedString("Insert", comment: "")) { [weak self] _, _, completion in
                guard let self, !self.selected, !self.isInserting else {
                    completion(false)
                    return
                }
                self.performInsert(entry.index)
                completion(true)
            }
            insertAction.image = UIImage(systemName: "text.append")
            insertAction.backgroundColor = .systemIndigo
            actions.append(insertAction)
        }
        guard !actions.isEmpty else { return nil }
        let configuration = UISwipeActionsConfiguration(actions: actions)
        configuration.performsFirstActionWithFullSwipe = false
        return configuration
    }

    override func tableView(_ tableView: UITableView, contextMenuConfigurationForRowAt indexPath: IndexPath, point: CGPoint) -> UIContextMenuConfiguration? {
        guard !selected, !isInserting, visibleEntries.indices.contains(indexPath.row) else { return nil }
        let entry = visibleEntries[indexPath.row]
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            var actions: [UIAction] = [
                UIAction(title: NSLocalizedString("Jump to sent message", comment: ""), image: UIImage(systemName: "arrow.turn.down.right")) { _ in
                    self?.selectEntry(entryIndex: entry.index)
                }
            ]
            if self?.insertEntry != nil, !entry.preview.isEmpty {
                actions.append(UIAction(title: NSLocalizedString("Insert in composer", comment: ""), image: UIImage(systemName: "text.append")) { _ in
                    self?.performInsert(entry.index)
                })
            }
            if self?.copyEntry != nil, !entry.preview.isEmpty {
                actions.append(UIAction(title: NSLocalizedString("Copy", comment: ""), image: UIImage(systemName: "doc.on.doc")) { _ in
                    self?.performCopy(entry.index)
                })
            }
            return UIMenu(children: actions)
        }
    }

    private func performCopy(_ entryIndex: Int) {
        guard !selected, !isInserting else { return }
        copyEntry?(entryIndex) { [weak self] success, message in
            guard let self, !self.selected, self.view.window != nil else { return }
            self.showToast(message, success: success)
        }
    }

    private func performInsert(_ entryIndex: Int) {
        guard !selected, !isInserting, let insertEntry else { return }
        isInserting = true
        updateInsertionInteractionState()
        insertEntry(entryIndex) { [weak self] success, message, afterDismiss in
            guard let self else { return }
            self.isInserting = false
            guard self.view.window != nil else {
                self.updateInsertionInteractionState()
                return
            }
            guard success else {
                self.updateInsertionInteractionState()
                self.showToast(message, success: false)
                return
            }
            guard !self.selected else { return }
            self.selected = true
            self.updateInsertionInteractionState()
            self.clear()
            if let presenter = self.navigationController?.presentingViewController {
                presenter.dismiss(animated: true) { afterDismiss?() }
            } else {
                self.dismiss(animated: true) { afterDismiss?() }
            }
        }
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

    private func showEmptySearchView() {
        let container = UIView(frame: tableView.bounds)
        let iconBadge = UIView()
        iconBadge.backgroundColor = UIColor.label.withAlphaComponent(0.07)
        iconBadge.layer.cornerRadius = 26
        iconBadge.translatesAutoresizingMaskIntoConstraints = false

        let icon = UIImageView(image: UIImage(systemName: "magnifyingglass"))
        icon.tintColor = .secondaryLabel
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 20, weight: .medium)
        icon.translatesAutoresizingMaskIntoConstraints = false
        iconBadge.addSubview(icon)

        let label = UILabel()
        label.text = NSLocalizedString("No matching messages", comment: "")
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

    func updateSearchResults(for searchController: UISearchController) {
        let query = (searchController.searchBar.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        isFiltering = !query.isEmpty
        visibleEntries = query.isEmpty ? entries : entries.filter {
            $0.preview.localizedStandardContains(query) || String($0.index + 1) == query
        }
        updateJumpToCurrentAvailability()
        tableView.reloadData()
        if visibleEntries.isEmpty {
            if tableView.backgroundView == nil {
                showEmptySearchView()
            }
        } else if tableView.backgroundView != nil {
            tableView.backgroundView = nil
        }
    }

    override func tableView(_ tableView: UITableView, willSelectRowAt indexPath: IndexPath) -> IndexPath? {
        guard !selected, !isInserting else { return nil }
        return indexPath
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        guard visibleEntries.indices.contains(indexPath.row) else { return }
        selectEntry(entryIndex: visibleEntries[indexPath.row].index, deselecting: indexPath)
    }

    private func selectEntry(entryIndex: Int, deselecting indexPath: IndexPath? = nil) {
        guard !selected, !isInserting else { return }
        selected = true
        updateInsertionInteractionState()
        if let indexPath {
            tableView.deselectRow(at: indexPath, animated: true)
        }
        let action = choose
        action(entryIndex)
        if let presenter = navigationController?.presentingViewController {
            presenter.dismiss(animated: true)
        } else {
            dismiss(animated: true)
        }
    }
}
