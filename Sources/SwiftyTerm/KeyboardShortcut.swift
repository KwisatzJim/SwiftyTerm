import AppKit

struct KeyboardShortcut: Hashable {
    let key: String
    let modifiers: NSEvent.ModifierFlags

    private static let arrows = [
        "up": String(UnicodeScalar(NSUpArrowFunctionKey)!),
        "down": String(UnicodeScalar(NSDownArrowFunctionKey)!),
        "left": String(UnicodeScalar(NSLeftArrowFunctionKey)!),
        "right": String(UnicodeScalar(NSRightArrowFunctionKey)!),
    ]

    init(key: String, modifiers: NSEvent.ModifierFlags) {
        self.key = key.lowercased()
        self.modifiers = modifiers.intersection([.command, .option, .control, .shift])
    }

    init?(description: String) {
        let parts = description.lowercased().split(separator: "+", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard let name = parts.last else { return nil }
        let key: String
        if let arrow = Self.arrows[name] {
            key = arrow
        } else if name.count == 1, let character = name.first, character.isASCII,
                  !character.isWhitespace, name != "+" {
            key = name
        } else {
            return nil
        }
        var modifiers: NSEvent.ModifierFlags = []
        for part in parts.dropLast() {
            let flag: NSEvent.ModifierFlags
            switch part {
            case "cmd", "command": flag = .command
            case "shift": flag = .shift
            case "option", "alt": flag = .option
            case "control", "ctrl": flag = .control
            default: return nil
            }
            guard !modifiers.contains(flag) else { return nil }
            modifiers.insert(flag)
        }
        guard modifiers.contains(.command) else { return nil }
        self.init(key: key, modifiers: modifiers)
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.key == rhs.key && lhs.modifiers == rhs.modifiers
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(key)
        hasher.combine(modifiers.rawValue)
    }
}
