import UIKit

/// The pencil in the AutoFill picker: change a login's name or any field's value without
/// leaving the sheet. Adding, removing and reordering fields stays in the app.
final class EditLoginViewController: UITableViewController {
    var onSaved: (() -> Void)?
    var onSavedAndFill: (() -> Void)?

    private let id: Int
    private let canFill: Bool
    private let fillButton = UIButton(configuration: .filled())
    private var originalName: String
    private var nameValue: String
    private var fields: [VaultEditableLogin.Field] = []
    /// New values by field id; only these are sent.
    private var changed: [Int: String] = [:]
    /// One cell per section (name first), built once so typing is never lost to cell reuse.
    private var cells: [UITableViewCell] = []
    private let spinner = UIActivityIndicatorView(style: .large)

    private var isDirty: Bool { nameValue != originalName || !changed.isEmpty }

    init(id: Int, name: String, canFill: Bool) {
        self.id = id
        self.canFill = canFill
        self.originalName = name
        self.nameValue = name
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Edit"
        tableView.keyboardDismissMode = .interactive
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 52

        // Our own Cancel instead of Back, so unsaved typing is never dropped without asking.
        navigationItem.hidesBackButton = true
        navigationItem.leftBarButtonItem = UIBarButtonItem(title: "Cancel", primaryAction: UIAction { [weak self] _ in
            self?.cancel()
        })
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "Save", primaryAction: UIAction { [weak self] _ in
            self?.save(thenFill: false)
        })
        navigationItem.rightBarButtonItem?.isEnabled = false

        if canFill {
            fillButton.configuration?.title = "Save and fill"
            fillButton.configuration?.buttonSize = .large
            fillButton.isEnabled = false
            fillButton.addAction(UIAction { [weak self] _ in self?.save(thenFill: true) }, for: .primaryActionTriggered)
            let footer = UIView(frame: CGRect(x: 0, y: 0, width: tableView.bounds.width, height: 90))
            footer.autoresizingMask = .flexibleWidth
            fillButton.frame = footer.bounds.insetBy(dx: 20, dy: 18)
            fillButton.autoresizingMask = .flexibleWidth
            footer.addSubview(fillButton)
            footer.isHidden = true // until the login has loaded
            tableView.tableFooterView = footer
        }

        spinner.hidesWhenStopped = true
        tableView.backgroundView = spinner
        load()
    }

    private func load() {
        spinner.startAnimating()
        Task {
            do {
                let login = try await VaultAPI.editable(id: id)
                originalName = login.name
                nameValue = login.name
                fields = login.fields
                buildCells()
                spinner.stopAnimating()
                tableView.reloadData()
                tableView.tableFooterView?.isHidden = false
            } catch {
                spinner.stopAnimating()
                let alert = UIAlertController(title: nil, message: error.localizedDescription, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "OK", style: .default) { [weak self] _ in
                    self?.navigationController?.popViewController(animated: true)
                })
                present(alert, animated: true)
            }
        }
    }

    private func buildCells() {
        let nameCell = EditFieldCell(type: "text", value: nameValue, label: "Name")
        nameCell.onChange = { [weak self] value in
            self?.nameValue = value
            self?.updateSave()
        }
        cells = [nameCell]

        for field in fields {
            let onChange: (String) -> Void = { [weak self] value in
                self?.changed[field.id] = value == (field.value ?? "") ? nil : value
                self?.updateSave()
            }
            if field.type == "note" {
                let cell = EditNoteCell(value: field.value ?? "", label: field.label)
                cell.onChange = { [weak self] value in
                    onChange(value)
                    // Let the row grow with the text.
                    self?.tableView.performBatchUpdates(nil)
                }
                cells.append(cell)
            } else {
                let cell = EditFieldCell(type: field.type, value: field.value ?? "", label: field.label)
                cell.onChange = onChange
                cell.onResize = { [weak self] in self?.tableView.performBatchUpdates(nil) }
                cells.append(cell)
            }
        }
    }

    private func updateSave() {
        let hasName = !nameValue.trimmingCharacters(in: .whitespaces).isEmpty
        navigationItem.rightBarButtonItem?.isEnabled = isDirty && hasName
        fillButton.isEnabled = isDirty && hasName
    }

    private func cancel() {
        view.endEditing(true)
        guard isDirty else {
            navigationController?.popViewController(animated: true)
            return
        }
        let alert = UIAlertController(title: "Discard your changes?", message: nil, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Keep editing", style: .cancel))
        alert.addAction(UIAlertAction(title: "Discard", style: .destructive) { [weak self] _ in
            self?.navigationController?.popViewController(animated: true)
        })
        present(alert, animated: true)
    }

    private func save(thenFill: Bool) {
        view.endEditing(true)
        setBusy(true)
        Task {
            do {
                try await VaultAPI.save(id: id, name: nameValue == originalName ? nil : nameValue, values: changed)
                if thenFill { onSavedAndFill?() } else { onSaved?() }
            } catch {
                setBusy(false)
                let alert = UIAlertController(title: "Not saved", message: error.localizedDescription, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "OK", style: .default))
                present(alert, animated: true)
            }
        }
    }

    private func setBusy(_ busy: Bool) {
        fillButton.isEnabled = !busy
        tableView.isUserInteractionEnabled = !busy
        navigationItem.leftBarButtonItem?.isEnabled = !busy
        navigationItem.rightBarButtonItem?.isEnabled = !busy
    }

    // MARK: - Table

    override func numberOfSections(in tableView: UITableView) -> Int {
        cells.count
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        1
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        section == 0 ? "Name" : fields[section - 1].label
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        cells[indexPath.section]
    }
}

