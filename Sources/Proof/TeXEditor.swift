// The jump back to the source: the person's editor opened at a line SyncTeX found (SyncTeX.swift), and the keys given
// back to it.
import AppKit

// the tools, by their full paths: an app opened from the Finder or the Dock has no shell's PATH
func tool(_ name: String) -> String {
    for dir in ["/opt/homebrew/bin", "/usr/local/bin", "/Library/TeX/texbin", "/usr/bin"] {
        let path = "\(dir)/\(name)"
        if FileManager.default.isExecutableFile(atPath: path) { return path }
    }
    return name
}

/// The app in front as the last request to show a line came in, since Proof does not come forward for one; given the
/// keys back after a jump to the source, as \lv does. Nil until an editor has asked.
nonisolated(unsafe) var editorApp: NSRunningApplication?

func noteEditor() {
    guard let front = NSWorkspace.shared.frontmostApplication,
          front.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
    editorApp = front
}

/// After Skim's presets (SKSyncPreferences), kept to the Vim family and the most used editors; any other through Other.
/// In `command`, `%app` is the app's path, `%file` the file quoted for the shell, `%line` the line.
struct TeXEditor {
    let name: String, apps: [String], ids: [String], program: String?, command: String
    init(name: String, app: String?, also: [String] = [], ids: [String], program: String?, command: String) {
        self.name = name; self.apps = (app.map { [$0] } ?? []) + also; self.ids = ids; self.program = program; self.command = command
    }
    var app: String? { apps.first }
    static let all: [TeXEditor] = [
        TeXEditor(name: "Neovim (vimtex)", app: nil, ids: [], program: "nvim", command: ""),
        // vimtex's own for Vim (its documentation: a Vim with +clientserver, the server vimtex started)
        TeXEditor(name: "Vim (vimtex)", app: nil, ids: [], program: "vim", command: "vim -v --not-a-term -T dumb -c \"VimtexInverseSearch %line %file\""),
        TeXEditor(name: "MacVim", app: "MacVim", ids: ["org.vim.MacVim"], program: nil,
               command: "\"%app/Contents/bin/mvim\" --remote-silent +%line %file"),
        TeXEditor(name: "VS Code", app: "Visual Studio Code", ids: ["com.microsoft.VSCode"], program: nil,
               command: "\"%app/Contents/Resources/app/bin/code\" --goto %file:%line"),
        // Cursor's and Zed's command once installed (their own menu's "Install … command"), else the one inside the app
        TeXEditor(name: "Cursor", app: "Cursor", ids: ["com.todesktop.230313mzl4w4u92"], program: nil,
               command: "{ command -v cursor >/dev/null && cursor --goto %file:%line; } || \"%app/Contents/Resources/app/bin/cursor\" --goto %file:%line"),
        TeXEditor(name: "Zed", app: "Zed", ids: ["dev.zed.Zed"], program: nil,
               command: "{ command -v zed >/dev/null && zed %file:%line; } || \"%app/Contents/MacOS/cli\" %file:%line"),
    ]
    /// The editor a command is, nil for one's own.
    static func preset(for command: String) -> TeXEditor? { all.first { $0.command == command } }
    /// Where its app is installed, nil when it is not (or it has none).
    var appURL: URL? {
        for id in ids { if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) { return u } }
        for app in apps {
            for dir in ["/Applications", NSHomeDirectory() + "/Applications", "/Applications/Setapp"] {
                let u = URL(fileURLWithPath: dir).appendingPathComponent(app + ".app")
                if FileManager.default.fileExists(atPath: u.path) { return u }
            }
        }
        return nil
    }
    var installed: Bool { app != nil ? appURL != nil : program.map { tool($0).hasPrefix("/") } ?? true }
    var throughVimtex: Bool { name.contains("vimtex") }
    var shown: String {
        if command.isEmpty { return "nvim --headless -c \"VimtexInverseSearch %line %file\"" }
        return appURL.map { command.replacingOccurrences(of: "%app", with: $0.path) } ?? command
    }
}

/// `done` hears, on the main thread, nil when the editor was asked, else why not.
func showInEditor(file: String, line: Int, done: @escaping (String?) -> Void = { _ in }) {
    if let app = editorApp, !app.isTerminated { NSApp.yieldActivation(to: app); app.activate() }
    let cmd = (UserDefaults.standard.string(forKey: "editor") ?? "").trimmingCharacters(in: .whitespaces)
    func failed(_ why: String) { DispatchQueue.main.async { done(why) } }
    var exe = "/bin/sh", args: [String], editor = TeXEditor.preset(for: cmd)
    if cmd.isEmpty {
        editor = TeXEditor.all[0]
        guard editor!.installed else { failed(String(localized: "\(editor!.name) is not installed", comment: "Cmd+click: the editor chosen in Settings")); return }
        exe = tool("nvim"); args = ["--headless", "-c", "VimtexInverseSearch \(line) '\(file.replacingOccurrences(of: "'", with: "''"))'"]
    } else {
        if let e = editor, !e.installed { failed(String(localized: "\(e.name) is not installed", comment: "Cmd+click: the editor chosen in Settings")); return }
        let quoted = "'" + file.replacingOccurrences(of: "'", with: "'\\''") + "'"
        args = ["-c", cmd.replacingOccurrences(of: "%app", with: editor?.appURL?.path ?? "")
            .replacingOccurrences(of: "%file", with: quoted).replacingOccurrences(of: "%line", with: String(line))]
    }
    let name = editor?.name ?? String(localized: "The editor", comment: "Cmd+click: one's own command, in a sentence")
    DispatchQueue.global().async {
        let p = Process(), err = Pipe()
        p.executableURL = URL(fileURLWithPath: exe); p.arguments = args
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/Library/TeX/texbin:" + (env["PATH"] ?? "/usr/bin:/bin")
        p.environment = env
        p.standardOutput = FileHandle.nullDevice; p.standardError = err
        do { try p.run() } catch { failed(String(localized: "\(name) could not be opened", comment: "Cmd+click: the command did not run")); return }
        p.waitUntilExit()
        if p.terminationStatus != 0 {
            let said = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                .split(separator: "\n").first.map(String.init) ?? ""
            failed(String(localized: "\(name) could not be opened", comment: "Cmd+click: the command did not run") + (said.isEmpty ? "" : ": " + said.prefix(80)))
        } else { DispatchQueue.main.async { done(nil) } }
    }
}
