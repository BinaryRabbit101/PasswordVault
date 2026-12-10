import UIKit
import UniformTypeIdentifiers

/// The AutoFill picker (owner decisions, docs/ios-app.md): logins for this site first, then
/// every login, with search. Tapping a row fills it. Each row also has copy-username and
/// copy-password on the left and edit on the right; copying keeps the sheet open and says so at the top.
final class CredentialListViewController: UIViewController, UITableViewDataSource, UITableViewDelegate, UISearchResultsUpdating {
    enum Mode {
        case password
        case oneTimeCode
    }

    var onPick: ((VaultCredential) -> Void)?
    var onCancel: (() -> Void)?

    private let mode: Mode
    private let services: [String]
    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private let searchController = UISearchController(searchResultsController: nil)
    private let spinner = UIActivityIndicatorView(style: .large)
    private let emptyLabel = UILabel()
    private let toast = PaddedLabel()
    private var toastTimer: Timer?

    private var suggested: [VaultIdentity] = []
    private var all: [VaultIdentity] = []
    private var busy = false

    private var query: String {
        (searchController.searchBar.text ?? "").trimmingCharacters(in: .whitespaces).lowercased()
    }

    /// Sections on screen: suggestions only while not searching.
    private var sections: [(title: String, rows: [VaultIdentity])] {
        if query.isEmpty {
            let suggestedIds = Set(suggested.map { $0.id })
            var result: [(title: String, rows: [VaultIdentity])] = []
            if !suggested.isEmpty { result.append((title: "For this site", rows: suggested)) }
            let rest = all.filter { !suggestedIds.contains($0.id) }
            if !rest.isEmpty { result.append((title: "All logins", rows: rest)) }
            return result
        }
        let matches = all.filter { identity in
            identity.name.lowercased().contains(query)
                || (identity.username ?? "").lowercased().contains(query)
                || identity.domains.contains { $0.contains(query) }
        }
        return matches.isEmpty ? [] : [(title: "Results", rows: matches)]
    }

    init(mode: Mode, services: [String]) {
        self.mode = mode
        self.services = services
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = mode == .password ? "Corgi Vault" : "One-time codes"
        view.backgroundColor = .systemGroupedBackground

        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in
            self?.onCancel?()
        })

        searchController.searchResultsUpdater = self
        searchController.obscuresBackgroundDuringPresentation = false
        searchController.searchBar.placeholder = "Search logins"
        navigationItem.searchController = searchController
        navigationItem.hidesSearchBarWhenScrolling = false

        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(CredentialCell.self, forCellReuseIdentifier: CredentialCell.reuseId)
        tableView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tableView)

        emptyLabel.numberOfLines = 0
        emptyLabel.textAlignment = .center
        emptyLabel.textColor = .secondaryLabel
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyLabel.isHidden = true
        view.addSubview(emptyLabel)

        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.hidesWhenStopped = true
        view.addSubview(spinner)

        // One-line confirmation at the TOP of the sheet (bottom toasts hide buttons).
        toast.font = .preferredFont(forTextStyle: .subheadline)
        toast.textColor = .white
        toast.backgroundColor = UIColor.black.withAlphaComponent(0.85)
        toast.layer.cornerRadius = 10
        toast.clipsToBounds = true
        toast.numberOfLines = 1
        toast.textAlignment = .center
        toast.alpha = 0
        toast.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(toast)

        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            emptyLabel.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
            spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor),
            toast.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            toast.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            toast.leadingAnchor.constraint(greaterThanOrEqualTo: view.layoutMarginsGuide.leadingAnchor),
        ])

        load()
    }

    private func load() {
        spinner.startAnimating()
        Task {
            do {
                var everything = try await VaultAPI.identities()
                var forSite = (try? await VaultAPI.search(services)) ?? []
                if mode == .oneTimeCode {
                    everything = everything.filter { $0.hasTotp }
                    forSite = forSite.filter { $0.hasTotp }
                } else {
                    everything = everything.filter { $0.hasPassword }
                    forSite = forSite.filter { $0.hasPassword }
                }
                all = everything
                suggested = forSite
                spinner.stopAnimating()
                reload()
            } catch {
                spinner.stopAnimating()
                showEmpty(error.localizedDescription)
            }
        }
    }

    private func reload() {
        tableView.reloadData()
        if sections.isEmpty {
            showEmpty(query.isEmpty ? "No logins in the vault yet." : "No logins match “\(query)”.")
        } else {
            emptyLabel.isHidden = true
        }
    }

    private func showEmpty(_ message: String) {
        emptyLabel.text = message
        emptyLabel.isHidden = false
    }

    // MARK: - Edit

    private func edit(_ identity: VaultIdentity) {
        let editor = EditLoginViewController(id: identity.id, name: identity.name, canFill: mode == .password)
        editor.onSavedAndFill = { [weak self] in
            guard let self = self else { return }
            IdentitySync.refreshQuietly()
            // Back on the list first, so a failed fill can say why.
            self.navigationController?.popViewController(animated: true)
            self.load()
            self.pick(identity)
        }
        editor.onSaved = { [weak self] in
            guard let self = self else { return }
            self.navigationController?.popViewController(animated: true)
            self.showToast("Saved")
            self.load()
            // A changed username or site also changes what the QuickType bar offers.
            IdentitySync.refreshQuietly()
        }
        navigationController?.pushViewController(editor, animated: true)
    }

    // MARK: - Fill and copy

    private func pick(_ identity: VaultIdentity) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let credential = try await VaultAPI.credential(id: identity.id)
                onPick?(credential)
            } catch {
                showToast(error.localizedDescription)
            }
        }
    }

    private func copyUsername(_ identity: VaultIdentity) {
        guard let username = identity.username else { return }
        copy(username)
        showToast("Username copied")
    }

    /// The list never carries passwords, so this one is fetched live.
    private func copyPassword(_ identity: VaultIdentity) {
        Task {
            do {
                let credential = try await VaultAPI.credential(id: identity.id)
                guard let password = credential.password else {
                    showToast("This login has no password")
                    return
                }
                copy(password)
                showToast("Password copied")
            } catch {
                showToast(error.localizedDescription)
            }
        }
    }

    private func copy(_ value: String) {
        UIPasteboard.general.setItems(
            [[UTType.utf8PlainText.identifier: value]],
            options: [
                .localOnly: true,
                .expirationDate: Date().addingTimeInterval(VaultConfig.clipboardSeconds),
            ]
        )
    }

    private func showToast(_ message: String) {
        toast.text = message
        toastTimer?.invalidate()
        UIView.animate(withDuration: 0.2) { self.toast.alpha = 1 }
        toastTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: false) { [weak self] _ in
            UIView.animate(withDuration: 0.3) { self?.toast.alpha = 0 }
        }
    }

    // MARK: - Table

    func numberOfSections(in tableView: UITableView) -> Int {
        sections.count
    }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        sections[section].title
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        sections[section].rows.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: CredentialCell.reuseId, for: indexPath) as! CredentialCell
        let identity = sections[indexPath.section].rows[indexPath.row]
        cell.configure(with: identity)
        cell.onCopyUsername = { [weak self] in self?.copyUsername(identity) }
        cell.onCopyPassword = { [weak self] in self?.copyPassword(identity) }
        cell.onEdit = { [weak self] in self?.edit(identity) }
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        pick(sections[indexPath.section].rows[indexPath.row])
    }

    func updateSearchResults(for searchController: UISearchController) {
        reload()
    }
}