/// A one-line value. Passwords and code secrets start hidden; the eye, or typing, shows them.
/// A password also has the generator: the wand makes a new one and opens its options.
final class EditFieldCell: UITableViewCell, UITextFieldDelegate {
    var onChange: ((String) -> Void)?
    var onResize: (() -> Void)?

    private let textField = UITextField()
    private let eyeButton = UIButton(type: .system)
    private let wandButton = UIButton(type: .system)
    private let generator = GeneratorPanel()

    init(type: String, value: String, label: String) {
        super.init(style: .default, reuseIdentifier: nil)
        selectionStyle = .none
        let isSecret = type == "password" || type == "totp"

        textField.text = value
        textField.accessibilityLabel = label
        textField.autocapitalizationType = label == "Name" && type == "text" ? .words : .none
        textField.autocorrectionType = .no
        textField.spellCheckingType = .no
        textField.smartQuotesType = .no
        textField.smartDashesType = .no
        textField.clearButtonMode = .whileEditing
        textField.returnKeyType = .done
        textField.delegate = self
        textField.isSecureTextEntry = isSecret
        switch type {
        case "email": textField.keyboardType = .emailAddress
        case "url": textField.keyboardType = .URL
        default: break
        }
        if isSecret {
            textField.font = .monospacedSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .body).pointSize, weight: .regular)
        } else {
            textField.font = .preferredFont(forTextStyle: .body)
        }
        textField.addAction(UIAction { [weak self] _ in
            self?.onChange?(self?.textField.text ?? "")
        }, for: .editingChanged)

        eyeButton.isHidden = !isSecret
        eyeButton.addAction(UIAction { [weak self] _ in
            guard let self = self else { return }
            self.textField.isSecureTextEntry.toggle()
            self.updateEye()
        }, for: .primaryActionTriggered)
        eyeButton.widthAnchor.constraint(equalToConstant: 44).isActive = true
        updateEye()

        wandButton.isHidden = type != "password"
        wandButton.setImage(UIImage(systemName: "wand.and.stars"), for: .normal)
        wandButton.accessibilityLabel = "Generate password"
        wandButton.addAction(UIAction { [weak self] _ in self?.toggleGenerator() }, for: .primaryActionTriggered)
        wandButton.widthAnchor.constraint(equalToConstant: 44).isActive = true

        generator.isHidden = true
        generator.onPassword = { [weak self] password in
            guard let self = self else { return }
            self.textField.isSecureTextEntry = false
            self.textField.text = password
            self.updateEye()
            self.onChange?(password)
        }

        let fieldRow = UIStackView(arrangedSubviews: [textField, eyeButton, wandButton])
        fieldRow.spacing = 4
        fieldRow.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true

        let row = UIStackView(arrangedSubviews: [fieldRow, generator])
        row.axis = .vertical
        row.spacing = 8
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 4),
            row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -4),
            row.leadingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.trailingAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    private func toggleGenerator() {
        textField.resignFirstResponder()
        generator.isHidden.toggle()
        if !generator.isHidden { generator.generate() }
        onResize?()
    }

    private func updateEye() {
        let hidden = textField.isSecureTextEntry
        eyeButton.setImage(UIImage(systemName: hidden ? "eye" : "eye.slash"), for: .normal)
        eyeButton.accessibilityLabel = hidden ? "Show" : "Hide"
    }

    /// iOS wipes a hidden field on the first keystroke, so show it before typing starts.
    func textFieldShouldBeginEditing(_ textField: UITextField) -> Bool {
        textField.isSecureTextEntry = false
        updateEye()
        return true
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }
}

