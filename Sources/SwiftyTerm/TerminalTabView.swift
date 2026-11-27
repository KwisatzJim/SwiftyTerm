import AppKit

@MainActor
final class TerminalTabView: NSView {
    private let sidebar = SnippetSidebar()
    private(set) var terminalContent: NSView?
    private var sidebarVisible = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        sidebar.isHidden = true
        sidebar.frame = NSRect(x: 0, y: 0, width: 240, height: max(frame.height, 140))
        addSubview(sidebar)
    }

    required init?(coder: NSCoder) { nil }

    func setTerminalContent(_ view: NSView) {
        terminalContent?.removeFromSuperview()
        terminalContent = view
        addSubview(view, positioned: .below, relativeTo: sidebar)
        layoutContent()
    }

    func setSnippets(_ names: [String], visible: Bool, onInsert: @escaping (String) -> Void, onAdd: @escaping () -> Void) {
        sidebar.update(names: names, onInsert: onInsert, onAdd: onAdd)
        guard sidebarVisible != visible else { return }
        sidebarVisible = visible
        sidebar.isHidden = !visible
        layoutContent()
    }

    override func layout() {
        super.layout()
        layoutContent()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layoutContent()
    }

    private func layoutContent() {
        let sidebarWidth = sidebarVisible ? min(240, floor(bounds.width * 0.4)) : 0
        let terminalWidth = max(0, bounds.width - sidebarWidth)
        terminalContent?.frame = NSRect(x: 0, y: 0, width: terminalWidth, height: bounds.height)
        if sidebarVisible {
            sidebar.frame = NSRect(x: terminalWidth, y: 0, width: sidebarWidth, height: bounds.height)
        }
    }
}

@MainActor
private final class SnippetSidebar: NSView {
    private let list = NameListView(searchPlaceholder: "Filter snippets", label: "Saved snippets")
    private let empty = NSTextField(labelWithString: "No saved snippets")
    private let insertButton = NSButton(title: "Insert", target: nil, action: nil)
    private var onInsert: ((String) -> Void)?
    private var onAdd: (() -> Void)?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        let heading = NSTextField(labelWithString: "Snippets")
        heading.font = .systemFont(ofSize: 15, weight: .semibold)
        insertButton.target = self
        insertButton.action = #selector(insertSelected)
        insertButton.isEnabled = false
        let add = NSButton(title: "Add…", target: self, action: #selector(addSnippet))
        let buttons = NSStackView(views: [add, NSView(), insertButton])
        let stack = NSStackView(views: [heading, list, empty, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        stack.translatesAutoresizingMaskIntoConstraints = false
        empty.textColor = .secondaryLabelColor
        empty.isHidden = true
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            list.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -24),
            buttons.widthAnchor.constraint(equalTo: list.widthAnchor),
        ])
        list.onSelection = { [weak self] in
            self?.insertButton.isEnabled = self?.list.selectedName != nil
        }
        list.onActivate = { [weak self] in self?.insertSelected() }
        updateBackground()
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBackground()
    }

    private func updateBackground() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        }
    }

    func update(names: [String], onInsert: @escaping (String) -> Void, onAdd: @escaping () -> Void) {
        self.onInsert = onInsert
        self.onAdd = onAdd
        list.updateNames(names)
        empty.isHidden = !names.isEmpty
    }

    @objc private func insertSelected() {
        if let name = list.selectedName { onInsert?(name) }
    }

    @objc private func addSnippet() { onAdd?() }
}
