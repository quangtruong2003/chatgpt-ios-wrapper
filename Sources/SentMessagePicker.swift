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
    private let numberLabel = SentMessageBadgeLabel()
    private let previewLabel = UILabel()
    private let attachmentIcon = UIImageView(image: UIImage(systemName: "paperclip"))

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        let selectedBackground = UIView()
        selectedBackground.backgroundColor = UIColor.label.withAlphaComponent(0.10)
        selectedBackgroundView = selectedBackground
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
        let stack = UIStackView(arrangedSubviews: [numberLabel, previewLabel, attachmentIcon])
        stack.axis = .horizontal
        stack.alignment = .firstBaseline
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            numberLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 28),
            numberLabel.heightAnchor.constraint(greaterThanOrEqualToConstant: 22),
            stack.leadingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12),
            contentView.heightAnchor.constraint(greaterThanOrEqualToConstant: 48)
        ])
        separatorInset = UIEdgeInsets(top: 0, left: 56, bottom: 0, right: 16)
        numberLabel.isAccessibilityElement = false
        attachmentIcon.isAccessibilityElement = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func configure(_ entry: ResponseListEntry, isActive: Bool = false) {
        numberLabel.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(
            for: .monospacedDigitSystemFont(ofSize: 13, weight: isActive ? .semibold : .regular))
        numberLabel.text = String(entry.index + 1)
        numberLabel.textColor = isActive ? .systemBlue : .secondaryLabel
        numberLabel.backgroundColor = isActive ? UIColor.systemBlue.withAlphaComponent(0.16) : .clear
        previewLabel.numberOfLines = traitCollection.preferredContentSizeCategory.isAccessibilityCategory ? 0 : 2
        previewLabel.text = entry.preview.isEmpty
            ? (entry.hasAttachment ? NSLocalizedString("Message with attachments", comment: "") : NSLocalizedString("Sent message", comment: ""))
            : entry.preview
        attachmentIcon.isHidden = !entry.hasAttachment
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
    private var toastGeneration: UInt64 = 0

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
        (cell as? SentMessageCell)?.configure(entry, isActive: entry.index == activeIndex)
        return cell
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        guard !visibleEntries.isEmpty else { return nil }
        if isFiltering {
            return "\(visibleEntries.count) / \(entries.count)"
        }
        return "\(NSLocalizedString("Newest first", comment: "")) · \(entries.count)"
    }

    override func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        guard visibleEntries.indices.contains(indexPath.row) else { return nil }
        let entry = visibleEntries[indexPath.row]
        guard !entry.preview.isEmpty else { return nil }
        var actions: [UIContextualAction] = []
        if copyEntry != nil {
            let copyAction = UIContextualAction(style: .normal, title: NSLocalizedString("Copy", comment: "")) { [weak self] _, _, completion in
                self?.performCopy(entry.index)
                completion(true)
            }
            copyAction.image = UIImage(systemName: "doc.on.doc")
            copyAction.backgroundColor = .systemBlue
            actions.append(copyAction)
        }
        if insertEntry != nil {
            let insertAction = UIContextualAction(style: .normal, title: NSLocalizedString("Insert", comment: "")) { [weak self] _, _, completion in
                self?.performInsert(entry.index)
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
        guard visibleEntries.indices.contains(indexPath.row) else { return nil }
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
        copyEntry?(entryIndex) { [weak self] success, message in
            self?.showToast(message, success: success)
        }
    }

    private func performInsert(_ entryIndex: Int) {
        guard !selected, !isInserting, let insertEntry else { return }
        isInserting = true
        insertEntry(entryIndex) { [weak self] success, message, afterDismiss in
            guard let self else { return }
            self.isInserting = false
            guard self.view.window != nil else { return }
            guard success else {
                self.showToast(message, success: false)
                return
            }
            guard !self.selected else { return }
            self.selected = true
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
            pill.transform = CGAffineTransform(translationX: 0, y: 8)
        }
        UIView.animate(withDuration: reduceMotion ? 0.12 : 0.20, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
            pill.alpha = 1
            pill.transform = .identity
        }
        if UIAccessibility.isVoiceOverRunning {
            UIAccessibility.post(notification: .announcement, argument: text)
        }
        let delay: TimeInterval = UIAccessibility.isVoiceOverRunning ? 3.5 : 1.8
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, weak pill] in
            guard let self, let pill, self.toastGeneration == generation else { return }
            UIView.animate(withDuration: reduceMotion ? 0.12 : 0.18, delay: 0, options: [.curveEaseIn, .allowUserInteraction], animations: {
                pill.alpha = 0
            }, completion: { _ in
                if self.toastView === pill { self.toastView = nil }
                pill.removeFromSuperview()
            })
        }
    }

    func updateSearchResults(for searchController: UISearchController) {
        let query = (searchController.searchBar.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        isFiltering = !query.isEmpty
        visibleEntries = query.isEmpty ? entries : entries.filter {
            $0.preview.localizedStandardContains(query) || String($0.index + 1) == query
        }
        tableView.reloadData()
        if visibleEntries.isEmpty {
            let label = UILabel()
            label.text = NSLocalizedString("No matching messages", comment: "")
            label.textColor = .secondaryLabel
            label.font = .preferredFont(forTextStyle: .body)
            label.adjustsFontForContentSizeCategory = true
            label.numberOfLines = 0
            label.textAlignment = .center
            tableView.backgroundView = label
        } else {
            tableView.backgroundView = nil
        }
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        guard visibleEntries.indices.contains(indexPath.row) else { return }
        selectEntry(entryIndex: visibleEntries[indexPath.row].index, deselecting: indexPath)
    }

    private func selectEntry(entryIndex: Int, deselecting indexPath: IndexPath? = nil) {
        guard !selected, !isInserting else { return }
        selected = true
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
