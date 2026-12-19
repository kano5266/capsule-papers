/* the person's own installed agents, as capsule-agents lists them */
import AppKit
import SwiftUI

/* one of an agent's settings as it reports it (a model, a mode) */
package struct ChatOption: Identifiable, Equatable {
  package struct Value: Equatable { package let value: String; package let name: String; package let description: String }
  package let id: String
  let name: String
  let category: String
  var current: String
  let values: [Value]
  init?(_ m: [String: Any]) {
    guard let id = m["id"] as? String else { return nil }
    self.id = id
    name = m["name"] as? String ?? id
    category = m["category"] as? String ?? ""
    current = m["current"] as? String ?? ""
    values = (m["values"] as? [[String: Any]] ?? []).compactMap { v in
      guard let value = v["value"] as? String else { return nil }
      return Value(value: value, name: v["name"] as? String ?? value, description: v["description"] as? String ?? "")
    }
  }
  var currentName: String { values.first { $0.value == current }?.name ?? current }
  /* the model chosen, by its full name. Claude Code (2.1.339) names its default "Default (recommended)": signed in to
     an account its description begins with the model ("Opus 5.5 · Best for everyday, complex tasks"); with an API key
     or signed in to none, "Use the default model (currently Opus 5.5) · $4/$20 per Mtok", and the other models are
     named bare ("Opus"), their descriptions beginning "Opus 5.5 · " */
  var currentModel: String {
    guard let v = values.first(where: { $0.value == current }) else { return current }
    let parts = v.description.components(separatedBy: " · "), lead = parts[0]
    if let r = lead.range(of: #"(?<=\(currently )[^)]+(?=\))"#, options: .regularExpression) { return String(lead[r]) }
    if parts.count > 1, !lead.isEmpty, v.value == "default" || lead.hasPrefix(v.name + " ") { return lead }
    return v.name
  }
  /* ACP's categories, in the order shown; an effort is its thought_level */
  static let shown = ["model", "thought_level", "mode"]
  var title: String {
    switch category {
    case "model": return String(localized: "Model")
    case "thought_level": return String(localized: "Effort")
    default: return String(localized: "Mode")
    }
  }
}

@MainActor package final class ChatAgents: ObservableObject {
  package static let shared = ChatAgents()
  /* title: the program's own name, as the service gives it (Claude Code); signedIn: its last answer, false once a turn
     ended for want of a sign-in; app: the desktop app whose copy is used, nil for the terminal's install; install: its
     maker's page on installing it, while it is not installed */
  package struct Agent: Identifiable, Equatable {
    package let id: String
    var title = ""
    package let installed: Bool
    var signedIn: Bool?
    let options: [ChatOption]
    var app: String?
    var install: URL?
    var name: String { ChatAgents.name(id) }
  }
  @Published package private(set) var all: [Agent] = []
  @Published private(set) var signingIn: String?
  @Published private(set) var trouble: [String: String] = [:]   /* a sign-in that did not finish: the agent's words */
  private var asked = false
  private init() {}

  /* no id: no agent installed */
  package nonisolated static func name(_ id: String) -> String {
    if id.isEmpty { return String(localized: "No agent") }
    return ["claude": "Claude", "codex": "Codex", "antigravity": "Antigravity", "opencode": "OpenCode", "gemini": "Gemini", "qwen": "Qwen"][id] ?? id
  }
  package var installed: [Agent] { all.filter(\.installed) }
  package func title(_ id: String) -> String { all.first { $0.id == id }.map { $0.title.isEmpty ? $0.name : $0.title } ?? Self.name(id) }
  func signedIn(_ id: String) -> Bool? { all.first { $0.id == id }?.signedIn }

   // ---------- the app's defaults, for new conversations ----------

  static let agentKey = "chatAgent", defaultsKey = "chatDefaults"
  /* until one is chosen, the first agent found on this Mac; none, while none is found or the list is not yet known, for
     the service to choose by the same rule */
  package var defaultAgent: String { UserDefaults.standard.string(forKey: Self.agentKey) ?? installed.first?.id ?? "" }
  /* {agent: {option: value}} */
  var defaults: [String: [String: String]] { UserDefaults.standard.dictionary(forKey: Self.defaultsKey) as? [String: [String: String]] ?? [:] }
  package func setDefault(agent: String) {
    UserDefaults.standard.set(agent, forKey: Self.agentKey); objectWillChange.send()
    AgentsClient.shared.reopen()
  }
  func setDefault(_ option: String, _ value: String, of agent: String) {
    var d = defaults
    d[agent, default: [:]][option] = value
    UserDefaults.standard.set(d, forKey: Self.defaultsKey); objectWillChange.send()
    AgentsClient.shared.reopen()
  }

   // ---------- what the service knows of them ----------

  /* again: asked even when known, for a view that shows each agent's state */
  package func refresh(again: Bool = false) {
    guard again || !asked else { return }
    asked = true
    AgentsClient.shared.agents()
  }
  /* a turn's end as the service remembers it, so a card shows a sign-in's state before the next list */
  func heard(_ id: String, _ end: [String: Any]) {
    guard let i = all.firstIndex(where: { $0.id == id }) else { return }
    if end["signin"] as? Bool == true { all[i].signedIn = false }
    else if end["reason"] as? String == "done" { all[i].signedIn = true }
  }
  func signIn(_ id: String) {
    signingIn = id; trouble[id] = nil
    AgentsClient.shared.signIn(id)
  }
  func received(_ m: [String: Any]) {
    switch m["op"] as? String {
    case "agents":
      all = (m["list"] as? [[String: Any]] ?? []).compactMap { e in
        guard let id = e["id"] as? String else { return nil }
        return Agent(id: id, title: e["name"] as? String ?? "", installed: e["installed"] as? Bool ?? false, signedIn: e["signedIn"] as? Bool,
                     options: (e["options"] as? [[String: Any]] ?? []).compactMap(ChatOption.init), app: e["app"] as? String,
                     install: (e["install"] as? String).flatMap(URL.init(string:)))
      }
    case "signedIn":
      if let id = m["agent"] as? String {
        if signingIn == id { signingIn = nil }
        if m["ok"] as? Bool != true { trouble[id] = m["why"] as? String ?? String(localized: "The sign-in did not finish.") }
      }
    default: break
    }
  }
}

package struct ChatPill: View {
  @ObservedObject var chat: Chat
  @ObservedObject private var agents = ChatAgents.shared
  var type: ChatType
  package var body: some View {
    let model = chat.options.first { $0.category == "model" }
    Menu {
      if chat.agent.isEmpty, agents.installed.isEmpty {
        Text("None installed on this Mac")
      } else {
        let choices = agents.installed.isEmpty ? [ChatAgents.Agent(id: chat.agent, installed: true, signedIn: nil, options: [])] : agents.installed
        Picker(String(localized: "Agent"), selection: Binding(get: { chat.agent }, set: { chat.use(agent: $0) })) {
          ForEach(choices) { Text($0.name).tag($0.id) }
        }
        .pickerStyle(.inline)
      }
      ForEach(chat.options.filter { ChatOption.shown.contains($0.category) }) { o in
        Picker(o.title, selection: Binding(get: { o.current }, set: { chat.set(o.id, $0) })) {
          ForEach(o.values, id: \.value) { v in Text(ChatPill.say(v, of: o, agent: chat.agent)).tag(v.value) }
        }
        .pickerStyle(.inline)
      }
    } label: {
      let named = model.map { !$0.current.isEmpty } ?? false
      HStack(spacing: 4) {
        Text(ChatAgents.name(chat.agent) + (named ? " · " + (model?.currentModel ?? "") : ""))
        Image(systemName: "chevron.down").font(.system(size: 7, weight: .semibold))
      }
      .font(type.font(12)).foregroundStyle(.secondary).lineLimit(1)
      .padding(.horizontal, 11).frame(height: Self.height)
      .appGlass(in: Capsule(), interactive: true)
    }
    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
    .help(String(localized: "The agent, model and mode for this conversation"))
    .onAppear { agents.refresh() }
  }
  /* every capsule over the chat's field: its height, and the spring they move on (the palette's) */
  static let height: CGFloat = 26
  static let spring = Animation.spring(duration: 0.35, bounce: 0.35)
  static let leave = Animation.spring(duration: 0.2, bounce: 0)
  /* Claude Code's permission modes, and Codex's under the same ids, in the person's language; else as the agent names it */
  static func say(_ v: ChatOption.Value, of o: ChatOption, agent: String) -> String {
    guard ["claude", "codex"].contains(agent), o.category == "mode" else { return v.name }
    switch v.value {
    case "default": return String(localized: "Ask before edits")
    case "acceptEdits": return String(localized: "Accept edits")
    case "auto": return String(localized: "Auto")
    case "plan": return String(localized: "Plan")
    default: return v.name
    }
  }
}

/* the app's own prompts, as Readwise's Ghostreader ships its summary, then the person's: Claude Code's
   ~/.claude/commands, so one prompt serves the terminal and every app */
package enum ChatPrompts {
  /* file: the name of the person's file that rewords an app's own prompt */
  package struct Prompt: Identifiable {
    package let id: String; package let words: String; package var file = ""
    package init(id: String, words: String, file: String = "") { self.id = id; self.words = words; self.file = file }
  }
  /* a paper's summary: the agent told in English what to give */
  static var summary: Prompt {
    Prompt(id: String(localized: "Summarize this paper"),
           words: "Summarize this paper in five points: the problem, the method, the main result, its evidence, and one limitation. Give each point two or three sentences, with the paper's own numbers and terms.", file: "summarize")
  }
  static func all(own builtIn: [Prompt] = []) -> [Prompt] {
    let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/commands")
    let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "md" }
    let mine = files.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { u -> (name: String, prompt: Prompt)? in
      prompt(u).map { (u.deletingPathExtension().lastPathComponent, $0) }
    }
    let reworded = builtIn.map { b in mine.first { $0.name == b.file }.map { Prompt(id: b.id, words: $0.prompt.words, file: b.file) } ?? b }
    return reworded + mine.filter { m in !builtIn.contains { $0.file == m.name } }.map(\.prompt)
  }
  private static func prompt(_ u: URL) -> Prompt? {
    guard var text = try? String(contentsOf: u, encoding: .utf8) else { return nil }
    if text.hasPrefix("---\n"), let end = text.range(of: "\n---", range: text.index(text.startIndex, offsetBy: 4)..<text.endIndex) {
      text = String(text[end.upperBound...])
    }
    text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return nil }
    return Prompt(id: u.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "-", with: " "), words: text)
  }
}

