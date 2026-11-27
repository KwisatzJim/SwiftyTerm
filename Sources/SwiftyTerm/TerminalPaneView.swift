import AppKit
import SwiftTerm

@MainActor
final class TerminalPaneView: NSView {
    let terminal: ShellPane
    private let gutter = CommandGutter()
    private let footer = NSView()
    private let profileLabel = NSTextField(labelWithString: "")
    private let positionLabel = NSTextField(labelWithString: "")
    private let restartButton = NSButton(title: "Restart Shell", target: nil, action: nil)
    private var finished: String?
    private var refreshScheduled = false

    init(terminal: ShellPane, frame: NSRect) {
        self.terminal = terminal
        super.init(frame: frame)
        terminal.container = self
        footer.wantsLayer = true
        restartButton.target = self
        restartButton.action = #selector(restartShell)
        restartButton.controlSize = .small
        restartButton.bezelStyle = .rounded
        restartButton.isHidden = true
        for label in [profileLabel, positionLabel] {
            label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            label.textColor = .secondaryLabelColor
            label.lineBreakMode = .byTruncatingTail
            footer.addSubview(label)
        }
        positionLabel.alignment = .right
        footer.addSubview(restartButton)
        addSubview(gutter)
        addSubview(terminal)
        addSubview(footer)
        registerForDraggedTypes([.fileURL])
        refreshColors()
        needsLayout = true
    }

    required init?(coder: NSCoder) { nil }

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { needsLayout = true }
        super.setFrameSize(newSize)
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        draggingUpdated(sender)
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingSourceOperationMask.contains(.copy),
              terminal.terminalInputStateSnapshot()?.isAlternateBuffer == false,
              terminal.canInsertAtShellPrompt(), droppedPaths(from: sender) != nil else { return [] }
        return .copy
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard let paths = droppedPaths(from: sender), let state = terminal.terminalInputStateSnapshot(),
              !state.isAlternateBuffer,
              terminal.insertAtShellPrompt(paths, bracketed: state.bracketedPasteMode) else { return false }
        window?.makeFirstResponder(terminal)
        return true
    }

    private func droppedPaths(from sender: any NSDraggingInfo) -> String? {
        let pasteboard = sender.draggingPasteboard
        guard let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] else {
            return nil
        }
        return Self.shellPaths(urls)
    }

    static func shellPaths(_ urls: [URL]) -> String? {
        guard !urls.isEmpty else { return nil }
        var paths: [String] = []
        let unquoted = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789/._-")
        for url in urls {
            let path = url.path
            guard url.isFileURL, path.hasPrefix("/"),
                  !path.unicodeScalars.contains(where: {
                      $0.properties.generalCategory == .control || CharacterSet.newlines.contains($0)
                  }) else { return nil }
            if path.unicodeScalars.allSatisfy(unquoted.contains) {
                paths.append(path)
            } else {
                let literal = path.unicodeScalars.map { scalar in
                    switch scalar {
                    case "'": "'\\''"
                    case "\\": "'\\\\'"
                    default: String(scalar)
                    }
                }.joined()
                paths.append("'" + literal + "'")
            }
        }
        return paths.joined(separator: " ")
    }

    override func layout() {
        super.layout()
        let footerHeight = min(bounds.height, 27.0)
        let gutterWidth = min(bounds.width, 14.0)
        let contentHeight = max(0, bounds.height - footerHeight)
        terminal.frame = NSRect(x: gutterWidth, y: footerHeight, width: max(0, bounds.width - gutterWidth), height: contentHeight)
        gutter.frame = NSRect(x: 0, y: footerHeight, width: gutterWidth, height: contentHeight)
        footer.frame = NSRect(x: 0, y: 0, width: bounds.width, height: footerHeight)

        let buttonWidth = restartButton.isHidden ? 0 : min(bounds.width, restartButton.fittingSize.width)
        restartButton.frame = NSRect(x: max(0, bounds.width - buttonWidth - 6), y: 3, width: buttonWidth, height: 21)
        let available = max(0, bounds.width - buttonWidth - 16)
        let positionWidth = min(available * 0.6, positionLabel.fittingSize.width)
        positionLabel.frame = NSRect(x: 8 + available - positionWidth, y: 5, width: positionWidth, height: 17)
        profileLabel.frame = NSRect(x: 8, y: 5, width: max(0, available - positionWidth - 6), height: 17)
        scheduleRefresh()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshColors()
    }

    func refreshColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            footer.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
            gutter.layer?.backgroundColor = terminal.nativeBackgroundColor.cgColor
        }
        gutter.needsDisplay = true
    }

    func showExit(_ message: String) {
        finished = message
        restartButton.isHidden = false
        scheduleRefresh()
    }

    func scheduleRefresh() {
        guard !refreshScheduled else { return }
        refreshScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.refreshScheduled = false
            self.refresh()
        }
    }

    private func refresh() {
        guard let snapshot = terminal.terminalContentSnapshot(region: .viewport) else { return }
        let dimensions = snapshot.dimensions
        let offset = max(0, snapshot.liveTopRow - snapshot.capturedRange.lowerBound)
        let profileText = "\(terminal.profile.name)  ·  \(dimensions.cols) × \(dimensions.rows)"
        let position = finished ?? (offset > 0 ? "\(offset) lines above live" : "Live")
        if profileLabel.stringValue != profileText || positionLabel.stringValue != position {
            profileLabel.stringValue = profileText
            positionLabel.stringValue = position
            needsLayout = true
        }
        let cellHeight = terminal.getOptimalFrameSize().height / CGFloat(max(dimensions.rows, 1))
        let markers: [CommandGutter.Marker] = snapshot.bufferKind == .alt ? [] : snapshot.rows.enumerated().compactMap { index, row in
            guard let status = terminal.commandStatus(for: row) else { return nil }
            return .init(y: (CGFloat(index) + 0.5) * cellHeight, success: status == 0)
        }
        gutter.markers = markers
    }

    @objc private func restartShell() {
        (window as? TerminalWindow)?.restartShell(in: terminal)
    }
}

@MainActor
private final class CommandGutter: NSView {
    struct Marker: Equatable {
        let y: CGFloat
        let success: Bool
    }

    var markers: [Marker] = [] {
        didSet { if markers != oldValue { needsDisplay = true } }
    }
    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        for marker in markers {
            let x = bounds.midX
            let y = marker.y
            let path = NSBezierPath()
            path.move(to: NSPoint(x: x, y: y - 3))
            path.line(to: NSPoint(x: x + 3, y: y))
            path.line(to: NSPoint(x: x, y: y + 3))
            path.line(to: NSPoint(x: x - 3, y: y))
            path.close()
            (marker.success ? NSColor.systemGreen : NSColor.systemRed).setFill()
            path.fill()
        }
    }
}
