import AppKit

@MainActor
final class CommandPalette: NSWindowController, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private let commands: [String]
    private let searchTitles: [String]
    private let onSelect: (Int) -> Void
    private let search = NSSearchField()
    private let results = NSTableView()
    private let status = NSTextField(labelWithString: "No matching commands")
    private let runButton = NSButton(title: "Run", target: nil, action: nil)
    private var matches: [Int] = []

    init(commands: [String], onSelect: @escaping (Int) -> Void) {
        self.commands = commands
        self.searchTitles = commands.map(Self.searchable)
        self.onSelect = onSelect
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 360),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        panel.title = "Command Palette"
        super.init(window: panel)

        search.placeholderString = "Search commands"
        search.delegate = self

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("command"))
        column.resizingMask = .autoresizingMask
        results.addTableColumn(column)
        results.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        results.headerView = nil
        results.rowHeight = 25
        results.dataSource = self
        results.delegate = self
        results.target = self
        results.doubleAction = #selector(runSelection)

        let scroll = NSScrollView()
        scroll.borderType = .bezelBorder
        scroll.hasVerticalScroller = true
        scroll.documentView = results
        results.autoresizingMask = [.width]

        runButton.target = self
        runButton.action = #selector(runSelection)
        runButton.bezelStyle = .rounded
        runButton.keyEquivalent = "\r"
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancelPalette))
        cancel.keyEquivalent = "\u{1b}"
        let footer = NSStackView(views: [status, NSView(), cancel, runButton])
        footer.spacing = 8
        let content = NSView()
        panel.contentView = content
        for view in [search, scroll, footer] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
                view.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            ])
        }
        NSLayoutConstraint.activate([
            search.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            scroll.topAnchor.constraint(equalTo: search.bottomAnchor, constant: 10),
            scroll.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -10),
            footer.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16),
        ])
        panel.initialFirstResponder = search
        updateResults()
    }

    required init?(coder: NSCoder) { nil }

    func controlTextDidChange(_ notification: Notification) {
        updateResults()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.insertNewline(_:)): runSelection()
        case #selector(NSResponder.cancelOperation(_:)): cancelPalette()
        case #selector(NSResponder.moveUp(_:)): moveSelection(by: -1)
        case #selector(NSResponder.moveDown(_:)): moveSelection(by: 1)
        default: return false
        }
        return true
    }

    private func updateResults() {
        matches = Self.matchingIndices(in: searchTitles, originals: commands, query: search.stringValue)
        results.reloadData()
        if !matches.isEmpty {
            results.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            results.scrollRowToVisible(0)
        }
        status.isHidden = !matches.isEmpty
        runButton.isEnabled = !matches.isEmpty
    }

    private nonisolated static func searchable(_ title: String) -> String {
        title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }

    private nonisolated static func matchingIndices(in titles: [String], originals: [String], query: String) -> [Int] {
        let terms = searchable(query).split(whereSeparator: \.isWhitespace)
        guard !terms.isEmpty else { return Array(titles.indices) }
        let phrase = terms.joined(separator: " ")
        let literalTerms = query.split(whereSeparator: \.isWhitespace)

        func result(_ index: Int, rank: Int) -> (index: Int, literalRank: Int, rank: Int) {
            let literalMatch = literalTerms.allSatisfy { originals[index].localizedCaseInsensitiveContains($0) }
            return (index, literalMatch ? 0 : 1, rank)
        }

        let ranked = titles.enumerated().compactMap { index, title -> (index: Int, literalRank: Int, rank: Int)? in
            if title == phrase { return result(index, rank: 0) }
            if title.hasPrefix(phrase) { return result(index, rank: 1) }

            let words = title.split { !$0.isLetter && !$0.isNumber }
            if terms.allSatisfy({ term in words.contains { $0.hasPrefix(term) } }) {
                return result(index, rank: 2)
            }
            if terms.allSatisfy({ title.contains($0) }) { return result(index, rank: 3) }

            let initials = String(words.compactMap(\.first))
            // Allow abbreviations to skip connecting words, as in "fs" for "Find in Scrollback".
            if terms.count == 1, phrase.count > 1,
               initials.first == phrase.first, isSubsequence(phrase, of: initials) {
                return result(index, rank: 4)
            }
            return nil
        }

        return ranked.sorted { ($0.literalRank, $0.rank, $0.index) < ($1.literalRank, $1.rank, $1.index) }.map(\.index)
    }

    private nonisolated static func isSubsequence(_ query: String, of candidate: String) -> Bool {
        var remaining = query[...]
        for character in candidate where character == remaining.first {
            remaining = remaining.dropFirst()
        }
        return remaining.isEmpty
    }

    private func moveSelection(by offset: Int) {
        guard !matches.isEmpty else { return }
        let row = min(max(results.selectedRow + offset, 0), matches.count - 1)
        results.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        results.scrollRowToVisible(row)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { matches.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard matches.indices.contains(row) else { return nil }
        let label = NSTextField(labelWithString: commands[matches[row]])
        label.lineBreakMode = .byTruncatingTail
        return label
    }

    @objc private func runSelection() {
        let row = results.selectedRow
        if matches.indices.contains(row) { onSelect(matches[row]) }
    }

    @objc private func cancelPalette() {
        if let window { window.sheetParent?.endSheet(window, returnCode: .cancel) }
    }
}
