# SwiftyTerm

SwiftyTerm is a native macOS terminal emulator written in Swift and AppKit. It uses [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) to run local shells and render terminal output. It supports tabs, split panes, scrollback search, saved profiles and workspaces, reusable command snippets, and a Keychain-backed password manager.

## Build and run

SwiftyTerm targets macOS 14 or later. Building from source requires Apple developer tools with Swift 6.2 or later, as required by the pinned SwiftTerm dependency.

Run these commands from the project directory to build and open the app:

```sh
./scripts/build-app.sh
open dist/SwiftyTerm.app
```

The script builds a release executable, packages the icon and shell integration scripts, and signs the app locally. To run a development build directly, use `swift run`.

## Default shortcuts

| Action | Shortcut |
| --- | --- |
| Open a separate window | ⌘N |
| Open a tab | ⌘T |
| Switch to tab 1–9 | ⌘1–⌘9 |
| Cycle through tabs | ⌘[ / ⌘] |
| Split right or down | ⌘D / ⌘⇧D |
| Focus the previous or next pane | ⌘⌥← / ⌘⌥→ |
| Close the active pane or the whole tab | ⌘W / ⌘⇧W |
| Find in scrollback | ⌘F, then Return or ⇧Return |
| Clear scrollback | ⌘K |
| Zoom text in the active pane | ⌘= / ⌘− / ⌘0 to reset |
| Open the command palette | ⌘⇧P |
| Toggle the Snippets sidebar | ⌘⇧B |
| Open Settings | ⌘, |
| Toggle Quick Terminal while SwiftyTerm is running | Control–Option–backtick (``` ` ```) |
| Jump to the previous or next command with shell integration enabled | ⌘↑ / ⌘↓ |

Use **SwiftyTerm → Keyboard Shortcuts…** to change supported shortcuts. Quick Terminal is also available under **Terminal → Quick Terminal**.

Use **File → New Window** to open a separate window. It opens slightly offset from the current window and shifts inward near screen edges.

## Profiles and workspaces

Save a profile under **Profiles → Save Profile…** to reuse a shell, starting directory, font, and colors. Open the profile from the same menu, choose **Default for New Tabs**, or use **Apply Appearance** to restyle the active pane.

When saving a profile, choose an executable shell file and a starting directory your account can access.

If the default profile’s starting directory is unavailable, an ordinary new tab or Quick Terminal starts in your home directory with the profile’s shell and appearance. SwiftyTerm uses the saved starting directory again when it becomes available.

Arrange tabs and split panes, then choose **Workspaces → Save Current Layout…**. Opening a saved workspace adds its tabs and starts new shells in the saved directories. Choose **Workspaces → Open on Startup** to restore that layout at launch, or select **Regular Tab** to use the default profile.

## File and folder paths

At a local shell prompt, type `scp` followed by a space, then drag a file or folder from Finder onto the pane. SwiftyTerm inserts the full path at the cursor. You can drop several items at once, and paths with spaces or shell punctuation are quoted automatically. Finish the command and press Return when you’re ready to run it.

Drop at an unquoted argument position, such as after `scp `. If you already typed an opening quote, remove it before dropping the file.

## Snippets and passwords

Choose **Snippets → Save Snippet…** to save a command. Use a placeholder such as `{{directory}}` for a value you want to fill in later. The Snippets menu, searchable sidebar, and command palette all use the same saved snippets. Placeholder values update the command preview as you type. Choose **Copy Command** to copy the preview or **Insert at Prompt** to review it in the shell before pressing Return.

The command palette supports partial words and abbreviations such as `fs` for **Find in Scrollback**. Results that match the accents you type rank ahead of accent-insensitive matches.

The Snippets sidebar is also available in Quick Terminal.

Use **Window → Password Manager** to add, replace, or remove saved passwords. Passwords are stored in macOS Keychain. When the selected pane is waiting at a password prompt with echo disabled, select an entry and confirm **Type Password**. SwiftyTerm sends the password directly to the pane and leaves submission to you.

## Shell integration

In **SwiftyTerm → Settings…**, turn Fish and Zsh integration **On**, then open a new Fish or Zsh pane. Integration adds green and red gutter markers for successful and failed commands. Use ⌘↑ and ⌘↓ to navigate, then **Terminal → Copy Command Output** to copy the selected command’s output. SwiftyTerm loads its hooks for the shells it starts and leaves your shell startup files intact.

## Sync with iCloud Drive

On each Mac, sign in to the same Apple Account and enable iCloud Drive. In **SwiftyTerm → iCloud Sync…**, choose the same private folder inside iCloud Drive on each Mac. SwiftyTerm syncs saved profiles, snippets, workspaces, the startup workspace, application settings, keyboard shortcuts, and sidebar visibility.

When a Mac first joins, the shared version takes precedence for existing settings or items with the same name. Local items with unique names are added. Settings remain available offline and sync when iCloud Drive catches up. The **iCloud Sync…** menu shows the last check and offers **Sync Now** or **Turn Off…**. Passwords remain in macOS Keychain. Home-relative paths adapt to each Mac, while other paths and custom fonts must be available on the Mac that uses them.

SwiftyTerm retries the sync folder if iCloud Drive is temporarily unavailable. If local terminal preferences are unreadable, sync pauses for that session to protect the shared settings.

## Project layout

- [`Sources/SwiftyTerm`](Sources/SwiftyTerm) contains the AppKit interface, terminal layouts, settings, and Keychain integration.
- [`ShellIntegration`](Sources/SwiftyTerm/ShellIntegration) contains the bundled Fish and Zsh hooks.
- [`scripts/build-app.sh`](scripts/build-app.sh) packages the app into `dist/SwiftyTerm.app`.
- [`Package.resolved`](Package.resolved) pins the dependency versions used by the release build.