/* the defaults for new conversations, and every agent Capsule knows, installed or not; a sign-in offered only for an
   agent whose last turn asked for one, since an agent signs in by its own means too */
package struct ChatAgentSettings: View {
  @ObservedObject private var agents = ChatAgents.shared
  private var app: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "" }
  package var body: some View {
    Group {
      if agents.all.isEmpty || !agents.installed.isEmpty {
        Section {
          defaults
        } header: { Text("New conversations") } footer: {
          Text("Where a new conversation starts. Each conversation can change its own in its field.")
        }
      }
      if !agents.all.isEmpty {
        Section {
          ForEach(agents.all) { row($0) }
        } header: { Text("Agents on this Mac") } footer: {
          if agents.installed.isEmpty { linked(String(localized: "Chat needs one of these installed on this Mac. Install one from its maker's site (\(missing)), then open Settings again.")) }
          else {
            VStack(alignment: .leading, spacing: 8) {
              Text("Each agent is a program on this Mac and uses its own account. \(app) doesn't sign in to these services. Sign in through the agent itself; when one asks for a sign-in, \(app) offers it here and in the chat.")
              if !missing.isEmpty { linked(String(localized: "To add an agent, install it from its maker's site: \(missing).")) }
            }
          }
        }
      }
    }
    .onAppear { agents.refresh(again: true) }
  }
  /* the agents not installed, each a Markdown link to its maker's page, in the language's list */
  private var missing: String {
    agents.all.filter { !$0.installed }.map { a in a.install.map { "[\(a.title)](\($0.absoluteString))" } ?? a.title }
      .formatted(.list(type: .and, width: .narrow))
  }
  private func linked(_ markdown: String) -> Text { Text((try? AttributedString(markdown: markdown)) ?? AttributedString(markdown)) }
  @ViewBuilder private var defaults: some View {
    let chosen = agents.defaultAgent
    Picker("Agent", selection: Binding(get: { chosen }, set: { agents.setDefault(agent: $0) })) {
      ForEach(agents.installed) { Text($0.title).tag($0.id) }
      if !agents.installed.contains(where: { $0.id == chosen }) { Text(agents.title(chosen)).tag(chosen) }
    }
    if let a = agents.all.first(where: { $0.id == chosen }) {
      ForEach(a.options.filter { ChatOption.shown.contains($0.category) }) { o in
        let value = agents.defaults[chosen]?[o.id] ?? o.current
        Picker(selection: Binding(get: { value }, set: { agents.setDefault(o.id, $0, of: chosen) })) {
          ForEach(o.values, id: \.value) { v in Text(ChatPill.say(v, of: o, agent: chosen)).tag(v.value) }
        } label: {
          Text(o.title)
          if o.category == "mode", let does = Self.does(value, agent: chosen) { Text(does) }
        }
      }
    }
  }
  @ViewBuilder private func row(_ a: ChatAgents.Agent) -> some View {
    let asked = a.installed && a.signedIn == false
    LabeledContent {
      if agents.signingIn == a.id { ProgressView().controlSize(.small) }
      else if !a.installed { Text("Not installed") }
      else if asked { Button("Sign In…") { agents.signIn(a.id) } }
      else { Text("Installed") }
    } label: {
      Text(a.title.isEmpty ? a.name : a.title).foregroundStyle(a.installed ? .primary : .secondary)
      if a.installed, let app = a.app { Text("From the \(app) app") }
      if asked { Text("Asked for a sign-in") }
      /* OpenCode's ACP session runs in its background service, which takes no per-session permissions (#215) */
      if a.id == "opencode" { Text("Decides its own permissions. It may run commands, use the web and read other folders without asking.") }
    }
    if let why = agents.trouble[a.id] { Text(why).font(.callout).foregroundStyle(.secondary) }
  }
  /* what Claude Code's and Codex's modes let it do; another agent's modes are its own to explain */
  static func does(_ mode: String, agent: String) -> String? {
    guard ["claude", "codex"].contains(agent) else { return nil }
    switch mode {
    case "default": return String(localized: "Asks before it changes a file.")
    case "acceptEdits": return String(localized: "Changes files without asking.")
    case "auto": return String(localized: "Acts without asking; stops what looks risky.")
    case "plan": return String(localized: "Reads and plans; changes nothing.")
    default: return nil
    }
  }
  package init() {}
}

