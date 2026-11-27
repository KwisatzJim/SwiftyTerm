import AppKit

@MainActor
final class PasswordManager: NSWindowController {
    private let vault: PasswordVault
    private weak var targetWindow: TerminalWindow?
    private weak var targetPane: ShellPane?
    private let list = NameListView(searchPlaceholder: "Filter passwords", label: "Saved passwords")
    private let status = NSTextField(wrappingLabelWithString: "")
    private let addButton = NSButton(title: "Add…", target: nil, action: nil)
    private let updateButton = NSButton(title: "Replace…", target: nil, action: nil)
    private let removeButton = NSButton(title: "Remove…", target: nil, action: nil)
    private let typeButton = NSButton(title: "Type Password…", target: nil, action: nil)
    private var busy = false

    init(vault: PasswordVault, targetWindow: TerminalWindow) {
        self.vault = vault
        self.targetWindow = targetWindow
        self.targetPane = targetWindow.activePane
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 518, height: 330),
                            styleMask: [.titled], backing: .buffered, defer: false)
        panel.title = "Password Manager"
        super.init(window: panel)

        let heading = NSTextField(labelWithString: "Password Manager")
        heading.font = .systemFont(ofSize: 18, weight: .semibold)
        status.textColor = .secondaryLabelColor
        status.maximumNumberOfLines = 2
        let close = NSButton(title: "Done", target: self, action: #selector(closeManager))
        close.keyEquivalent = "\u{1b}"
        for (button, action) in [
            (addButton, #selector(addPassword)), (updateButton, #selector(replacePassword)),
            (removeButton, #selector(removePassword)), (typeButton, #selector(typePassword)),
        ] {
            button.target = self
            button.action = action
            button.bezelStyle = .rounded
        }

        let footer = NSStackView(views: [addButton, updateButton, removeButton, NSView(), close, typeButton])
        footer.spacing = 6
        let content = NSView()
        panel.contentView = content
        for view in [heading, list, status, footer] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 18),
                view.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -18),
            ])
        }
        NSLayoutConstraint.activate([
            heading.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            list.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 10),
            list.bottomAnchor.constraint(equalTo: status.topAnchor, constant: -8),
            status.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -9),
            footer.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16),
        ])

        list.onSelection = { [weak self] in self?.updateButtons() }
        list.onActivate = { [weak self] in self?.typePassword() }
        updateButtons()
    }

    required init?(coder: NSCoder) { nil }

    func loadPasswords() {
        list.focusSearch()
        changePasswords { _ in nil }
    }

    private func updateButtons() {
        let hasSelection = list.selectedName != nil && !busy
        addButton.isEnabled = !busy
        updateButton.isEnabled = hasSelection
        removeButton.isEnabled = hasSelection
        typeButton.isEnabled = hasSelection && targetPane != nil
    }

    private var isOpen: Bool { window?.sheetParent != nil }

    private func changePasswords(_ change: @escaping @Sendable (PasswordVault) async throws -> String?) {
        guard !busy else { return }
        busy = true
        status.stringValue = "Opening Keychain…"
        updateButtons()
        Task {
            defer {
                busy = false
                updateButtons()
            }
            do {
                let selection = try await change(vault)
                let names = try await vault.names()
                guard isOpen else { return }
                list.updateNames(names, selecting: selection)
                status.stringValue = names.isEmpty ? "No saved passwords" : "Stored in macOS Keychain"
            } catch {
                if isOpen { status.stringValue = error.localizedDescription }
            }
        }
    }

    @objc private func addPassword() {
        guard !busy, let entry = editPassword() else { return }
        changePasswords { vault in
            try await vault.add(name: entry.name, password: entry.secret)
            return entry.name
        }
    }

    @objc private func replacePassword() {
        guard !busy, let name = list.selectedName, let entry = editPassword(name: name) else { return }
        changePasswords { vault in
            try await vault.update(name: entry.name, password: entry.secret)
            return entry.name
        }
    }

    @objc private func removePassword() {
        guard !busy, let name = list.selectedName else { return }
        let confirm = NSAlert()
        confirm.messageText = "Remove “\(name)” from SwiftyTerm?"
        confirm.addButton(withTitle: "Cancel")
        confirm.addButton(withTitle: "Remove")
        guard confirm.runModal() == .alertSecondButtonReturn else { return }
        changePasswords { vault in
            try await vault.remove(name: name)
            return nil
        }
    }

    private func editPassword(name: String? = nil) -> (name: String, secret: Data)? {
        let alert = NSAlert()
        alert.messageText = name.map { "Replace password for “\($0)”" } ?? "Add Password"
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        let form = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: name == nil ? 103 : 48))
        let label = NSTextField(labelWithString: "Password")
        label.frame = NSRect(x: 0, y: 28, width: 320, height: 20)
        let secret = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        form.addSubview(label)
        form.addSubview(secret)

        let nameField = NSTextField(frame: NSRect(x: 0, y: 55, width: 320, height: 24))
        nameField.usesSingleLineMode = true
        if name == nil {
            let nameLabel = NSTextField(labelWithString: "Name")
            nameLabel.frame = NSRect(x: 0, y: 83, width: 320, height: 20)
            form.addSubview(nameLabel)
            form.addSubview(nameField)
            nameField.nextKeyView = secret
        }
        alert.accessoryView = form
        alert.window.initialFirstResponder = name == nil ? nameField : secret
        defer { secret.stringValue = "" }
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let labelValue = name ?? nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let data = Data(secret.stringValue.utf8)
        guard !labelValue.isEmpty, labelValue.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil,
              !data.isEmpty, data.allSatisfy({ $0 >= 0x20 && $0 != 0x7F }) else {
            status.stringValue = "Enter a name and a password without line breaks or control keys."
            return nil
        }
        return (labelValue, data)
    }

    @objc private func typePassword() {
        guard !busy, let name = list.selectedName else { return }
        guard let pane = currentTarget, let destination = pane.passwordDestination() else {
            status.stringValue = "Open a password prompt with terminal echo disabled, then try again."
            return
        }
        let confirm = NSAlert()
        confirm.messageText = "Type the password for “\(name)”?"
        confirm.informativeText = "Check that the selected pane is waiting for this password. SwiftyTerm will leave Return for you to press."
        confirm.addButton(withTitle: "Cancel")
        confirm.addButton(withTitle: "Type Password")
        guard confirm.runModal() == .alertSecondButtonReturn else { return }
        busy = true
        status.stringValue = "Opening Keychain…"
        updateButtons()
        Task {
            defer {
                busy = false
                updateButtons()
            }
            do {
                let secret = try await vault.read(name: name)
                guard isOpen else { return }
                guard let target = currentTarget,
                      await target.typePassword(secret, to: destination) else {
                    status.stringValue = "Couldn’t type the password. Check that the same hidden password prompt is still active."
                    return
                }
                closeManager()
            } catch {
                if isOpen { status.stringValue = error.localizedDescription }
            }
        }
    }

    private var currentTarget: ShellPane? {
        guard let targetWindow, let targetPane, targetWindow.activePane === targetPane,
              targetPane.window === targetWindow,
              window?.isKeyWindow == true || targetWindow.isKeyWindow else { return nil }
        return targetPane
    }

    @objc private func closeManager() {
        if let window { window.sheetParent?.endSheet(window) }
    }
}
