import Foundation
import SwiftTerm

@MainActor
struct ShellLaunch {
    let arguments: [String]
    let environment: [String]
    private static var privateZshDirectory: URL?

    init(executable: String, integrate: Bool) {
        let inherited = ProcessInfo.processInfo.environment
        var env: [String: String] = [:]
        for entry in Terminal.getEnvironmentVariables() {
            let parts = entry.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            if parts.count == 2 { env[String(parts[0])] = String(parts[1]) }
        }
        for key in ["PATH", "LANG", "LC_ALL", "LC_CTYPE", "SHELL", "ZDOTDIR", "XDG_CONFIG_HOME", "XDG_DATA_HOME"] {
            if let value = inherited[key] { env[key] = value }
        }
        env["TERM_PROGRAM"] = "SwiftyTerm"
        var args = ["-l", "-i"]
        if integrate, let hooks = Self.hooksDirectory {
            switch URL(fileURLWithPath: executable).lastPathComponent {
            case "zsh":
                if let wrappers = Self.zshDirectory(from: hooks) {
                    env["SWIFTYTERM_USER_ZDOTDIR"] = inherited["ZDOTDIR"] ?? FileManager.default.homeDirectoryForCurrentUser.path
                    env["SWIFTYTERM_HOOKS"] = wrappers.path
                    env["ZDOTDIR"] = wrappers.path
                }
            case "fish":
                env["SWIFTYTERM_FISH_HOOK"] = hooks.appendingPathComponent("integration.fish").path
                args += ["-C", "source \"$SWIFTYTERM_FISH_HOOK\"; set -e SWIFTYTERM_FISH_HOOK"]
            default:
                break
            }
        }
        arguments = args
        environment = env.map { "\($0.key)=\($0.value)" }
    }

    private static var hooksDirectory: URL? {
        let packaged = Bundle.main.url(forResource: "SwiftyTerm_SwiftyTerm", withExtension: "bundle")
            .flatMap(Bundle.init(url:))
        return (packaged ?? .module).url(forResource: "ShellIntegration", withExtension: nil)
    }

    private static func zshDirectory(from hooks: URL) -> URL? {
        if let privateZshDirectory { return privateZshDirectory }
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent("swiftyterm-zsh-\(UUID().uuidString)", isDirectory: true)
        do {
            try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            for name in [".zshenv", ".zprofile", ".zshrc", ".zlogin", "integration.zsh"] {
                try files.copyItem(at: hooks.appendingPathComponent(name), to: directory.appendingPathComponent(name))
            }
            privateZshDirectory = directory
            return directory
        } catch {
            try? files.removeItem(at: directory)
            return nil
        }
    }

    static func cleanUp() {
        guard let privateZshDirectory else { return }
        try? FileManager.default.removeItem(at: privateZshDirectory)
        Self.privateZshDirectory = nil
    }
}
