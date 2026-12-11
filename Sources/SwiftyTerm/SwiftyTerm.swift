import AppKit

@main
@MainActor
final class SwiftyTerm: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private enum Command: String, CaseIterable {
        case newWindow = "New Window"
        case newTab = "New Tab"
        case closeTab = "Close Tab"
        case closePane = "Close Pane"
        case splitRight = "Split Right"
        case splitDown = "Split Down"
        case previousPane = "Focus Previous Pane"
        case nextPane = "Focus Next Pane"
        case find = "Find in Scrollback"
        case nextMatch = "Find Next Match"
        case previousMatch = "Find Previous Match"
        case quickTerminal = "Quick Terminal"
        case biggerText = "Bigger Text"
        case smallerText = "Smaller Text"
        case resetTextSize = "Reset Text Size"
        case previousCommand = "Previous Command"
        case nextCommand = "Next Command"
        case copyCommandOutput = "Copy Command Output"
        case previousTab = "Previous Tab"
        case nextTab = "Next Tab"
        case clearScrollback = "Clear Scrollback"
        case restartShell = "Restart Shell"
        case settings = "Settings"
        case manageSnippets = "Manage Snippets"
        case saveWorkspace = "Save Current Layout"
        case passwordManager = "Password Manager"
        case snippetSidebar = "Toggle Snippets Sidebar"
    }

    private enum PaletteAction {
        case command(Command)
        case profile(String)
        case appearance(String)
        case snippet(String)
        case workspace(String)

        var title: String {
            switch self {
            case let .command(command): command.rawValue
            case let .profile(name): "Open Profile · \(name)"
            case let .appearance(name): "Apply Appearance · \(name)"
            case let .snippet(name): "Insert Snippet · \(name)"
            case let .workspace(name): "Open Workspace · \(name)"
            }
        }
    }

    private var windows: [TerminalWindow] = []
    private var palette: CommandPalette?
    private var passwordManager: PasswordManager?
    private let passwordVault = PasswordVault()
    private var quickWindow: TerminalWindow?
    private let quickHotKey = GlobalHotKey()
    private var saved = SavedItems()
    private var savedItemsLoadFailed = false
    private var preferencesLoadFailed = false
    private var appearance = TerminalAppearance()
    private let defaults = UserDefaults(suiteName: "SwiftyTerm") ?? .standard
    private let profilesMenu = NSMenu(title: "Profiles")
    private let snippetsMenu = NSMenu(title: "Snippets")
    private let workspacesMenu = NSMenu(title: "Workspaces")
    private let storageKey = "SavedItems.v1"
    private let appearanceKey = "TerminalAppearance.v1"
    private let shortcutsKey = "KeyboardShortcuts.v1"
    private let settingsSyncKey = "iCloudSettingsSync.v1"
    private let settingsSync = SettingsSync()
    private var syncState: LocalSettingsSyncState?
    private var syncFolder: URL?
    private var syncStatus = ""
    private var syncRun: Task<Void, Never>?
    private var syncPoll: Task<Void, Never>?
    private let snippetsSidebarKey = "SnippetsSidebarVisible"
    private var snippetsSidebarVisible = false
    private weak var sidebarMenuItem: NSMenuItem?
    private let editableShortcuts: [(String, String)] = [
        ("New Tab", "Cmd+T"), ("Close Pane", "Cmd+W"), ("Split Right", "Cmd+D"),
        ("Split Down", "Cmd+Shift+D"), ("Find in Scrollback", "Cmd+F"),
        ("Command Palette", "Cmd+Shift+P"), ("Previous Command", "Cmd+Up"), ("Next Command", "Cmd+Down"),
    ]
    private var shortcutMenuItems: [String: NSMenuItem] = [:]

    static func main() {
        let app = NSApplication.shared
        let delegate = SwiftyTerm()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) {
            app.run()
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let app = NSApplication.shared
        let menu = NSMenu()
        let appMenu = addMenu("SwiftyTerm", to: menu)
        appMenu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",").target = self
        appMenu.addItem(withTitle: "iCloud Sync…", action: #selector(showSettingsSync), keyEquivalent: "").target = self
        appMenu.addItem(withTitle: "Keyboard Shortcuts…", action: #selector(showShortcuts), keyEquivalent: "").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit SwiftyTerm", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let file = addMenu("File", to: menu)
        addCommand(.newWindow, key: "n", to: file)
        addCommand(.newTab, key: "t", to: file)
        addCommand(.closePane, key: "w", to: file)
        addCommand(.closeTab, key: "w", modifiers: [.command, .shift], to: file)

        let edit = addMenu("Edit", to: menu)
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        let view = addMenu("View", to: menu)
        addCommand(.biggerText, key: "=", to: view)
        addCommand(.smallerText, key: "-", to: view)
        addCommand(.resetTextSize, key: "0", to: view)
        view.addItem(.separator())
        let sidebar = view.addItem(withTitle: "Snippets Sidebar", action: #selector(toggleSnippetsSidebar), keyEquivalent: "b")
        sidebar.keyEquivalentModifierMask = [.command, .shift]
        sidebar.target = self
        sidebarMenuItem = sidebar

        let window = addMenu("Window", to: menu)
        addCommand(.passwordManager, key: "", to: window)

        let terminal = addMenu("Terminal", to: menu)
        addCommand(.splitRight, key: "d", to: terminal)
        addCommand(.splitDown, key: "d", modifiers: [.command, .shift], to: terminal)
        addCommand(.previousPane, key: String(UnicodeScalar(NSLeftArrowFunctionKey)!), modifiers: [.command, .option], to: terminal)
        addCommand(.nextPane, key: String(UnicodeScalar(NSRightArrowFunctionKey)!), modifiers: [.command, .option], to: terminal)
        terminal.addItem(.separator())
        addCommand(.find, key: "f", to: terminal)
        addCommand(.nextMatch, key: "g", to: terminal)
        addCommand(.previousMatch, key: "g", modifiers: [.command, .shift], to: terminal)
        terminal.addItem(.separator())
        addCommand(.previousCommand, key: String(UnicodeScalar(NSUpArrowFunctionKey)!), to: terminal)
        addCommand(.nextCommand, key: String(UnicodeScalar(NSDownArrowFunctionKey)!), to: terminal)
        addCommand(.copyCommandOutput, key: "", to: terminal)
        addCommand(.clearScrollback, key: "k", to: terminal)
        addCommand(.restartShell, key: "", to: terminal)
        terminal.addItem(.separator())
        let palette = terminal.addItem(withTitle: "Command Palette", action: #selector(showPalette), keyEquivalent: "p")
        palette.keyEquivalentModifierMask = [.command, .shift]
        palette.target = self
        shortcutMenuItems["Command Palette"] = palette
        addCommand(.quickTerminal, key: "", to: terminal)

        let tabs = addMenu("Tabs", to: menu)
        addCommand(.previousTab, key: "[", to: tabs)
        addCommand(.nextTab, key: "]", to: tabs)
        tabs.addItem(.separator())
        for number in 1...9 {
            let item = tabs.addItem(withTitle: "Select Tab \(number)", action: #selector(selectTab(_:)), keyEquivalent: String(number))
            item.tag = number
            item.target = self
        }

        for submenu in [profilesMenu, snippetsMenu, workspacesMenu] {
            let item = NSMenuItem()
            item.submenu = submenu
            menu.addItem(item)
        }
        if let stored = defaults.object(forKey: storageKey) {
            do {
                guard let data = stored as? Data else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                saved = try JSONDecoder().decode(SavedItems.self, from: data)
            } catch {
                savedItemsLoadFailed = true
                showMessage("Couldn’t load saved items", detail: "The existing data was kept. Changes to profiles, snippets, and workspaces are disabled for this session.")
            }
        }
        if let stored = defaults.object(forKey: appearanceKey) {
            if let data = stored as? Data, let settings = try? JSONDecoder().decode(TerminalAppearance.self, from: data) {
                appearance = settings
            } else {
                preferencesLoadFailed = true
            }
        }
        if let stored = defaults.object(forKey: snippetsSidebarKey) {
            if let visible = stored as? Bool {
                snippetsSidebarVisible = visible
            } else {
                preferencesLoadFailed = true
            }
        }
        sidebar.state = snippetsSidebarVisible ? .on : .off
        updateSavedMenus()

        app.mainMenu = menu
        let storedShortcuts = defaults.object(forKey: shortcutsKey)
        let overrides = storedShortcuts as? [String: String] ?? [:]
        if storedShortcuts != nil, !(storedShortcuts is [String: String]) {
            preferencesLoadFailed = true
        }
        applyShortcuts(overrides)
        app.activate()
        openStartupWindows()
        restoreSettingsSync()
        if !quickHotKey.register(action: { [weak self] in self?.toggleQuickTerminal() }) {
            showMessage("Quick Terminal shortcut unavailable", detail: "You can open Quick Terminal from the Terminal menu.")
        }
    }

    private func addMenu(_ title: String, to mainMenu: NSMenu) -> NSMenu {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let menu = NSMenu(title: title)
        item.submenu = menu
        mainMenu.addItem(item)
        return menu
    }

    private func addCommand(_ command: Command, key: String, modifiers: NSEvent.ModifierFlags = .command, to menu: NSMenu) {
        let item = menu.addItem(withTitle: command.rawValue, action: #selector(runMenuCommand(_:)), keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.target = self
        if editableShortcuts.contains(where: { $0.0 == command.rawValue }) {
            shortcutMenuItems[command.rawValue] = item
        }
    }

    @objc private func runMenuCommand(_ sender: NSMenuItem) {
        guard let command = Command(rawValue: sender.title) else { return }
        run(command, in: NSApp.keyWindow as? TerminalWindow)
    }

    private func run(_ command: Command, in window: TerminalWindow?) {
        switch command {
        case .newWindow: openTab(near: mainWindow(preferred: window))
        case .newTab: openTab(after: window === quickWindow ? windows.last : window)
        case .closeTab: window?.performClose(nil)
        case .closePane: window?.closeActivePane()
        case .splitRight: window?.split(right: true)
        case .splitDown: window?.split(right: false)
        case .previousPane: window?.focusPane(offset: -1)
        case .nextPane: window?.focusPane(offset: 1)
        case .find: find(.showFindInterface, in: window)
        case .nextMatch: find(.nextMatch, in: window)
        case .previousMatch: find(.previousMatch, in: window)
        case .quickTerminal: toggleQuickTerminal()
        case .biggerText: window?.activePane?.zoomFont(by: 1)
        case .smallerText: window?.activePane?.zoomFont(by: -1)
        case .resetTextSize: window?.activePane?.zoomFont(by: nil)
        case .previousCommand: window?.activePane?.navigateCommand(forward: false)
        case .nextCommand: window?.activePane?.navigateCommand(forward: true)
        case .copyCommandOutput: window?.activePane?.copyCommandOutput()
        case .previousTab: cycleTab(in: window, by: -1)
        case .nextTab: cycleTab(in: window, by: 1)
        case .clearScrollback:
            window?.activePane?.clearScrollback()
            window?.activePane?.selectNone()
            window?.activePane?.resetCommandSelection()
        case .restartShell:
            guard let window else { return }
            let alert = NSAlert()
            alert.messageText = "Restart the active shell?"
            alert.informativeText = "This ends its current session and starts a fresh shell in the same pane."
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Restart")
            if alert.runModal() == .alertSecondButtonReturn { window.restartActiveShell() }
        case .settings: showSettings()
        case .manageSnippets: manageSnippets()
        case .saveWorkspace: saveWorkspace()
        case .passwordManager: showPasswordManager(in: window)
        case .snippetSidebar: toggleSnippetsSidebar()
        }
    }

    private func find(_ action: NSTextFinder.Action, in window: TerminalWindow?) {
        guard let pane = window?.activePane else { return }
        if action == .showFindInterface {
            normalizeSavedFindQuery()
        }
        let item = NSMenuItem()
        item.tag = Int(action.rawValue)
        pane.performTextFinderAction(item)
    }

    private func normalizeSavedFindQuery() {
        let pasteboard = NSPasteboard(name: .find)
        guard let savedQuery = pasteboard.string(forType: .string) else { return }
        // Shift-Return could leave a trailing line break that the single-line field hides.
        let query = savedQuery.trimmingCharacters(in: .newlines)
        guard query != savedQuery else { return }
        pasteboard.clearContents()
        if !query.isEmpty {
            pasteboard.setString(query, forType: .string)
        }
    }

    @objc private func selectTab(_ sender: NSMenuItem) {
        guard let group = NSApp.keyWindow?.tabGroup,
              group.windows.indices.contains(sender.tag - 1) else { return }
        group.selectedWindow = group.windows[sender.tag - 1]
    }

    private func cycleTab(in window: TerminalWindow?, by offset: Int) {
        guard let window, let group = window.tabGroup,
              let index = group.windows.firstIndex(of: window) else { return }
        let count = group.windows.count
        group.selectedWindow = group.windows[(index + offset + count) % count]
    }

    @objc private func showPalette() {
        guard palette == nil, let window = NSApp.keyWindow as? TerminalWindow else { return }
        let actions = Command.allCases.map(PaletteAction.command)
            + saved.profiles.map { .profile($0.name) }
            + saved.profiles.map { .appearance($0.name) }
            + saved.snippets.map { .snippet($0.name) }
            + saved.workspaces.map { .workspace($0.name) }
        let palette = CommandPalette(commands: actions.map(\.title)) { [weak self, weak window] index in
            guard let self, let window, let sheet = self.palette?.window else { return }
            window.endSheet(sheet, returnCode: NSApplication.ModalResponse(rawValue: index + 1))
        }
        guard let sheet = palette.window else { return }
        self.palette = palette
        window.beginSheet(sheet) { [weak self, weak window] response in
            self?.palette = nil
            let index = response.rawValue - 1
            if let window, actions.indices.contains(index) {
                self?.run(actions[index], in: window)
            }
        }
    }

    private func run(_ action: PaletteAction, in window: TerminalWindow) {
        switch action {
        case let .command(command): run(command, in: window)
        case let .profile(name):
            guard let profile = saved.profiles.first(where: { $0.name == name }) else {
                NSSound.beep()
                return
            }
            openProfile(profile, after: window)
        case let .appearance(name):
            guard let profile = saved.profiles.first(where: { $0.name == name }) else {
                NSSound.beep()
                return
            }
            window.applyProfileAppearance(profile)
        case let .snippet(name):
            guard let snippet = saved.snippets.first(where: { $0.name == name }) else {
                NSSound.beep()
                return
            }
            insertSnippet(snippet, in: window)
        case let .workspace(name):
            guard let workspace = saved.workspaces.first(where: { $0.name == name }) else {
                NSSound.beep()
                return
            }
            openWorkspace(workspace, after: window)
        }
    }

    @discardableResult
    private func openTab(
        after activeWindow: TerminalWindow? = nil,
        layout: PaneLayout? = nil,
        title: String = "SwiftyTerm",
        near referenceWindow: TerminalWindow? = nil
    ) -> TerminalWindow? {
        let layout = layout ?? .shell(defaultProfile.usingHomeIfDirectoryUnavailable)
        if let issue = layout.launchIssue {
            showMessage(activeWindow == nil ? "Couldn’t open window" : "Couldn’t open tab", detail: issue)
            return nil
        }
        let frame = NSRect(x: 0, y: 0, width: 900, height: 560)
        let window = TerminalWindow(
            contentRect: frame,
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.defaultTitle = title
        window.updateTitle()
        window.applyAppearance(appearance)
        window.isReleasedWhenClosed = false
        // Present standalone windows before enabling tabbing, even when
        // macOS is configured to prefer tabs whenever possible.
        window.tabbingMode = activeWindow == nil ? .disallowed : .preferred
        window.delegate = self
        window.load(layout, frame: frame)
        windows.append(window)
        updateSidebar(in: window)
        if let activeWindow {
            activeWindow.addTabbedWindow(window, ordered: .above)
        } else if let referenceWindow, let screen = referenceWindow.screen {
            let frame = Self.offsetWindowFrame(window.frame, from: referenceWindow.frame, inside: screen.visibleFrame)
            window.setFrame(frame, display: false)
        } else {
            window.center()
        }
        window.makeKeyAndOrderFront(nil)
        window.tabbingMode = .preferred
        window.restoreDividers(from: layout)
        window.startShells()
        return window
    }

    private static func offsetWindowFrame(_ frame: NSRect, from reference: NSRect, inside visible: NSRect) -> NSRect {
        let width = min(frame.width, visible.width)
        let height = min(frame.height, visible.height)
        let maxX = visible.maxX - width
        let maxY = visible.maxY - height
        let x = min(max(reference.minX, visible.minX), maxX)
        let y = min(max(reference.maxY - height, visible.minY), maxY)
        let offset: CGFloat = 32
        let nextX = x + offset <= maxX ? x + offset : max(visible.minX, x - offset)
        let nextY = y - offset >= visible.minY ? y - offset : min(maxY, y + offset)
        return NSRect(x: nextX, y: nextY, width: width, height: height)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        quickWindow == nil
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard sender === quickWindow else { return true }
        sender.orderOut(nil)
        return false
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? TerminalWindow else { return }
        window.stopShells()
        windows.removeAll { $0 === window }
    }

    func applicationWillTerminate(_ notification: Notification) {
        syncPoll?.cancel()
        quickHotKey.unregister()
        quickWindow?.stopShells()
        for window in windows {
            window.stopShells()
        }
        ShellLaunch.cleanUp()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        requestSettingsSync()
    }
}

extension SwiftyTerm {
    private func optionalColor(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func validColor(_ hex: String?) -> Bool {
        hex == nil || TerminalAppearance.color(hex) != nil
    }

    @objc private func showSettings() {
        guard let fields = askForFields("Terminal Settings", fields: [
            ("Default font size", String(appearance.fontSize)),
            ("Text color (hex, blank uses macOS)", appearance.foreground ?? ""),
            ("Background color (hex, blank uses macOS)", appearance.background ?? ""),
            ("Scrollback lines (100–100,000)", String(appearance.historyLimit)),
            ("Fish and Zsh integration in new panes (On or Off)", appearance.integratesShell ? "On" : "Off"),
            ("Default font (blank uses macOS)", appearance.fontName ?? ""),
        ], colorRows: [1, 2], fontRow: 5) else { return }
        let foreground = optionalColor(fields[1])
        let background = optionalColor(fields[2])
        let integration = fields[4].trimmingCharacters(in: .whitespaces).lowercased()
        let requestedFont = optionalColor(fields[5])
        let fontName = requestedFont.flatMap(TerminalAppearance.savedFontName)
        guard requestedFont == nil || fontName != nil else {
            showMessage("Font unavailable", detail: "Choose an installed monospace font or enter the path to a local monospace font file.")
            return
        }
        guard let size = Double(fields[0].trimmingCharacters(in: .whitespaces)),
              (8...72).contains(size), validColor(foreground), validColor(background),
              let lines = Int(fields[3].trimmingCharacters(in: .whitespaces)),
              (100...100_000).contains(lines), ["on", "off"].contains(integration) else {
            showMessage("Invalid terminal settings", detail: "Check the font size, hex colors, scrollback range, and On or Off value.")
            return
        }
        let updated = TerminalAppearance(fontSize: size, foreground: foreground, background: background,
                                         scrollback: lines, shellIntegration: integration == "on", fontName: fontName)
        do {
            defaults.set(try JSONEncoder().encode(updated), forKey: appearanceKey)
            appearance = updated
            for window in windows { window.applyAppearance(updated) }
            quickWindow?.applyAppearance(updated)
            recordSettingsChange()
        } catch {
            showMessage("Couldn’t save appearance", detail: error.localizedDescription)
        }
    }

    @objc private func showShortcuts() {
        let overrides = defaults.dictionary(forKey: shortcutsKey) as? [String: String] ?? [:]
        let fields = editableShortcuts.map { ($0.0, overrides[$0.0] ?? $0.1) }
        guard let values = askForFields("Keyboard Shortcuts", fields: fields) else { return }
        let menuItems = NSApp.mainMenu?.items.flatMap { $0.submenu?.items ?? [] } ?? []
        var occupied = Set(menuItems.compactMap { item -> KeyboardShortcut? in
            guard !item.keyEquivalent.isEmpty,
                  !shortcutMenuItems.values.contains(where: { $0 === item }) else { return nil }
            return KeyboardShortcut(key: item.keyEquivalent, modifiers: item.keyEquivalentModifierMask)
        })
        var updated: [String: String] = [:]
        for ((name, fallback), text) in zip(editableShortcuts, values) {
            let value = text.trimmingCharacters(in: .whitespaces)
            guard let shortcut = KeyboardShortcut(description: value.isEmpty ? fallback : value),
                  occupied.insert(shortcut).inserted else {
                showMessage("Invalid or duplicate shortcut", detail: "Check “\(name)”. Use a unique shortcut with Cmd, such as Cmd+Shift+P. Clear a field to restore its original shortcut.")
                return
            }
            if !value.isEmpty && value != fallback { updated[name] = value }
        }
        defaults.set(updated, forKey: shortcutsKey)
        applyShortcuts(updated)
        recordSettingsChange()
    }

    private func applyShortcuts(_ overrides: [String: String]) {
        for (name, fallback) in editableShortcuts {
            guard let item = shortcutMenuItems[name],
                  let shortcut = KeyboardShortcut(description: overrides[name] ?? fallback) else { continue }
            item.keyEquivalent = shortcut.key
            item.keyEquivalentModifierMask = shortcut.modifiers
        }
    }

    private enum SavedItemAction {
        case edit(Int)
        case delete(Int)
    }

    private func manageItems(_ title: String, names: [String], editLabel: String = "Edit") -> SavedItemAction? {
        guard !names.isEmpty else { return nil }
        let alert = NSAlert()
        alert.messageText = title
        alert.addButton(withTitle: editLabel)
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Delete…")
        let picker = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 300, height: 26))
        picker.addItems(withTitles: names)
        picker.selectItem(at: 0)
        alert.accessoryView = picker
        let response = alert.runModal()
        let index = picker.indexOfSelectedItem
        guard names.indices.contains(index) else { return nil }
        switch response {
        case .alertFirstButtonReturn: return .edit(index)
        case .alertThirdButtonReturn:
            let confirm = NSAlert()
            confirm.messageText = "Delete “\(names[index])”?"
            confirm.addButton(withTitle: "Cancel").keyEquivalent = "\r"
            confirm.addButton(withTitle: "Delete").keyEquivalent = ""
            return confirm.runModal() == .alertSecondButtonReturn ? .delete(index) : nil
        default: return nil
        }
    }

    private func canRename(_ name: String, at index: Int, existing: Int?) -> Bool {
        guard let existing, existing != index else { return true }
        showMessage("Name already in use", detail: "Choose a different name for “\(name)”.")
        return false
    }

    @objc private func manageProfiles() {
        switch manageItems("Manage Profiles", names: saved.profiles.map(\.name)) {
        case let .edit(index): editProfile(saved.profiles[index], at: index)
        case let .delete(index):
            var draft = saved
            if draft.profiles[index].name == draft.defaultProfileName { draft.defaultProfileName = nil }
            draft.profiles.remove(at: index)
            save(draft)
        case nil: break
        }
    }

    @objc private func manageSnippets() {
        switch manageItems("Manage Snippets", names: saved.snippets.map(\.name)) {
        case let .edit(index): editSnippet(saved.snippets[index], at: index)
        case let .delete(index):
            var draft = saved
            draft.snippets.remove(at: index)
            save(draft)
        case nil: break
        }
    }

    @objc private func manageWorkspaces() {
        var draft = saved
        switch manageItems("Manage Workspaces", names: draft.workspaces.map(\.name), editLabel: "Rename") {
        case let .edit(index):
            guard let fields = askForFields("Rename Workspace", fields: [("Name", draft.workspaces[index].name)]) else { return }
            let name = fields[0].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty,
                  canRename(name, at: index, existing: draft.workspaces.firstIndex(where: { $0.name == name })) else { return }
            if draft.startupWorkspaceName == draft.workspaces[index].name { draft.startupWorkspaceName = name }
            draft.workspaces[index].name = name
        case let .delete(index):
            if draft.startupWorkspaceName == draft.workspaces[index].name { draft.startupWorkspaceName = nil }
            draft.workspaces.remove(at: index)
        case nil: return
        }
        save(draft)
    }

    private func showMessage(_ title: String, detail: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.runModal()
    }

    private func save(_ items: SavedItems) {
        guard !savedItemsLoadFailed else {
            showMessage("Saved items are read-only", detail: "SwiftyTerm couldn’t load the existing data. The original record has been kept.")
            return
        }
        do {
            let data = try JSONEncoder().encode(items)
            defaults.set(data, forKey: storageKey)
            saved = items
            updateSavedMenus()
            recordSettingsChange()
        } catch {
            showMessage("Couldn’t save changes", detail: error.localizedDescription)
        }
    }

    private func populateSavedMenu(_ menu: NSMenu, create: String, createAction: Selector, names: [String], openAction: Selector, manageAction: Selector) {
        menu.removeAllItems()
        menu.addItem(withTitle: create, action: createAction, keyEquivalent: "").target = self
        if !names.isEmpty {
            menu.addItem(withTitle: "Manage \(menu.title)…", action: manageAction, keyEquivalent: "").target = self
            menu.addItem(.separator())
        }
        for (index, name) in names.enumerated() {
            let item = menu.addItem(withTitle: name, action: openAction, keyEquivalent: "")
            item.target = self
            item.tag = index
        }
    }

    private func updateSavedMenus() {
        populateSavedMenu(profilesMenu, create: "Save Profile…", createAction: #selector(saveProfile),
                          names: saved.profiles.map(\.name), openAction: #selector(openProfile(_:)), manageAction: #selector(manageProfiles))
        populateSavedMenu(snippetsMenu, create: "Save Snippet…", createAction: #selector(saveSnippet),
                          names: saved.snippets.map(\.name), openAction: #selector(insertSnippet(_:)), manageAction: #selector(manageSnippets))
        populateSavedMenu(workspacesMenu, create: "Save Current Layout…", createAction: #selector(saveWorkspace),
                          names: saved.workspaces.map(\.name), openAction: #selector(openWorkspace(_:)), manageAction: #selector(manageWorkspaces))
        if !saved.profiles.isEmpty { addProfileMenus() }
        if !saved.workspaces.isEmpty { addStartupWorkspaceMenu() }
        updateSidebars()
    }

    private func addStartupWorkspaceMenu() {
        workspacesMenu.addItem(.separator())
        let menu = addMenu("Open on Startup", to: workspacesMenu)
        let regular = menu.addItem(withTitle: "Regular Tab", action: #selector(chooseStartupWorkspace(_:)), keyEquivalent: "")
        regular.target = self
        regular.tag = -1
        regular.state = saved.startupWorkspace == nil ? .on : .off
        for (index, workspace) in saved.workspaces.enumerated() {
            let item = menu.addItem(withTitle: workspace.name, action: #selector(chooseStartupWorkspace(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            item.state = workspace.name == saved.startupWorkspaceName ? .on : .off
        }
    }

    @objc private func chooseStartupWorkspace(_ sender: NSMenuItem) {
        var draft = saved
        draft.startupWorkspaceName = saved.workspaces.indices.contains(sender.tag) ? saved.workspaces[sender.tag].name : nil
        save(draft)
    }

    private func openStartupWindows() {
        if let workspace = saved.startupWorkspace {
            openWorkspace(workspace, after: nil)
        }
        if windows.isEmpty, openTab() == nil, saved.defaultProfileName != nil {
            openTab(layout: .shell(.standard))
        }
    }

    @objc private func toggleSnippetsSidebar() {
        snippetsSidebarVisible.toggle()
        defaults.set(snippetsSidebarVisible, forKey: snippetsSidebarKey)
        sidebarMenuItem?.state = snippetsSidebarVisible ? .on : .off
        updateSidebars()
        recordSettingsChange()
        if !snippetsSidebarVisible, let window = NSApp.keyWindow as? TerminalWindow,
           let pane = window.activePane {
            _ = window.makeFirstResponder(pane)
        }
    }

    private func updateSidebars() {
        for window in windows { updateSidebar(in: window) }
        if let quickWindow { updateSidebar(in: quickWindow) }
    }

    private func updateSidebar(in window: TerminalWindow) {
        window.tabView?.setSnippets(saved.snippets.map(\.name), visible: snippetsSidebarVisible,
                                    onInsert: { [weak self, weak window] name in
            guard let self, let window, let snippet = self.saved.snippets.first(where: { $0.name == name }) else { return }
            self.insertSnippet(snippet, in: window)
        }, onAdd: { [weak self] in
            self?.saveSnippet()
        })
    }

    private func showPasswordManager(in window: TerminalWindow?) {
        guard passwordManager == nil, let window, window.attachedSheet == nil else { return }
        let manager = PasswordManager(vault: passwordVault, targetWindow: window)
        guard let sheet = manager.window else { return }
        passwordManager = manager
        window.beginSheet(sheet) { [weak self] _ in self?.passwordManager = nil }
        manager.loadPasswords()
    }

    private var defaultProfile: ShellProfile {
        saved.profiles.first { $0.name == saved.defaultProfileName } ?? .standard
    }

    private func addProfileMenus() {
        profilesMenu.addItem(.separator())
        let appearance = addMenu("Apply Appearance", to: profilesMenu)
        let defaults = addMenu("Default for New Tabs", to: profilesMenu)
        let system = defaults.addItem(withTitle: "System Shell", action: #selector(chooseDefaultProfile(_:)), keyEquivalent: "")
        system.target = self
        system.tag = -1
        system.state = saved.defaultProfileName == nil ? .on : .off
        for (index, profile) in saved.profiles.enumerated() {
            let style = NSMenuItem(title: profile.name, action: #selector(applyProfile(_:)), keyEquivalent: "")
            style.tag = index
            style.target = self
            appearance.addItem(style)
            let profileDefault = NSMenuItem(title: profile.name, action: #selector(chooseDefaultProfile(_:)), keyEquivalent: "")
            profileDefault.tag = index
            profileDefault.target = self
            profileDefault.state = saved.defaultProfileName == profile.name ? .on : .off
            defaults.addItem(profileDefault)
        }
    }

    @objc private func chooseDefaultProfile(_ sender: NSMenuItem) {
        var draft = saved
        draft.defaultProfileName = saved.profiles.indices.contains(sender.tag) ? saved.profiles[sender.tag].name : nil
        save(draft)
    }

    @objc private func applyProfile(_ sender: NSMenuItem) {
        guard saved.profiles.indices.contains(sender.tag) else { return }
        (NSApp.keyWindow as? TerminalWindow)?.applyProfileAppearance(saved.profiles[sender.tag])
    }

    private func confirmReplacement(_ name: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Replace “\(name)”?"
        alert.addButton(withTitle: "Replace")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    @objc private func saveProfile() {
        let profile = (NSApp.keyWindow as? TerminalWindow)?.activePane?.currentProfile ?? .standard
        editProfile(profile, at: nil)
    }

    private func editProfile(_ profile: ShellProfile, at editingIndex: Int?) {
        guard let fields = askForFields(editingIndex == nil ? "Save Profile" : "Edit Profile", fields: [
            ("Name", editingIndex == nil ? "" : profile.name),
            ("Shell executable", profile.shell),
            ("Starting directory", profile.directory),
            ("Font size (blank uses Settings)", profile.fontSize.map { String($0) } ?? ""),
            ("Text color (hex, optional)", profile.foreground ?? ""),
            ("Background color (hex, optional)", profile.background ?? ""),
            ("Monospace font (blank uses Settings)", profile.fontName ?? ""),
        ], colorRows: [4, 5], fontRow: 6) else { return }
        let name = fields[0].trimmingCharacters(in: .whitespacesAndNewlines)
        let shell = (fields[1] as NSString).expandingTildeInPath
        let directory = (fields[2] as NSString).expandingTildeInPath
        let sizeText = fields[3].trimmingCharacters(in: .whitespaces)
        let size = Double(sizeText)
        let foreground = optionalColor(fields[4])
        let background = optionalColor(fields[5])
        let requestedFont = optionalColor(fields[6])
        let fontName = requestedFont.flatMap(TerminalAppearance.savedFontName)
        let newProfile = ShellProfile(name: name, shell: shell, directory: directory,
                                      fontSize: size, foreground: foreground, background: background, fontName: fontName)
        guard !name.isEmpty,
              sizeText.isEmpty || size.map({ (8...72).contains($0) }) == true,
              validColor(foreground), validColor(background),
              requestedFont == nil || fontName != nil else {
            showMessage("Invalid profile", detail: "Check the shell path, directory, font size, and hex colors. The optional font must be a monospace font installed on your Mac or a local font file.")
            return
        }
        if let issue = newProfile.launchIssue {
            showMessage("Invalid profile", detail: issue)
            return
        }
        var draft = saved
        let existing = draft.profiles.firstIndex(where: { $0.name == name })
        if let editingIndex {
            guard canRename(name, at: editingIndex, existing: existing) else { return }
            if draft.defaultProfileName == draft.profiles[editingIndex].name { draft.defaultProfileName = name }
            draft.profiles[editingIndex] = newProfile
        } else if let index = existing {
            guard confirmReplacement(name) else { return }
            draft.profiles[index] = newProfile
        } else {
            draft.profiles.append(newProfile)
        }
        save(draft)
    }

    @objc private func openProfile(_ sender: NSMenuItem) {
        guard saved.profiles.indices.contains(sender.tag) else { return }
        openProfile(saved.profiles[sender.tag], after: activeMainWindow)
    }

    private func openProfile(_ profile: ShellProfile, after window: TerminalWindow?) {
        openTab(after: mainWindow(preferred: window), layout: .shell(profile), title: profile.name)
    }

    @objc private func saveSnippet() {
        editSnippet(nil, at: nil)
    }

    private func editSnippet(_ existingSnippet: Snippet?, at editingIndex: Int?) {
        guard let snippet = askForSnippet(existingSnippet) else { return }
        let name = snippet.name
        guard !name.isEmpty, isSnippetText(snippet.command) else {
            showMessage("Invalid snippet", detail: "Enter a name and command text. Tabs and line breaks are allowed.")
            return
        }
        var draft = saved
        let existing = draft.snippets.firstIndex(where: { $0.name == name })
        if let editingIndex {
            guard canRename(name, at: editingIndex, existing: existing) else { return }
            draft.snippets[editingIndex] = snippet
        } else if let index = existing {
            guard confirmReplacement(name) else { return }
            draft.snippets[index] = snippet
        } else {
            draft.snippets.append(snippet)
        }
        save(draft)
    }

    private func isSnippetText(_ text: String) -> Bool {
        let forbidden = CharacterSet.controlCharacters.union(.newlines)
            .subtracting(CharacterSet(charactersIn: "\t\n\r"))
        return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && text.rangeOfCharacter(from: forbidden) == nil
    }

    @objc private func insertSnippet(_ sender: NSMenuItem) {
        guard saved.snippets.indices.contains(sender.tag),
              let window = NSApp.keyWindow as? TerminalWindow else { return }
        insertSnippet(saved.snippets[sender.tag], in: window)
    }

    private func insertSnippet(_ snippet: Snippet, in window: TerminalWindow) {
        guard let pane = window.activePane else { return }
        let names = snippet.fieldNames
        var command = snippet.command
        if !names.isEmpty {
            let expand: ([String]) -> String = { values in
                snippet.expanded(with: Dictionary(uniqueKeysWithValues: zip(names, values)))
            }
            guard let values = askForFields(snippet.name, fields: names.map { ($0, "") },
                                           confirm: "Insert at Prompt", preview: expand) else { return }
            command = expand(values)
        }
        guard isSnippetText(command), pane.process.running, let state = pane.terminalInputStateSnapshot(),
              !state.isAlternateBuffer else {
            showMessage("Couldn’t insert snippet", detail: "Use an active shell prompt and check the snippet for unsupported characters.")
            return
        }
        command = command.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        if command.contains(where: { $0 == "\n" || $0 == "\t" }), !state.bracketedPasteMode {
            showMessage("Couldn’t insert snippet", detail: "Snippets with line breaks or tabs require a shell prompt that supports bracketed paste.")
            return
        }
        _ = window.makeFirstResponder(pane)
        if !pane.insertAtShellPrompt(command, bracketed: state.bracketedPasteMode) {
            showMessage("Couldn’t insert snippet", detail: "Wait for the shell prompt to return before inserting a snippet.")
        }
    }

    private var activeMainWindow: TerminalWindow? {
        mainWindow(preferred: NSApp.keyWindow as? TerminalWindow)
    }

    private func mainWindow(preferred: TerminalWindow?) -> TerminalWindow? {
        if let preferred, preferred !== quickWindow { return preferred }
        return windows.last
    }

    @objc private func saveWorkspace() {
        guard let window = activeMainWindow else { return }
        let openTabs = window.tabGroup?.windows ?? [window]
        let layouts = openTabs.compactMap { ($0 as? TerminalWindow)?.savedLayout }
        guard !layouts.isEmpty,
              let fields = askForFields("Save Current Layout", fields: [("Workspace name", "")]) else { return }
        let name = fields[0].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let workspace = Workspace(name: name, tabs: layouts)
        var draft = saved
        if let index = draft.workspaces.firstIndex(where: { $0.name == name }) {
            guard confirmReplacement(name) else { return }
            draft.workspaces[index] = workspace
        } else {
            draft.workspaces.append(workspace)
        }
        save(draft)
    }

    @objc private func openWorkspace(_ sender: NSMenuItem) {
        guard saved.workspaces.indices.contains(sender.tag) else { return }
        openWorkspace(saved.workspaces[sender.tag], after: activeMainWindow)
    }

    private func openWorkspace(_ workspace: Workspace, after window: TerminalWindow?) {
        if let issue = workspace.tabs.lazy.compactMap(\.launchIssue).first {
            showMessage("Couldn’t open workspace", detail: issue)
            return
        }
        let main = mainWindow(preferred: window)
        var anchor = main?.tabGroup?.windows.last as? TerminalWindow ?? main
        for layout in workspace.tabs {
            guard let tab = openTab(after: anchor, layout: layout) else { return }
            anchor = tab
        }
    }

    private func toggleQuickTerminal() {
        if let quickWindow, quickWindow.isVisible {
            quickWindow.orderOut(nil)
            return
        }
        let window: TerminalWindow
        let isNew = quickWindow == nil
        if let quickWindow {
            window = quickWindow
        } else {
            let profile = defaultProfile.usingHomeIfDirectoryUnavailable
            if let issue = profile.launchIssue {
                showMessage("Couldn’t open Quick Terminal", detail: issue)
                return
            }
            let frame = NSRect(x: 0, y: 0, width: 860, height: 340)
            window = TerminalWindow(contentRect: frame, styleMask: [.titled, .closable, .resizable],
                                    backing: .buffered, defer: false)
            window.defaultTitle = "Quick Terminal"
            window.usesShellTitle = false
            window.updateTitle()
            window.applyAppearance(appearance)
            window.isReleasedWhenClosed = false
            window.tabbingMode = .disallowed
            window.level = .floating
            window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            window.delegate = self
            window.load(.shell(profile), frame: frame)
            updateSidebar(in: window)
            window.center()
            quickWindow = window
        }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        if isNew { window.startShells() }
    }
}

extension SwiftyTerm {
    private var syncHome: URL { FileManager.default.homeDirectoryForCurrentUser }

    private var iCloudDrive: URL {
        syncHome.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
    }

    private func isSyncFolderInICloudDrive(_ folder: URL) -> Bool {
        let path = folder.resolvingSymlinksInPath().path
        let root = iCloudDrive.resolvingSymlinksInPath().path
        return path.hasPrefix(root + "/")
    }

    private var currentSyncConfiguration: SettingsSyncConfiguration {
        SettingsSyncConfiguration(
            saved: saved, appearance: appearance,
            shortcuts: defaults.dictionary(forKey: shortcutsKey) as? [String: String] ?? [:],
            sidebarVisible: snippetsSidebarVisible
        )
    }

    @objc private func showSettingsSync() {
        if savedItemsLoadFailed {
            showMessage("iCloud Sync is unavailable", detail: "SwiftyTerm couldn’t load the saved items on this Mac.")
            return
        }
        if preferencesLoadFailed {
            showMessage("iCloud Sync is unavailable", detail: "SwiftyTerm couldn’t read the local terminal preferences. Sync is paused for this session.")
            return
        }
        let alert = NSAlert()
        alert.messageText = "iCloud Sync"
        if syncState == nil {
            alert.informativeText = "Choose a private iCloud Drive folder and select that same folder on each Mac. Existing shared settings take precedence when you first connect. Unique profiles, snippets, and workspaces are added to the shared folder. Passwords stay in Keychain."
            alert.addButton(withTitle: "Choose Folder…")
            alert.addButton(withTitle: "Cancel")
            if alert.runModal() == .alertFirstButtonReturn { chooseSyncFolder() }
        } else {
            let folder = syncFolder.map { "iCloud Drive folder: \($0.lastPathComponent)\n\n" } ?? ""
            alert.informativeText = folder + syncStatus
            alert.addButton(withTitle: "Sync Now")
            alert.addButton(withTitle: "Done")
            alert.addButton(withTitle: "Turn Off…")
            switch alert.runModal() {
            case .alertFirstButtonReturn: requestSettingsSync()
            case .alertThirdButtonReturn: turnOffSettingsSync()
            default: break
            }
        }
    }

    private func chooseSyncFolder() {
        let panel = NSOpenPanel()
        panel.message = "Choose a private SwiftyTerm settings folder in iCloud Drive."
        panel.prompt = "Use Folder"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        if FileManager.default.fileExists(atPath: iCloudDrive.path) { panel.directoryURL = iCloudDrive }
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        guard isSyncFolderInICloudDrive(folder) else {
            showMessage("Choose a folder in iCloud Drive", detail: "Create or select a dedicated folder inside iCloud Drive, then choose that same folder on your other Macs.")
            return
        }
        do {
            let bookmark = try folder.bookmarkData(options: .minimalBookmark)
            let records = try currentSyncConfiguration.records(home: syncHome.path)
            let state = LocalSettingsSyncState(folderBookmark: bookmark, device: UUID(), observed: records)
            try storeSyncState(state)
            syncFolder = folder
            syncStatus = "Waiting for iCloud Drive…"
            startSettingsSync()
        } catch {
            showMessage("Couldn’t enable iCloud Sync", detail: error.localizedDescription)
        }
    }

    private func turnOffSettingsSync() {
        let alert = NSAlert()
        alert.messageText = "Turn off iCloud Sync on this Mac?"
        alert.informativeText = "Your current settings stay on this Mac. Settings in the shared folder remain available to other Macs."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Turn Off")
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        syncPoll?.cancel()
        syncPoll = nil
        syncRun?.cancel()
        syncRun = nil
        syncFolder = nil
        syncState = nil
        syncStatus = ""
        defaults.removeObject(forKey: settingsSyncKey)
    }

    private func restoreSettingsSync() {
        guard !savedItemsLoadFailed, !preferencesLoadFailed,
              let data = defaults.data(forKey: settingsSyncKey) else { return }
        do {
            syncState = try JSONDecoder().decode(LocalSettingsSyncState.self, from: data)
            resolveSyncFolder()
            startSettingsSync()
        } catch {
            syncStatus = error.localizedDescription
        }
    }

    private func resolveSyncFolder() {
        guard var state = syncState else { return }
        do {
            var stale = false
            let folder = try URL(resolvingBookmarkData: state.folderBookmark, options: [.withoutUI], bookmarkDataIsStale: &stale)
            guard isSyncFolderInICloudDrive(folder) else {
                syncStatus = "The selected folder is unavailable in iCloud Drive. Turn off sync, then choose the folder again."
                return
            }
            if stale {
                state.folderBookmark = try folder.bookmarkData(options: .minimalBookmark)
            }
            state.record(try currentSyncConfiguration.records(home: syncHome.path))
            try storeSyncState(state)
            syncFolder = folder
            syncStatus = "Waiting for iCloud Drive…"
        } catch {
            syncStatus = error.localizedDescription
        }
    }

    private func storeSyncState(_ state: LocalSettingsSyncState) throws {
        let data = try JSONEncoder().encode(state)
        defaults.set(data, forKey: settingsSyncKey)
        syncState = state
    }

    private func startSettingsSync() {
        guard syncPoll == nil else { return }
        syncPoll = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                self?.requestSettingsSync()
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }

    private func recordSettingsChange() {
        guard var state = syncState else { return }
        do {
            state.record(try currentSyncConfiguration.records(home: syncHome.path))
            try storeSyncState(state)
            requestSettingsSync()
        } catch {
            syncStatus = error.localizedDescription
        }
    }

    private func requestSettingsSync() {
        // Saved-item dialogs hold indexes while open. Defer updates until the
        // dialog finishes so a cloud change cannot retarget the user's edit.
        guard syncRun == nil, !savedItemsLoadFailed, syncState != nil,
              NSApp.modalWindow == nil, RunLoop.main.currentMode != .eventTracking else { return }
        if syncFolder == nil { resolveSyncFolder() }
        guard let state = syncState, let folder = syncFolder else { return }
        let outgoing = state.pending
        let seed = state.needsSeed ? state.observed : nil
        let sync = settingsSync
        syncRun = Task { [weak self] in
            let result: Result<[String: SettingsSyncEntry], Error>
            do {
                result = .success(try await sync.reconcile(
                    in: folder, device: state.device, seed: seed, changes: outgoing, known: state.known
                ))
            } catch {
                result = .failure(error)
            }
            guard let self, var current = self.syncState, current.device == state.device, !Task.isCancelled else { return }
            self.syncRun = nil
            do {
                let received = try result.get()
                for (key, change) in outgoing where current.pending[key] == change {
                    current.pending.removeValue(forKey: key)
                }
                current.needsSeed = false
                try self.storeSyncState(current)
                guard NSApp.modalWindow == nil, RunLoop.main.currentMode != .eventTracking else { return }

                var records = current.observed
                for (key, entry) in received where current.pending[key] == nil && SettingsSyncConfiguration.supportsRecord(key) {
                    records[key] = entry.change.data
                }
                if records != current.observed {
                    let updated = try SettingsSyncConfiguration(records: records, home: self.syncHome.path)
                    try self.applySyncedSettings(updated)
                }
                current.observed = records
                // Keep unvalidated incoming values out of the persistent cache.
                for (key, entry) in received where current.pending[key] == nil {
                    current.known[key] = entry
                }
                try self.storeSyncState(current)
                self.syncStatus = "Last checked \(Date().formatted(date: .abbreviated, time: .shortened))."
                if !current.pending.isEmpty { self.requestSettingsSync() }
            } catch {
                self.syncStatus = error.localizedDescription
            }
        }
    }

    private func applySyncedSettings(_ configuration: SettingsSyncConfiguration) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let savedData = try encoder.encode(configuration.saved)
        let appearanceData = try encoder.encode(configuration.appearance)
        let appearanceChanged = try encoder.encode(appearance) != appearanceData

        saved = configuration.saved
        appearance = configuration.appearance
        snippetsSidebarVisible = configuration.sidebarVisible
        defaults.set(savedData, forKey: storageKey)
        defaults.set(appearanceData, forKey: appearanceKey)
        defaults.set(configuration.shortcuts, forKey: shortcutsKey)
        defaults.set(snippetsSidebarVisible, forKey: snippetsSidebarKey)
        applyShortcuts(configuration.shortcuts)
        sidebarMenuItem?.state = snippetsSidebarVisible ? .on : .off
        updateSavedMenus()
        if appearanceChanged {
            for window in windows { window.applyAppearance(appearance) }
            quickWindow?.applyAppearance(appearance)
        }
    }
}
