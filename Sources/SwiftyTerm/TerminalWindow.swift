import AppKit
import SwiftTerm

@MainActor
private final class CommandStatuses {
    private var observer: TerminalOscObservation?
    private var statuses: [Int: Int] = [:]

    func observe(in pane: ShellPane) {
        let refresh = { @MainActor [weak pane] in pane?.container?.scheduleRefresh() }
        observer = pane.observeOscEvents(codes: [8370]) { [weak self] event in
            let fields = String(decoding: event.payload, as: UTF8.self).split(separator: ";")
            guard fields.count == 2, let id = Int(fields[0]), (1...0xFFFFFF).contains(id),
                  let status = Int(fields[1]), (0...255).contains(status) else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.statuses[id] = status
                // Retained terminal history is capped at 100,000 lines.
                if id.isMultiple(of: 2048) {
                    self.statuses = self.statuses.filter { $0.key >= id - 110_000 }
                }
                refresh()
            }
        }
    }

    func status(for row: TerminalContentRowSnapshot) -> Int? {
        guard let cell = row.cells.first, cell.text == " ",
              case let .trueColor(red, green, blue)? = cell.attribute.underlineColor else { return nil }
        return statuses[(Int(red) << 16) | (Int(green) << 8) | Int(blue)]
    }
}

@MainActor
final class ShellPane: LocalProcessTerminalView {
    struct PasswordDestination: Equatable {
        let shell: pid_t
        let foregroundGroup: pid_t
    }

    weak var container: TerminalPaneView?
    var profile = ShellProfile.standard
    private var terminalAppearance = TerminalAppearance()
    private var zoom: Double = 0
    private(set) var shellTitle: String?
    private var selectedCommandRow: Int?
    private let commandStatuses = CommandStatuses()

    func observeCommandStatus() {
        notifyUpdateChanges = true
        commandStatuses.observe(in: self)
    }
    func commandStatus(for row: TerminalContentRowSnapshot) -> Int? { commandStatuses.status(for: row) }

    override func scrolled(source: TerminalView, position: Double) { container?.scheduleRefresh() }
    override func rangeChanged(source: TerminalView, startY: Int, endY: Int) { container?.scheduleRefresh() }

    func applyAppearance(_ terminalAppearance: TerminalAppearance) {
        if self.terminalAppearance.historyLimit != terminalAppearance.historyLimit {
            changeScrollback(terminalAppearance.historyLimit)
            selectedCommandRow = nil
        }
        self.terminalAppearance = terminalAppearance
        updateFont()
        nativeForegroundColor = TerminalAppearance.color(profile.foreground ?? terminalAppearance.foreground) ?? .textColor
        nativeBackgroundColor = TerminalAppearance.color(profile.background ?? terminalAppearance.background) ?? .textBackgroundColor
        container?.refreshColors()
    }

    func zoomFont(by amount: Double?) {
        let base = profile.fontSize ?? terminalAppearance.fontSize
        zoom = amount.map { min(max(base + zoom + $0, 8), 72) - base } ?? 0
        updateFont()
    }

    private func updateFont() {
        let size = min(max((profile.fontSize ?? terminalAppearance.fontSize) + zoom, 8), 72)
        font = profile.fontName.flatMap { TerminalAppearance.profileFont($0, size: size) }
            ?? terminalAppearance.fontName.flatMap { TerminalAppearance.profileFont($0, size: size) }
            ?? .monospacedSystemFont(ofSize: size, weight: .regular)
    }

    func navigateCommand(forward: Bool) {
        guard terminalInputStateSnapshot()?.isAlternateBuffer == false,
              let viewport = terminalContentSnapshot(region: .viewport),
              let firstRow = viewport.rows.first?.absoluteRow else { return }
        let viewportIndex = terminalStateSnapshot().viewportRow
        let offset = firstRow - viewportIndex
        let anchor = selectedCommandRow ?? (viewportIndex < viewport.liveTopRow - offset ? firstRow : viewport.cursorRow)
        // SwiftTerm's viewport-relative navigation skips the rows currently
        // visible above the cursor. Validate those rows against OSC 133.
        let visibleRows = forward ? viewport.rows : Array(viewport.rows.reversed())
        let visible = visibleRows.first { row in
            (forward ? row.absoluteRow > anchor : row.absoluteRow < anchor)
                && (commandStatus(for: row) != nil || semanticCommandOutputRows(forPromptAt: row.absoluteRow - offset) != nil)
        }
        let target = visible?.absoluteRow ?? (forward ? nextSemanticPromptRow() : previousSemanticPromptRow())
            .map { $0 + offset }
        guard let target, forward ? target > anchor : target < anchor else {
            NSSound.beep()
            return
        }
        selectedCommandRow = target
        let row = target - offset
        scrollTo(row: row)
        if !selectSemanticCommandOutput(forPromptAt: row) {
            setSelectionRange(start: Position(col: 0, row: row), end: Position(col: 1, row: row))
        }
    }

