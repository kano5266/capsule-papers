/* the papers command as Settings and Welcome offer it: its link on the PATH, and the agents' skill, which the command
   itself writes, so the app and the terminal set agents up the same way */
import AppKit
import SwiftUI

@MainActor final class PapersCommand: ObservableObject {
  static let shared = PapersCommand()

  /* beside the app's own binary (build.sh) */
  static var cli: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/papers-cli") }
  /* on every Mac's PATH (/etc/paths); root's, so written with the administrator's password */
  static var link: URL {
    return URL(fileURLWithPath: "/usr/local/bin/papers")
  }
  /* where a Homebrew cask's binary stanza links it on Apple silicon */
  static let homebrew = URL(fileURLWithPath: "/opt/homebrew/bin/papers")

  enum Tool { case missing, installed, elsewhere, homebrew, other }
  enum Skills { case none, missing, current, elsewhere, older }

  @Published private(set) var tool: Tool = .missing
  @Published private(set) var skills: Skills = .none
  @Published private(set) var agents: [String] = []   /* found on this Mac, as the command names them */
  @Published private(set) var busy = false

  func refresh() {
    tool = Self.toolState()
    let cli = Self.cli.path
    Task.detached {
      let rows = Self.status(cli)
      await MainActor.run { self.take(rows) }
    }
  }

  private static func toolState() -> Tool {
    if points(homebrew) == .ours { return .homebrew }
    switch points(link) {
    case .ours: return .installed
    case .papers: return .elsewhere
    case .nothing: return .missing
    case .other: return .other
    }
  }
  private enum Points { case ours, papers, nothing, other }
  /* a link to this Papers' command, to another Papers' (moved, or a copy), nothing there, or something else */
  private static func points(_ at: URL) -> Points {
    let fm = FileManager.default
    guard let dest = try? fm.destinationOfSymbolicLink(atPath: at.path) else {
      return fm.fileExists(atPath: at.path) ? .other : .nothing
    }
    let target = URL(fileURLWithPath: dest, relativeTo: at.deletingLastPathComponent()).standardizedFileURL
    if target.resolvingSymlinksInPath().path == cli.resolvingSymlinksInPath().path { return .ours }
    return target.path.hasSuffix("/Contents/MacOS/papers-cli") ? .papers : .other
  }

  private struct Row { let agent: String; let found: Bool; let state: String; let path: String }
  nonisolated private static func status(_ cli: String) -> [Row] {
    guard let out = run(cli, ["skill", "status", "--json"]),
          let o = try? JSONSerialization.jsonObject(with: out) as? [String: Any], let rows = o["agents"] as? [[String: Any]] else { return [] }
    return rows.compactMap { r in
      guard let a = r["agent"] as? String, let f = r["found"] as? Bool, let s = r["skill"] as? String, let p = r["path"] as? String else { return nil }
      return Row(agent: a, found: f, state: s, path: p)
    }
  }
  private func take(_ rows: [Row]) {
    let found = rows.filter(\.found)
    agents = found.map(\.agent)
    var folders: [String: String] = [:]
    for r in found { folders[r.path] = r.state }
    let states = Set(folders.values)
    if found.isEmpty { skills = .none }
    else if states.contains("missing") { skills = .missing }
    else if states.contains("outdated") {
      /* the stub names the command by its path: another path is another Papers, the same one an older version's stub */
      let ours = folders.filter { $0.value == "outdated" }.keys.allSatisfy { dir in
        (try? String(contentsOfFile: dir + "/SKILL.md", encoding: .utf8))?.contains("\"\(Self.cli.path)\"") ?? false
      }
      skills = ours ? .older : .elsewhere
    } else { skills = .current }
  }

  func setUpAgents() { skill("setup") }
  func removeAgents() { skill("remove") }
  private func skill(_ verb: String) {
    busy = true
    let cli = Self.cli.path
    Task.detached {
      _ = Self.run(cli, ["skill", verb])
      let rows = Self.status(cli)
      await MainActor.run { self.take(rows); self.busy = false }
    }
  }