/// Copy username, copy password | name + username | edit icon. The copy buttons wear the web
/// list's icons and captions (resources/js/components/vault/ItemRow.vue).
final class CredentialCell: UITableViewCell {
    static let reuseId = "CredentialCell"

    var onCopyUsername: (() -> Void)?
    var onCopyPassword: (() -> Void)?
    var onEdit: (() -> Void)?

    private let usernameButton = UIButton(type: .system)
    private let passwordButton = UIButton(type: .system)
    private let editButton = UIButton(type: .system)
    private let nameLabel = UILabel()
    private let detailLabel = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)

        usernameButton.configuration = Self.captioned("Username", icon: "doc.on.doc")
        usernameButton.accessibilityLabel = "Copy username"
        usernameButton.addAction(UIAction { [weak self] _ in self?.onCopyUsername?() }, for: .primaryActionTriggered)

        passwordButton.configuration = Self.captioned("Password", icon: "key")
        passwordButton.accessibilityLabel = "Copy password"
        passwordButton.addAction(UIAction { [weak self] _ in self?.onCopyPassword?() }, for: .primaryActionTriggered)

        editButton.setImage(UIImage(systemName: "square.and.pencil"), for: .normal)
        editButton.accessibilityLabel = "Edit"
        editButton.addAction(UIAction { [weak self] _ in self?.onEdit?() }, for: .primaryActionTriggered)

        nameLabel.font = .preferredFont(forTextStyle: .body)
        detailLabel.font = .preferredFont(forTextStyle: .footnote)
        detailLabel.textColor = .secondaryLabel

        let labels = UIStackView(arrangedSubviews: [nameLabel, detailLabel])
        labels.axis = .vertical
        labels.spacing = 2

        let row = UIStackView(arrangedSubviews: [usernameButton, passwordButton, labels, editButton])
        row.axis = .horizontal
        row.spacing = 8
        row.setCustomSpacing(0, after: usernameButton)
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)

        for button in [usernameButton, passwordButton, editButton] {
            button.setContentHuggingPriority(.required, for: .horizontal)
            button.widthAnchor.constraint(equalToConstant: button === editButton ? 44 : 54).isActive = true
            button.heightAnchor.constraint(equalToConstant: 44).isActive = true
        }

        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 4),
            row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -4),
            row.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 4),
            row.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -4),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    private static func captioned(_ caption: String, icon: String) -> UIButton.Configuration {
        var style = UIButton.Configuration.plain()
        style.image = UIImage(systemName: icon)
        style.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 16)
        style.imagePlacement = .top
        style.imagePadding = 3
        style.contentInsets = .zero
        style.titleLineBreakMode = .byTruncatingTail
        style.attributedTitle = AttributedString(caption, attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 10)]))
        return style
    }

    func configure(with identity: VaultIdentity) {
        nameLabel.text = identity.name
        detailLabel.text = identity.username ?? identity.domains.first ?? ""
        // Keep the icons' space so rows line up; just hide what can't be copied.
        usernameButton.alpha = identity.username == nil ? 0 : 1
        usernameButton.isEnabled = identity.username != nil
        passwordButton.alpha = identity.hasPassword ? 1 : 0
        passwordButton.isEnabled = identity.hasPassword
    }
}

/// A label with room around its text, for the top-of-sheet confirmation.
final class PaddedLabel: UILabel {
    private let insets = UIEdgeInsets(top: 8, left: 14, bottom: 8, right: 14)

    override func drawText(in rect: CGRect) {
        super.drawText(in: rect.inset(by: insets))
    }

    override var intrinsicContentSize: CGSize {
        let size = super.intrinsicContentSize
        return CGSize(width: size.width + insets.left + insets.right, height: size.height + insets.top + insets.bottom)
    }
}
