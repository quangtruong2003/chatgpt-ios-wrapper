import UIKit

struct ResponseListEntry {
    let index: Int
    let preview: String
    let hasAttachment: Bool
}

@MainActor
final class SentMessageCell: UITableViewCell {
    private let numberLabel = UILabel()
    private let previewLabel = UILabel()
    private let attachmentIcon = UIImageView(image: UIImage(systemName: "paperclip"))

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        let selectedBackground = UIView()
        selectedBackground.backgroundColor = UIColor.label.withAlphaComponent(0.10)
        selectedBackgroundView = selectedBackground
        numberLabel.textColor = .secondaryLabel
        numberLabel.textAlignment = .center
        numberLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        previewLabel.font = .preferredFont(forTextStyle: .body)
        previewLabel.adjustsFontForContentSizeCategory = true
        previewLabel.textColor = .label
        previewLabel.numberOfLines = 2
        previewLabel.lineBreakMode = .byTruncatingTail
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
            numberLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 24),
            stack.leadingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12),
            contentView.heightAnchor.constraint(greaterThanOrEqualToConstant: 48)
        ])
        separatorInset = UIEdgeInsets(top: 0, left: 52, bottom: 0, right: 16)
        numberLabel.isAccessibilityElement = false
        attachmentIcon.isAccessibilityElement = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func configure(_ entry: ResponseListEntry) {
        numberLabel.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(
            for: .monospacedDigitSystemFont(ofSize: 13, weight: .regular))
        numberLabel.text = String(entry.index + 1)
        previewLabel.numberOfLines = traitCollection.preferredContentSizeCategory.isAccessibilityCategory ? 0 : 2
        previewLabel.text = entry.preview.isEmpty
            ? (entry.hasAttachment ? NSLocalizedString("Message with attachments", comment: "") : NSLocalizedString("Sent message", comment: ""))
            : entry.preview
        attachmentIcon.isHidden = !entry.hasAttachment
        accessibilityIdentifier = "responses.item.\(entry.index)"
        accessibilityHint = NSLocalizedString("Jump to sent message", comment: "")
    }
}

@MainActor
final class ResponseListController: UITableViewController, UISearchResultsUpdating {
    private let entries: [ResponseListEntry]
    private var visibleEntries: [ResponseListEntry]
    private let choose: (Int) -> Void
    private var selected = false
    private let clear: () -> Void

    init(entries: [ResponseListEntry], choose: @escaping (Int) -> Void, clear: @escaping () -> Void) {
        self.entries = entries
        self.visibleEntries = entries
        self.choose = choose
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

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if !selected && (isBeingDismissed || navigationController?.isBeingDismissed == true || view.window == nil) {
            clear()
        }
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        visibleEntries.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "sentMessage", for: indexPath)
        (cell as? SentMessageCell)?.configure(visibleEntries[indexPath.row])
        return cell
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        visibleEntries.isEmpty ? nil : NSLocalizedString("Newest first", comment: "")
    }

    func updateSearchResults(for searchController: UISearchController) {
        let query = (searchController.searchBar.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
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
        guard !selected, visibleEntries.indices.contains(indexPath.row) else { return }
        selected = true
        tableView.deselectRow(at: indexPath, animated: true)
        let index = visibleEntries[indexPath.row].index
        let action = choose
        action(index)
        if let presenter = navigationController?.presentingViewController {
            presenter.dismiss(animated: true)
        } else {
            dismiss(animated: true)
        }
    }
}