/// The web generator's twin (resources/js/composables/useGenerator.ts): same sets, same
/// defaults. Every change puts a fresh password straight into the field above it.
final class GeneratorPanel: UIStackView {
    var onPassword: ((String) -> Void)?

    private static let sets: [(title: String, characters: [Character])] = [
        (title: "A-Z", characters: Array("ABCDEFGHJKLMNPQRSTUVWXYZ")),
        (title: "a-z", characters: Array("abcdefghijkmnopqrstuvwxyz")),
        (title: "0-9", characters: Array("23456789")),
        (title: "!@#", characters: Array("!@#$%^&*()-_=+[]{};:,.?")),
    ]

    private let lengthLabel = UILabel()
    private let slider = UISlider()
    private var setButtons: [UIButton] = []
    private var length = 20

    init() {
        super.init(frame: .zero)
        axis = .vertical
        spacing = 10
        isLayoutMarginsRelativeArrangement = true
        layoutMargins = UIEdgeInsets(top: 0, left: 0, bottom: 8, right: 0)

        lengthLabel.font = .preferredFont(forTextStyle: .subheadline)
        lengthLabel.setContentHuggingPriority(.required, for: .horizontal)
        lengthLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        slider.minimumValue = 8
        slider.maximumValue = 64
        slider.value = Float(length)
        slider.accessibilityLabel = "Password length"
        slider.addAction(UIAction { [weak self] _ in
            guard let self = self else { return }
            let wanted = Int(self.slider.value.rounded())
            guard wanted != self.length else { return }
            self.length = wanted
            self.updateLength()
            self.generate()
        }, for: .valueChanged)

        let again = UIButton(type: .system)
        again.setImage(UIImage(systemName: "arrow.clockwise"), for: .normal)
        again.accessibilityLabel = "New password"
        again.addAction(UIAction { [weak self] _ in self?.generate() }, for: .primaryActionTriggered)
        again.widthAnchor.constraint(equalToConstant: 44).isActive = true
        again.heightAnchor.constraint(equalToConstant: 44).isActive = true

        let lengthRow = UIStackView(arrangedSubviews: [lengthLabel, slider, again])
        lengthRow.spacing = 10
        lengthRow.alignment = .center
        addArrangedSubview(lengthRow)

        for set in GeneratorPanel.sets {
            let button = UIButton(type: .system)
            button.isSelected = true
            button.configurationUpdateHandler = { button in
                var style: UIButton.Configuration = button.isSelected ? .filled() : .gray()
                style.title = set.title
                button.configuration = style
            }
            button.addAction(UIAction { [weak self, weak button] _ in
                guard let self = self, let button = button else { return }
                button.isSelected.toggle()
                // A password needs at least one set.
                if !self.setButtons.contains(where: { $0.isSelected }) { button.isSelected = true }
                self.generate()
            }, for: .primaryActionTriggered)
            setButtons.append(button)
        }
        let setRow = UIStackView(arrangedSubviews: setButtons)
        setRow.spacing = 8
        setRow.distribution = .fillEqually
        addArrangedSubview(setRow)
        updateLength()
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    func generate() {
        // Swift's default generator is cryptographically secure on iOS.
        let pools = zip(GeneratorPanel.sets, setButtons).filter { $0.1.isSelected }.map { $0.0.characters }
        let everything = pools.flatMap { $0 }
        guard !everything.isEmpty else { return }
        // At least one of each chosen set, then fill and shuffle.
        var password = pools.compactMap { $0.randomElement() }
        while password.count < length {
            password.append(everything[Int.random(in: 0..<everything.count)])
        }
        password.shuffle()
        onPassword?(String(password))
    }

    private func updateLength() {
        lengthLabel.text = "Length \(length)"
    }
}

/// A multi-line note that grows with its text.
final class EditNoteCell: UITableViewCell, UITextViewDelegate {
    var onChange: ((String) -> Void)?

    private let textView = UITextView()

    init(value: String, label: String) {
        super.init(style: .default, reuseIdentifier: nil)
        selectionStyle = .none

        textView.text = value
        textView.accessibilityLabel = label
        textView.font = .preferredFont(forTextStyle: .body)
        textView.backgroundColor = .clear
        textView.isScrollEnabled = false
        textView.smartQuotesType = .no
        textView.smartDashesType = .no
        textView.textContainer.lineFragmentPadding = 0
        textView.delegate = self
        textView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(textView)
        NSLayoutConstraint.activate([
            textView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 4),
            textView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -4),
            textView.leadingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.leadingAnchor),
            textView.trailingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.trailingAnchor),
            textView.heightAnchor.constraint(greaterThanOrEqualToConstant: 88),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    func textViewDidChange(_ textView: UITextView) {
        onChange?(textView.text ?? "")
    }
}