/* the prompts over the chat's field as a chain of springs, index 0 nearest the field: the nearest springs to its place,
   each next one follows the one below it and weakly its own place, so the model pill coming in pushes the stack up in a
   ripple and going pulls it down. Each prompt's displacement from where the layout puts it: a jump of the layout (the
   pill's 32 points, the ring's 5) is set here at once and the springs bring it back. Tuned numerically: each prompt 40
   ms after the one below, 5 to 7 points past, five settled in 0.8 s */
final class PillChain: ObservableObject {
  @Published private(set) var moving = false
  private var d: [Double] = []
  private var v: [Double] = []
  private var pill: Bool?
  private var ring: Bool?
  private var last: Date?

  func follow(count: Int, pill: Bool, ring: Bool) {
    if d.count != count { d = Array(repeating: 0, count: count); v = d }
    var kicked = false
    if let was = self.pill, was != pill { for i in d.indices { d[i] += pill ? Double(ChatPill.height + 6) : -Double(ChatPill.height + 6) }; kicked = true }
    if let was = self.ring, was != ring { for i in d.indices { d[i] += ring ? 5 : -5 }; kicked = true }
    self.pill = pill; self.ring = ring
    if kicked, !d.isEmpty, !moving { last = nil; DispatchQueue.main.async { self.moving = true } }
  }