    func copyCommandOutput() {
        guard terminalInputStateSnapshot()?.isAlternateBuffer == false else {
            NSSound.beep()
            return
        }
        var row: Int?
        if let selectedCommandRow,
           let visible = terminalContentSnapshot(region: .viewport),
           let firstRow = visible.rows.first?.absoluteRow {
            row = selectedCommandRow - firstRow + terminalStateSnapshot().viewportRow
        }
        if selectSemanticCommandOutput(forPromptAt: row) {
            copy(self)
        } else {
            NSSound.beep()
        }
    }

    func resetCommandSelection() {
        selectedCommandRow = nil
    }

    func canInsertAtShellPrompt() -> Bool {
        let shell = process.shellPid
        guard shell > 0, case let .success(descriptor?) = process.duplicatePrimaryDescriptor() else {
            return false
        }
        defer { close(descriptor) }
        return tcgetpgrp(descriptor) == shell && process.shellPid == shell
    }

    func insertAtShellPrompt(_ text: String, bracketed: Bool) -> Bool {
        guard canInsertAtShellPrompt() else { return false }
        scrollTo(row: Int.max)
        resetCommandSelection()
        if bracketed {
            let bytes = EscapeSequences.bracketedPasteStart + Array(text.utf8) + EscapeSequences.bracketedPasteEnd
            keyboardRouter(send: bytes)
        } else {
            keyboardRouter(sendText: text)
        }
        return true
    }

    func passwordDestination() -> PasswordDestination? {
        let shell = process.shellPid
        guard shell > 0, terminalInputStateSnapshot()?.isAlternateBuffer == false,
              case let .success(descriptor?) = process.duplicatePrimaryDescriptor() else { return nil }
        defer { close(descriptor) }
        var options = termios()
        let foreground = tcgetpgrp(descriptor)
        guard foreground > 0, tcgetattr(descriptor, &options) == 0,
              options.c_lflag & tcflag_t(ECHO) == 0, process.shellPid == shell else { return nil }
        // Interactive shell editors also turn off kernel echo. Only allow the
        // shell itself when it has switched to a canonical, hidden read.
        guard foreground != shell || options.c_lflag & tcflag_t(ICANON) != 0 else { return nil }
        return PasswordDestination(shell: shell, foregroundGroup: foreground)
    }

    func typePassword(_ secret: Data, to destination: PasswordDestination) async -> Bool {
        guard !secret.isEmpty, secret.allSatisfy({ $0 >= 0x20 && $0 != 0x7F }),
              passwordDestination() == destination else { return false }
        // Write directly to the PTY so the password never becomes clipboard
        // data, a snippet, a paste escape sequence, or a Return key.
        let bytes = Array(secret)
        return await withCheckedContinuation { continuation in
            process.send(data: bytes[...]) { result in
                continuation.resume(returning: (try? result.get()) == bytes.count)
            }
        }
    }

    func setShellTitle(_ title: String) {
        let singleLine = title.components(separatedBy: .controlCharacters.union(.newlines)).joined()
        let clean = String(singleLine.prefix(120)).trimmingCharacters(in: .whitespaces)
        shellTitle = clean.isEmpty ? nil : clean
    }

    var currentProfile: ShellProfile {
        var result = profile
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        let pid = process.shellPid
        if pid > 0, proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size {
            let directory = withUnsafeBytes(of: &info.pvi_cdir.vip_path) {
                String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
            }
            if !directory.isEmpty { result.directory = directory }
        }
        return result
    }
}

@MainActor
final class TerminalWindow: NSWindow, LocalProcessTerminalViewDelegate {
    private weak var lastFocusedPane: ShellPane?
    private var terminalAppearance = TerminalAppearance()
    var defaultTitle = "SwiftyTerm"
    var usesShellTitle = true

    var tabView: TerminalTabView? { contentView as? TerminalTabView }
    private var terminalContent: NSView? { tabView?.terminalContent }

    func updateTitle() {
        title = usesShellTitle ? activePane?.shellTitle ?? defaultTitle : defaultTitle
    }

    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {
        guard let pane = source as? ShellPane else { return }
        pane.setShellTitle(title)
        if pane === activePane { updateTitle() }
    }

    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {
        (source as? ShellPane)?.container?.scheduleRefresh()
    }
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func processTerminated(source: TerminalView, exitCode: Int32?) {
        let status = exitCode.map { "Shell exited (\($0))" } ?? "Shell terminated"
        (source as? ShellPane)?.container?.showExit(status)
    }

    func processFailedToStart(source: TerminalView, error: LocalProcessError) {
        (source as? ShellPane)?.container?.showExit("Shell failed to start")
    }

