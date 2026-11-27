import AppKit

/// A searchable list shared by the snippet sidebar and password manager.
@MainActor
final class NameListView: NSView, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private let search = NSSearchField()
    private let table = NSTableView()
    private var names: [String] = []
    private var matches: [String] = []
    var onSelection: (() -> Void)?
    var onActivate: (() -> Void)?

    var selectedName: String? {
        let row = table.selectedRow
        return matches.indices.contains(row) ? matches[row] : nil
    }

    init(searchPlaceholder: String, label: String) {
        super.init(frame: .zero)
        search.placeholderString = searchPlaceholder
        search.delegate = self
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = 24
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(activateRow)
        table.setAccessibilityLabel(label)

        let scroll = NSScrollView()
        scroll.borderType = .bezelBorder
        scroll.hasVerticalScroller = true
        scroll.documentView = table
        table.autoresizingMask = [.width]
        for view in [search, scroll] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: leadingAnchor),
                view.trailingAnchor.constraint(equalTo: trailingAnchor),
            ])
        }
        NSLayoutConstraint.activate([
            search.topAnchor.constraint(equalTo: topAnchor),
            scroll.topAnchor.constraint(equalTo: search.bottomAnchor, constant: 8),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { nil }

    func updateNames(_ names: [String], selecting name: String? = nil) {
        let selection = name ?? selectedName
        self.names = names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        reload(selecting: selection)
    }

    func focusSearch() {
        window?.makeFirstResponder(search)
    }

    private func reload(selecting name: String?) {
        let query = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        matches = names.filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }
        table.reloadData()
        if let name, let row = matches.firstIndex(of: name) {
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        } else if !matches.isEmpty {
            table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            table.scrollRowToVisible(0)
        } else {
            table.deselectAll(nil)
        }
        onSelection?()
    }

    func controlTextDidChange(_ notification: Notification) {
        reload(selecting: selectedName)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.insertNewline(_:)): activateSelection()
        case #selector(NSResponder.moveDown(_:)): moveSelection(by: 1)
        case #selector(NSResponder.moveUp(_:)): moveSelection(by: -1)
        default: return false
        }
        return true
    }

    private func moveSelection(by offset: Int) {
        guard !matches.isEmpty else { return }
        let row = min(max(0, table.selectedRow + offset), matches.count - 1)
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { matches.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard matches.indices.contains(row) else { return nil }
        let label = NSTextField(labelWithString: matches[row])
        label.lineBreakMode = .byTruncatingTail
        return label
    }

    func tableViewSelectionDidChange(_ notification: Notification) { onSelection?() }

    @objc private func activateRow() {
        guard table.clickedRow == table.selectedRow else { return }
        activateSelection()
    }

    private func activateSelection() {
        if selectedName != nil { onActivate?() }
    }
}