  func step(_ now: Date) {
    defer { last = now }
    guard moving, let l = last else { return }
    let dt = min(now.timeIntervalSince(l), 1.0 / 30), n = 8, h = dt / Double(n)
    let (k0, c0) = (250.0, 2 * 0.5 * 250.0.squareRoot())
    let (kc, cc) = (120.0, 2 * 0.6 * 120.0.squareRoot())
    let (ka, ca) = (40.0, 2 * 0.6 * 40.0.squareRoot())
    for _ in 0..<n {
      var a = [Double](repeating: 0, count: d.count)
      for i in d.indices {
        a[i] = i == 0 ? -k0 * d[i] - c0 * v[i] : -kc * (d[i] - d[i - 1]) - cc * (v[i] - v[i - 1]) - ka * d[i] - ca * v[i]
      }
      for i in d.indices { v[i] += a[i] * h; d[i] += v[i] * h }
    }
    if d.allSatisfy({ abs($0) < 0.05 }) && v.allSatisfy({ abs($0) < 0.5 }) {
      d = d.map { _ in 0 }; v = d
      DispatchQueue.main.async { self.moving = false }
    }
  }

  func offset(_ i: Int) -> CGFloat { i < d.count ? CGFloat(d[i]) : 0 }
}

/* the model pill grows from 85 % of its size as it comes, past it and back */
struct PillPop: ViewModifier {
  @State private var grown = false
  func body(content: Content) -> some View {
    content.scaleEffect(grown ? 1 : 0.85, anchor: .leading)
      .onAppear { withAnimation(ChatPill.spring) { grown = true } }
  }
}