    func applyAppearance(_ terminalAppearance: TerminalAppearance) {
        self.terminalAppearance = terminalAppearance
        for pane in panes { pane.applyAppearance(terminalAppearance) }
    }

    var activePane: ShellPane? {
        if let pane = enclosingPane(for: firstResponder) { return pane }
        if let lastFocusedPane, containsPane(lastFocusedPane) { return lastFocusedPane }
        return panes.first
    }

    private func containsPane(_ pane: ShellPane) -> Bool {
        guard let terminalContent else { return false }
        return pane.isDescendant(of: terminalContent)
    }

    private func enclosingPane(for responder: NSResponder?) -> ShellPane? {
        var view = responder as? NSView
        if let editor = view as? NSTextView, editor.isFieldEditor {
            view = editor.delegate as? NSView
        }
        while let current = view {
            if let container = current as? TerminalPaneView, containsPane(container.terminal) {
                return container.terminal
            }
            view = current.superview
        }
        return nil
    }

    private var panes: [ShellPane] {
        guard let terminalContent else { return [] }
        return terminalPanes(in: terminalContent)
    }

    private func terminalPanes(in view: NSView) -> [ShellPane] {
        if let pane = view as? TerminalPaneView { return [pane.terminal] }
        return view.subviews.flatMap { terminalPanes(in: $0) }
    }

    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        let accepted = super.makeFirstResponder(responder)
        if accepted, let pane = enclosingPane(for: firstResponder) ?? enclosingPane(for: responder) {
            lastFocusedPane = pane
            updateTitle()
        }
        return accepted
    }

    override func sendEvent(_ event: NSEvent) {
        // AppKit can treat Shift-Return as a line break in the search field editor.
        // Route it to SwiftTerm before the field editor changes the search text.
        let modifiers = event.modifierFlags.intersection([.shift, .command, .option, .control])
        if event.type == .keyDown,
           event.keyCode == 36,
           modifiers == .shift,
           let pane = activePane,
           let editor = firstResponder as? NSTextView,
           editor.isFieldEditor,
           let searchField = editor.delegate as? NSSearchField,
           searchField.isDescendant(of: pane) {
            let item = NSMenuItem()
            item.tag = Int(NSTextFinder.Action.previousMatch.rawValue)
            pane.performTextFinderAction(item)
            return
        }
        if event.type == .keyDown, !modifiers.contains(.command) {
            (firstResponder as? ShellPane)?.resetCommandSelection()
        }
        super.sendEvent(event)
    }

    private func makePane(frame: NSRect, profile: ShellProfile) -> TerminalPaneView {
        let pane = ShellPane(frame: frame, options: TerminalOptions(scrollback: terminalAppearance.historyLimit))
        pane.profile = profile
        pane.processDelegate = self
        pane.applyAppearance(terminalAppearance)
        return TerminalPaneView(terminal: pane, frame: frame)
    }

    private func startShell(in pane: ShellPane) {
        if let issue = pane.profile.launchIssue {
            pane.container?.showExit("Shell failed to start")
            showLaunchIssue(issue)
            return
        }
        if terminalAppearance.integratesShell {
            pane.observeCommandStatus()
        }
        pane.container?.layoutSubtreeIfNeeded()
        let launch = ShellLaunch(executable: pane.profile.shell, integrate: terminalAppearance.integratesShell)
        pane.startProcess(
            executable: pane.profile.shell,
            args: launch.arguments,
            environment: launch.environment,
            currentDirectory: pane.profile.directory
        )
    }

    func load(_ layout: PaneLayout, frame: NSRect) {
        let tab = TerminalTabView(frame: frame)
        contentView = tab
        tab.setTerminalContent(makeView(for: layout, frame: frame))
    }

    func restoreDividers(from layout: PaneLayout) {
        guard let terminalContent else { return }
        restoreDividers(in: terminalContent, from: layout)
    }

    private func restoreDividers(in view: NSView, from layout: PaneLayout) {
        guard let split = view as? NSSplitView,
              case let .split(right, fraction, first, second) = layout,
              split.arrangedSubviews.count == 2 else { return }
        split.adjustSubviews()
        let length = (right ? split.bounds.width : split.bounds.height) - split.dividerThickness
        if length > 0 {
            split.setPosition(length * min(max(fraction, 0.02), 0.98), ofDividerAt: 0)
        }
        restoreDividers(in: split.arrangedSubviews[0], from: first)
        restoreDividers(in: split.arrangedSubviews[1], from: second)
    }

    func startShells() {
        if let first = panes.first { _ = makeFirstResponder(first) }
        for pane in panes { startShell(in: pane) }
    }

    var savedLayout: PaneLayout? {
        terminalContent.flatMap(layoutOfView)
    }

    private func layoutOfView(_ view: NSView) -> PaneLayout? {
        if let pane = view as? TerminalPaneView { return .shell(pane.terminal.currentProfile) }
        guard let split = view as? NSSplitView, split.arrangedSubviews.count == 2,
              let first = layoutOfView(split.arrangedSubviews[0]),
              let second = layoutOfView(split.arrangedSubviews[1]) else { return nil }
        let frame = split.arrangedSubviews[0].frame
        let firstLength = split.isVertical ? frame.width : frame.height
        let total = (split.isVertical ? split.bounds.width : split.bounds.height) - split.dividerThickness
        let fraction = total > 0 ? Double(firstLength / total) : 0.5
        return .split(right: split.isVertical, fraction: fraction, first: first, second: second)
    }

    private func makeView(for layout: PaneLayout, frame: NSRect) -> NSView {
        switch layout {
        case let .shell(profile):
            return makePane(frame: frame, profile: profile)
        case let .split(right, _, first, second):
            let split = NSSplitView(frame: frame)
            split.isVertical = right
            split.dividerStyle = .thin
            split.addArrangedSubview(makeView(for: first, frame: split.bounds))
            split.addArrangedSubview(makeView(for: second, frame: split.bounds))
            return split
        }
    }

    func split(right: Bool) {
        guard let terminal = activePane, let pane = terminal.container else { return }
        let profile = terminal.currentProfile
        if let issue = profile.launchIssue {
            showLaunchIssue(issue)
            return
        }
        let parent = pane.superview as? NSSplitView
        let split = NSSplitView(frame: pane.frame)
        split.isVertical = right
        split.dividerStyle = .thin
        let newPane = makePane(frame: pane.bounds, profile: profile)

        if let parent, let index = parent.arrangedSubviews.firstIndex(of: pane) {
            parent.removeArrangedSubview(pane)
            pane.removeFromSuperview()
            parent.insertArrangedSubview(split, at: index)
        } else {
            tabView?.setTerminalContent(split)
        }
        split.addArrangedSubview(pane)
        split.addArrangedSubview(newPane)
        split.adjustSubviews()
        let length = right ? split.bounds.width : split.bounds.height
        split.setPosition((length - split.dividerThickness) / 2, ofDividerAt: 0)
        _ = makeFirstResponder(newPane.terminal)
        startShell(in: newPane.terminal)
    }

    func closeActivePane() {
        guard let terminal = activePane, let pane = terminal.container, let split = pane.superview as? NSSplitView,
              let sibling = split.arrangedSubviews.first(where: { $0 !== pane }) else {
            performClose(nil)
            return
        }
        terminal.terminate()
        split.removeArrangedSubview(sibling)
        sibling.removeFromSuperview()
        sibling.frame = split.frame
        if let parent = split.superview as? NSSplitView,
           let index = parent.arrangedSubviews.firstIndex(of: split) {
            parent.removeArrangedSubview(split)
            split.removeFromSuperview()
            parent.insertArrangedSubview(sibling, at: index)
            parent.adjustSubviews()
        } else {
            tabView?.setTerminalContent(sibling)
        }
        if let next = terminalPanes(in: sibling).first { _ = makeFirstResponder(next) }
    }

    func focusPane(offset: Int) {
        let panes = panes
        guard panes.count > 1, let activePane, let index = panes.firstIndex(of: activePane) else { return }
        _ = makeFirstResponder(panes[(index + offset + panes.count) % panes.count])
    }

    func applyProfileAppearance(_ profile: ShellProfile) {
        guard let pane = activePane else { return }
        pane.profile.fontSize = profile.fontSize
        pane.profile.fontName = profile.fontName
        pane.profile.foreground = profile.foreground
        pane.profile.background = profile.background
        pane.applyAppearance(terminalAppearance)
    }

    func restartActiveShell() {
        guard let pane = activePane else { return }
        restartShell(in: pane)
    }

    func restartShell(in terminal: ShellPane) {
        guard let pane = terminal.container, pane.window === self else { return }
        let profile = terminal.currentProfile
        if let issue = profile.launchIssue {
            showLaunchIssue(issue)
            return
        }
        let replacement = makePane(frame: pane.frame, profile: profile)
        if let split = pane.superview as? NSSplitView,
           let index = split.arrangedSubviews.firstIndex(of: pane) {
            split.removeArrangedSubview(pane)
            pane.removeFromSuperview()
            split.insertArrangedSubview(replacement, at: index)
            split.adjustSubviews()
        } else {
            tabView?.setTerminalContent(replacement)
        }
        _ = makeFirstResponder(replacement.terminal)
        startShell(in: replacement.terminal)
        terminal.terminate()
    }

    func stopShells() {
        for pane in panes {
            pane.terminate()
        }
    }

    private func showLaunchIssue(_ issue: String) {
        let alert = NSAlert()
        alert.messageText = "Couldn’t start shell"
        alert.informativeText = issue
        alert.runModal()
    }
}
