import AppKit
import CoreText

struct ShellProfile: Codable {
    var name: String
    var shell: String
    var directory: String
    var fontSize: Double?
    var foreground: String?
    var background: String?
    var fontName: String?

    static var standard: Self {
        Self(
            name: "Default",
            shell: ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh",
            directory: FileManager.default.homeDirectoryForCurrentUser.path
        )
    }

    private var canAccessStartingDirectory: Bool {
        let files = FileManager.default
        var isDirectory: ObjCBool = false
        return directory.hasPrefix("/") && files.fileExists(atPath: directory, isDirectory: &isDirectory)
            && isDirectory.boolValue && files.isExecutableFile(atPath: directory)
    }

    var usingHomeIfDirectoryUnavailable: Self {
        guard !canAccessStartingDirectory else { return self }
        var profile = self
        profile.directory = FileManager.default.homeDirectoryForCurrentUser.path
        return profile
    }

    var launchIssue: String? {
        guard canAccessStartingDirectory else {
            return "The starting directory for “\(name)” is unavailable.\n\n\(directory)"
        }
        let files = FileManager.default
        var shellIsDirectory: ObjCBool = false
        guard shell.hasPrefix("/"), files.fileExists(atPath: shell, isDirectory: &shellIsDirectory),
              !shellIsDirectory.boolValue, files.isExecutableFile(atPath: shell) else {
            return "The shell executable for “\(name)” is unavailable.\n\n\(shell)"
        }
        return nil
    }
}

struct TerminalAppearance: Codable {
    var fontSize: Double = 13
    var foreground: String?
    var background: String?
    var scrollback: Int?
    var shellIntegration: Bool?
    var fontName: String?

    var historyLimit: Int { scrollback ?? 20_000 }
    var integratesShell: Bool { shellIntegration ?? false }

    static func profileFont(_ name: String, size: Double) -> NSFont? {
        let path = (name as NSString).expandingTildeInPath
        guard path.hasPrefix("/") else { return NSFont(name: name, size: size) }
        let url = URL(fileURLWithPath: path)
        guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
              let descriptor = descriptors.first,
              let face = CTFontDescriptorCopyAttribute(descriptor, kCTFontNameAttribute) as? String else { return nil }
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        return NSFont(name: face, size: size)
    }

    @MainActor
    static func installedMonospaceFaces() -> [String] {
        let faces = NSFontManager.shared.availableFonts.compactMap { name -> String? in
            guard let font = NSFont(name: name, size: 13), font.isFixedPitch else { return nil }
            return font.displayName ?? font.fontName
        }
        return Set(faces).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    static func savedFontName(_ name: String) -> String? {
        guard let font = profileFont(name, size: 13), font.isFixedPitch else { return nil }
        return (name as NSString).expandingTildeInPath.hasPrefix("/") ? name : font.fontName
    }

    static func color(_ hex: String?) -> NSColor? {
        guard let hex else { return nil }
        let digits = hex.hasPrefix("#") ? hex.dropFirst() : hex[...]
        guard digits.count == 6, digits.allSatisfy({ $0.isASCII && $0.isHexDigit }),
              let rgb = UInt32(digits, radix: 16) else { return nil }
        return NSColor(
            srgbRed: CGFloat((rgb >> 16) & 255) / 255,
            green: CGFloat((rgb >> 8) & 255) / 255,
            blue: CGFloat(rgb & 255) / 255,
            alpha: 1
        )
    }
}

struct Snippet: Codable {
    var name: String
    var command: String

