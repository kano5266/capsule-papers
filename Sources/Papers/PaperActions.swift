/* Papers' window for agents, after Rex's actions and inspect: the commands of the registry an agent may run
   (AppCommands.Command.agent) and what the window shows. The papers command reaches them through the tool server, a
   paper's Chat as its tools list_actions, run_action and get_state */
import AppKit
import PDFKit
import PapersCore

@MainActor enum PaperActions {
  private static var shelf: Shelf? { Libraries.current?.shelf }

  static let tools: [[String: Any]] = [
    ToolServer.tool("list_actions", "Papers' actions", "The actions run_action can run in Papers' window: each one's id, title, its use (shows: changes what the window shows; quiet: changes the library and leaves the window as it is; asks: needs the person's yes), its argument when it takes one, whether it acts on papers, and whether it applies now."),
    ToolServer.tool("run_action", "Run an action in Papers", "Runs one of list_actions' actions in Papers' window, as its menu item or key would, with Papers' Undo. An action that acts on papers acts on the papers given, else on those chosen in the window; the window's selection stays as it is.",
                    ["id": ["type": "string", "description": "The action's id."],
                     "argument": ["type": "string", "description": "Its argument, when list_actions names one."],
                     "papers": ["type": "array", "items": ["type": "string"], "description": "Papers' keys, for an action that acts on papers."]],
                    required: ["id"], reads: false),
    ToolServer.tool("get_state", "What Papers' window shows", "The window's open tabs, the one shown (a paper with its page, or the library), the list, the search and the tag filter, the papers chosen and the card's page."),
  ]

  static func call(_ tool: String, _ args: [String: Any]) -> [String: Any]? {
    switch tool {
    case "list_actions": return ToolServer.json(["actions": list()])
    case "run_action": return run(args["id"] as? String ?? "", args["argument"] as? String, papers: args["papers"] as? [String] ?? [])
    case "get_state": return ToolServer.json(state())
    default: return nil
    }
  }

  static func list() -> [[String: Any]] {
    AppCommands.shared.forAgents.map { c in
      var row: [String: Any] = ["id": c.id, "title": c.titleNow, "use": c.agent?.rawValue ?? "", "papers": c.onChosen, "applies": c.applies]
      if let a = c.argument { row["argument"] = a }
      return row
    }
  }

  /* an agent's run is given a string, never nil: nil is a hand's press, which toggles */
  static func run(_ id: String, _ argument: String?, papers: [String]) -> [String: Any] {
    func bad(_ s: String) -> [String: Any] { ToolServer.text(s, bad: true) }
    guard let shelf else { return bad("Capsule Papers has no library open.") }
    guard let c = AppCommands.shared.forAgents.first(where: { $0.id == id }) else { return bad("No action \(id). list_actions names them.") }
    if c.agent == .asks { return bad("\(c.titleNow) needs the person's yes, which Papers cannot ask for yet: tell the person to do it.") }
    let given = argument ?? ""
    if let a = c.argument, given.isEmpty { return bad("\(id) takes an argument: \(a).") }
    let unknown = papers.filter { shelf.paper($0) == nil }
    if !unknown.isEmpty { return bad("No paper \(unknown.joined(separator: ", ")) in the library.") }
    var ran = false
    let go = { if c.applies { c.run?(given); ran = true } }
    if c.onChosen && !papers.isEmpty { shelf.acting(on: papers, go) } else { go() }
    guard ran else { return bad("\(c.titleNow) does not apply now" + (c.onChosen ? (papers.isEmpty ? ": no paper is chosen, so name the papers." : " to those papers.") : ".")) }
    return ToolServer.json(["ran": id, "use": c.agent?.rawValue ?? ""])
  }

  /* what a paper's Chat is told before each question (Chat.looking): the window as state() names it, and what "this"
     and "these" mean. Lists cut at eight, so a long selection costs a line, not the turn */
  static func looking(chat key: String) -> String? {
    guard let shelf else { return nil }
    let s = state()
    func name(_ k: String) -> String { "\(k) (\(shelf.paper(k)?.title ?? k))" }
    func few(_ keys: [String], _ say: (String) -> String) -> String {
      keys.prefix(8).map(say).joined(separator: ", ") + (keys.count > 8 ? ", and \(keys.count - 8) more" : "")
    }
    var lines: [String] = []
    if let shown = s["shown"] as? [String: Any], let k = shown["key"] as? String {
      var l = "The reader is reading " + name(k)
      if let n = shown["page"] as? Int { l += ", page \(shown["pageLabel"] as? String ?? String(n)) of \(shown["pages"] as? Int ?? 0)" }
      lines.append(l + ".")
    } else {
      var l = "The reader is in the library's list \(s["list"] as? String ?? "all")"
      if let q = s["search"] as? String, !q.isEmpty { l += ", searching for \"\(q)\"" }
      if let t = s["tagFilter"] as? [String], !t.isEmpty { l += ", filtered to the tags \(t.joined(separator: ", "))" }
      lines.append(l + ".")
    }
    let chosen = shelf.chosen, tabs = shelf.tabs.tabs.map(\.key)
    if !chosen.isEmpty { lines.append("Chosen: " + few(chosen, name) + ".") }
    if !tabs.isEmpty { lines.append("Open tabs: " + few(tabs) { $0 } + ".") }
    lines.append("\"This paper\" is \(key), this chat's paper, and \"these\" the papers chosen, unless the words name others; never take either from earlier turns.")
    return lines.joined(separator: "\n")
  }

  static func state() -> [String: Any] {
    guard let shelf else { return ["library": NSNull()] }
    func named(_ k: String) -> [String: Any] { ["key": k, "title": shelf.paper(k)?.title ?? k] }
    var s = WindowActions.current?.state() ?? [:]
    s["library"] = shelf.root.path
    if let u = shelf.undoManager, u.canUndo { s["undo"] = u.undoActionName }
    s["chosen"] = shelf.chosen.map(named)
    s["tabs"] = shelf.tabs.tabs.map { named($0.key) }
    if let t = shelf.tabs.current {
      var shown = named(t.key)
      if let pdf = shelf.tabs.panel?.reader.pdf, let doc = pdf.document, let page = pdf.currentPage {
        shown["page"] = doc.index(for: page) + 1
        shown["pages"] = doc.pageCount
        if let label = page.label { shown["pageLabel"] = label }
      }
      s["shown"] = shown
    } else {
      s["shown"] = "library"
    }
    return s
  }
}
