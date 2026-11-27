import Foundation

struct SettingsSyncConfiguration {
    var saved: SavedItems
    var appearance: TerminalAppearance
    var shortcuts: [String: String]
    var sidebarVisible: Bool

    static func supportsRecord(_ key: String) -> Bool {
        switch key {
        case "fontSize", "fontName", "foreground", "background", "scrollback", "shellIntegration",
             "shortcuts", "sidebar", "defaultProfile", "startupWorkspace":
            return true
        default:
            return key.hasPrefix("profile:") || key.hasPrefix("snippet:") || key.hasPrefix("workspace:")
        }
    }

    func records(home: String) throws -> [String: Data] {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var result = [
            "fontSize": try encoder.encode(appearance.fontSize),
            "fontName": try encoder.encode(appearance.fontName.map { Self.portablePath($0, home: home) }),
            "foreground": try encoder.encode(appearance.foreground),
            "background": try encoder.encode(appearance.background),
            "scrollback": try encoder.encode(appearance.scrollback),
            "shellIntegration": try encoder.encode(appearance.shellIntegration),
            "shortcuts": try encoder.encode(shortcuts),
            "sidebar": try encoder.encode(sidebarVisible),
            "defaultProfile": try encoder.encode(saved.defaultProfileName),
            "startupWorkspace": try encoder.encode(saved.startupWorkspaceName),
        ]
        for profile in saved.profiles {
            result["profile:\(profile.name)"] = try encoder.encode(profile.mappingPaths { Self.portablePath($0, home: home) })
        }
        for snippet in saved.snippets {
            result["snippet:\(snippet.name)"] = try encoder.encode(snippet)
        }
        for workspace in saved.workspaces {
            let portable = Workspace(name: workspace.name, tabs: workspace.tabs.map {
                $0.mappingPaths { Self.portablePath($0, home: home) }
            })
            result["workspace:\(workspace.name)"] = try encoder.encode(portable)
        }
        return result
    }

    init(saved: SavedItems, appearance: TerminalAppearance, shortcuts: [String: String], sidebarVisible: Bool) {
        self.saved = saved
        self.appearance = appearance
        self.shortcuts = shortcuts
        self.sidebarVisible = sidebarVisible
    }

    init(records: [String: Data], home: String) throws {
        let decoder = JSONDecoder()
        func decode<Value: Decodable>(_ key: String, default fallback: Value) throws -> Value {
            guard let data = records[key] else { return fallback }
            return try decoder.decode(Value.self, from: data)
        }
        func path(_ value: String) -> String {
            if value == "~" { return home }
            if value.hasPrefix("~/") { return home + String(value.dropFirst()) }
            return value
        }

        appearance = try TerminalAppearance(
            fontSize: decode("fontSize", default: TerminalAppearance().fontSize),
            foreground: decode("foreground", default: nil as String?),
            background: decode("background", default: nil as String?),
            scrollback: decode("scrollback", default: nil as Int?),
            shellIntegration: decode("shellIntegration", default: nil as Bool?),
            fontName: decode("fontName", default: nil as String?).map(path)
        )
        guard (8...72).contains(appearance.fontSize), (100...100_000).contains(appearance.historyLimit),
              appearance.foreground.map({ TerminalAppearance.color($0) != nil }) != false,
              appearance.background.map({ TerminalAppearance.color($0) != nil }) != false else {
            throw SettingsSyncError.unreadableFile("appearance")
        }
        shortcuts = try decode("shortcuts", default: [:])
        sidebarVisible = try decode("sidebar", default: false)
        saved = SavedItems()
        saved.defaultProfileName = try decode("defaultProfile", default: nil as String?)
        saved.startupWorkspaceName = try decode("startupWorkspace", default: nil as String?)
        for key in records.keys.sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending }) {
            guard let data = records[key] else { continue }
            if key.hasPrefix("profile:") {
                let profile = try decoder.decode(ShellProfile.self, from: data)
                guard key == "profile:\(profile.name)" else { throw SettingsSyncError.unreadableFile(key) }
                saved.profiles.append(profile.mappingPaths(path))
            } else if key.hasPrefix("snippet:") {
                let snippet = try decoder.decode(Snippet.self, from: data)
                guard key == "snippet:\(snippet.name)" else { throw SettingsSyncError.unreadableFile(key) }
                saved.snippets.append(snippet)
            } else if key.hasPrefix("workspace:") {
                let workspace = try decoder.decode(Workspace.self, from: data)
                guard key == "workspace:\(workspace.name)" else { throw SettingsSyncError.unreadableFile(key) }
                saved.workspaces.append(Workspace(name: workspace.name, tabs: workspace.tabs.map { $0.mappingPaths(path) }))
            }
        }
    }

    private static func portablePath(_ path: String, home: String) -> String {
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }
}

private extension ShellProfile {
    func mappingPaths(_ transform: (String) -> String) -> Self {
        var profile = self
        profile.shell = transform(shell)
        profile.directory = transform(directory)
        profile.fontName = fontName.map(transform)
        return profile
    }
}

private extension PaneLayout {
    func mappingPaths(_ transform: (String) -> String) -> Self {
        switch self {
        case let .shell(profile):
            return .shell(profile.mappingPaths(transform))
        case let .split(right, fraction, first, second):
            return .split(right: right, fraction: fraction, first: first.mappingPaths(transform), second: second.mappingPaths(transform))
        }
    }
}