  /* the CLI not on the PATH yet, nor someone else's there */
  var needsTool: Bool { [.missing, .elsewhere].contains(tool) }
  /* Welcome's Install: the CLI when it is not there, through the password, then the skill whatever the password's answer */
  func installBoth() {
    if needsTool { installTool { self.setUpAgents() } } else { setUpAgents() }
  }
  func installTool(then: (() -> Void)? = nil) {
    shell("/bin/mkdir -p \(Self.quoted(Self.link.deletingLastPathComponent().path)) && /bin/ln -sfn \(Self.quoted(Self.cli.path)) \(Self.quoted(Self.link.path))", then: then)
  }
  func removeTool() {
    guard [.installed, .elsewhere].contains(tool) else { return }
    shell("/bin/rm -f \(Self.quoted(Self.link.path))")
  }
  /* as the administrator, through macOS's own password sheet; a cancel leaves things as they were */
  private func shell(_ command: String, then: (() -> Void)? = nil) {
    busy = true
    let script = "do shell script \"\(command.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\" with administrator privileges"
    Task.detached {
      let p = Process(), err = Pipe()
      p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
      p.arguments = ["-e", script]
      p.standardError = err
      try? p.run(); p.waitUntilExit()
      let said = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
      let failed = p.terminationStatus != 0 && !said.contains("-128")
      await MainActor.run {
        self.busy = false
        self.tool = Self.toolState()
        if failed {
          let a = NSAlert()
          a.messageText = String(localized: "The papers command couldn’t be changed.")
          a.informativeText = said.trimmingCharacters(in: .whitespacesAndNewlines)
          a.runModal()
        }
        then?()
      }
    }
  }

  nonisolated private static func quoted(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
  nonisolated private static func run(_ cli: String, _ args: [String]) -> Data? {
    let p = Process(), out = Pipe()
    p.executableURL = URL(fileURLWithPath: cli)
    p.arguments = args
    p.standardOutput = out
    p.standardError = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return nil }
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return p.terminationStatus == 0 ? data : nil
  }

  /* "Claude Code and Codex" */
  var agentNames: String { agents.formatted(.list(type: .and)) }
  /* agents found whose skill is not this Papers' yet */
  var unset: Bool { [.missing, .elsewhere, .older].contains(skills) }
}

/* Settings, Library: the command for Terminal, and the agents */
struct CommandLineSection: View {
  @ObservedObject private var command = PapersCommand.shared
  /* what will happen said first, before macOS asks for the password */
  @State private var asking: Ask?
  enum Ask { case install, remove }

  var body: some View {
    Section {
      LabeledContent {
        switch command.tool {
        case .missing: Button("Install…") { asking = .install }
        case .installed: Button("Remove") { asking = .remove }
        case .elsewhere: Button("Update") { asking = .install }
        case .homebrew, .other: EmptyView()
        }
      } label: {
        Text("“papers” command", comment: "Settings: the Terminal command named papers")
        switch command.tool {
        case .missing: Text("Lets you type papers in Terminal.")
        case .installed: Text("Installed in /usr/local/bin")
        case .elsewhere: Text("Points to Papers at another place")
        case .homebrew: Text("Installed by Homebrew")
        case .other: Text("Another papers command is in /usr/local/bin")
        }
      }
      LabeledContent {
        switch command.skills {
        case .none, .missing: Button("Set Up") { command.setUpAgents() }.disabled(command.skills == .none)
        case .current: Button("Remove") { command.removeAgents() }
        case .elsewhere, .older: Button("Update") { command.setUpAgents() }
        }
      } label: {
        Text("Agents")
        switch command.skills {
        case .none: Text("None found on this Mac")
        case .missing: Text(verbatim: command.agentNames)
        case .current: Text("Set up for \(command.agentNames)")
        case .elsewhere: Text("Set up for Papers at another place")
        case .older: Text("Set up by an older Papers")
        }
      }
    } header: {
      Text("Command line")
    } footer: {
      Text("Agents set up here find, cite and add papers in your library with the papers command.")
        .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
    }
    .disabled(command.busy)
    .onAppear { command.refresh() }
    .alert(asking == .remove ? Text("Remove the papers command?") : Text("Install the papers command?"),
           isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }), presenting: asking) { a in
      Button("Cancel", role: .cancel) {}
      if a == .remove { Button("Remove") { command.removeTool() } } else { Button("Install") { command.installTool() } }
    } message: { a in
      if a == .remove { Text("Papers will remove the link papers from /usr/local/bin. macOS will ask for your password.") }
      else { Text("Papers will put a link named papers in /usr/local/bin, so Terminal finds it. macOS will ask for your password.") }
    }
  }
}