    private var placeholders: [Regex<(Substring, Substring)>.Match] {
        Array(command.matches(of: #/\{\{([a-zA-Z0-9_-]+)\}\}/#))
    }

    var fieldNames: [String] {
        var names: [String] = []
        for match in placeholders {
            let name = String(match.1)
            if !names.contains(name) { names.append(name) }
        }
        return names
    }

    func expanded(with values: [String: String]) -> String {
        let result = NSMutableString(string: command)
        for match in placeholders.reversed() {
            result.replaceCharacters(in: NSRange(match.range, in: command), with: values[String(match.1)] ?? "")
        }
        return result as String
    }
}

indirect enum PaneLayout: Codable {
    case shell(ShellProfile)
    case split(right: Bool, fraction: Double, first: PaneLayout, second: PaneLayout)

    var launchIssue: String? {
        switch self {
        case let .shell(profile): profile.launchIssue
        case let .split(_, _, first, second): first.launchIssue ?? second.launchIssue
        }
    }
}

struct Workspace: Codable {
    var name: String
    var tabs: [PaneLayout]
}

struct SavedItems: Codable {
    var profiles: [ShellProfile] = []
    var snippets: [Snippet] = []
    var workspaces: [Workspace] = []
    var defaultProfileName: String?
    var startupWorkspaceName: String?

    var startupWorkspace: Workspace? {
        workspaces.first { $0.name == startupWorkspaceName }
    }
}

@MainActor
func askForSnippet(_ snippet: Snippet?) -> Snippet? {
    let alert = NSAlert()
    alert.messageText = snippet == nil ? "Save Snippet" : "Edit Snippet"
    alert.addButton(withTitle: "Save")
    alert.addButton(withTitle: "Cancel")

    let form = NSView(frame: NSRect(x: 0, y: 0, width: 370, height: 174))
    let nameLabel = NSTextField(labelWithString: "Name")
    nameLabel.frame = NSRect(x: 0, y: 154, width: 370, height: 20)
    let name = NSTextField(string: snippet?.name ?? "")
    name.frame = NSRect(x: 0, y: 126, width: 370, height: 24)
    name.usesSingleLineMode = true
    let commandLabel = NSTextField(labelWithString: "Command (use {{field}} for an input)")
    commandLabel.frame = NSRect(x: 0, y: 94, width: 370, height: 20)
    let scroll = NSTextView.scrollableTextView()
    scroll.frame = NSRect(x: 0, y: 0, width: 370, height: 90)
    scroll.borderType = .bezelBorder
    guard let command = scroll.documentView as? NSTextView else { return nil }
    command.isRichText = false
    command.isAutomaticQuoteSubstitutionEnabled = false
    command.isAutomaticDashSubstitutionEnabled = false
    command.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
    command.string = snippet?.command ?? ""
    name.nextKeyView = command
    for view in [nameLabel, name, commandLabel, scroll] { form.addSubview(view) }
    alert.accessoryView = form
    alert.window.initialFirstResponder = name
    guard alert.runModal() == .alertFirstButtonReturn else { return nil }
    return Snippet(name: name.stringValue.trimmingCharacters(in: .whitespacesAndNewlines), command: command.string)
}

@MainActor
private final class FormControls: NSObject, NSTextFieldDelegate {
    var inputs: [NSTextField] = []
    var wells: [Int: NSColorWell] = [:]
    var preview: NSTextView?
    var expand: (([String]) -> String)?
    var copyButton: NSButton?

    func controlTextDidChange(_ notification: Notification) {
        if let field = notification.object as? NSTextField,
           let well = wells[field.tag], well.color != TerminalAppearance.color(field.stringValue) {
            well.color = TerminalAppearance.color(field.stringValue) ?? .clear
        }
        updatePreview()
    }

    func updatePreview() {
        guard let expand, let preview else { return }
        preview.string = expand(inputs.map(\.stringValue))
        copyButton?.isEnabled = !preview.string.isEmpty
    }

    @objc func pickColor(_ well: NSColorWell) {
        guard let color = well.color.usingColorSpace(.sRGB) else { return }
        let components = [color.redComponent, color.greenComponent, color.blueComponent]
        let hex = components.map { String(format: "%02X", Int(($0 * 255).rounded())) }.joined()
        inputs[well.tag].stringValue = "#\(hex)"
    }

    @objc func copyCommand() {
        updatePreview()
        guard let command = preview?.string, !command.isEmpty else { return }
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(command, forType: .string)
    }
}

@MainActor
func askForFields(
    _ title: String, fields: [(String, String)], confirm: String = "Save",
    colorRows: Set<Int> = [], fontRow: Int? = nil, preview: (([String]) -> String)? = nil
) -> [String]? {
    let alert = NSAlert()
    alert.messageText = title
    alert.addButton(withTitle: confirm)
    alert.addButton(withTitle: "Cancel")

    let width: CGFloat = 340
    let labelHeight: CGFloat = 20
    let fieldHeight: CGFloat = 24
    let labelGap: CGFloat = 4
    let rowGap: CGFloat = 12
    let rowHeight = labelHeight + labelGap + fieldHeight
    let previewHeight: CGFloat = preview == nil ? 0 : 137
    let formHeight = CGFloat(fields.count) * rowHeight + CGFloat(max(fields.count - 1, 0)) * rowGap + previewHeight
    let form = NSView(frame: NSRect(x: 0, y: 0, width: width, height: formHeight))
    let controls = FormControls()
    for (index, field) in fields.enumerated() {
        let (title, value) = field
        let top = formHeight - CGFloat(index) * (rowHeight + rowGap)
        let label = NSTextField(labelWithString: title)
        label.frame = NSRect(x: 0, y: top - labelHeight, width: width, height: labelHeight)
        let input: NSTextField
        if index == fontRow {
            let picker = NSComboBox()
            picker.addItems(withObjectValues: TerminalAppearance.installedMonospaceFaces())
            picker.completes = true
            picker.numberOfVisibleItems = 12
            picker.placeholderString = "Choose a font or enter a font file path"
            picker.stringValue = value.isEmpty || (value as NSString).expandingTildeInPath.hasPrefix("/")
                ? value
                : TerminalAppearance.profileFont(value, size: 13)?.displayName ?? value
            input = picker
        } else {
            input = NSTextField(string: value)
        }
        input.usesSingleLineMode = true
        input.tag = index
        input.delegate = controls
        let hasPicker = colorRows.contains(index)
        input.frame = NSRect(x: 0, y: top - rowHeight, width: hasPicker ? width - 50 : width, height: fieldHeight)
        form.addSubview(label)
        form.addSubview(input)
        controls.inputs.append(input)
        if hasPicker {
            let well = NSColorWell(frame: NSRect(x: width - 42, y: top - rowHeight, width: 42, height: fieldHeight))
            well.color = TerminalAppearance.color(value) ?? .clear
            well.colorWellStyle = .expanded
            well.tag = index
            well.target = controls
            well.action = #selector(FormControls.pickColor(_:))
            well.setAccessibilityLabel(title)
            controls.wells[index] = well
            form.addSubview(well)
        }
    }
    for (input, nextInput) in zip(controls.inputs, controls.inputs.dropFirst()) {
        input.nextKeyView = nextInput
    }
    if let preview {
        let label = NSTextField(labelWithString: "Command preview")
        label.frame = NSRect(x: 0, y: 103, width: width, height: 20)
        let scroll = NSTextView.scrollableTextView()
        scroll.frame = NSRect(x: 0, y: 30, width: width, height: 70)
        scroll.borderType = .bezelBorder
        if let text = scroll.documentView as? NSTextView {
            text.isEditable = false
            text.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            controls.preview = text
        }
        let copy = NSButton(title: "Copy Command", target: controls, action: #selector(FormControls.copyCommand))
        copy.frame = NSRect(x: 0, y: 0, width: 130, height: 25)
        controls.expand = preview
        controls.copyButton = copy
        controls.updatePreview()
        for view in [label, scroll, copy] { form.addSubview(view) }
    }
    alert.accessoryView = form
    alert.window.initialFirstResponder = controls.inputs.first
    let colorPanel = colorRows.isEmpty ? nil : NSColorPanel.shared
    let previousModalSetting = colorPanel?.worksWhenModal ?? false
    colorPanel?.worksWhenModal = true
    defer {
        for well in controls.wells.values where well.isActive { well.deactivate() }
        colorPanel?.worksWhenModal = previousModalSetting
    }
    guard alert.runModal() == .alertFirstButtonReturn else { return nil }
    return controls.inputs.map(\.stringValue)
}
