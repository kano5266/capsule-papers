/* not an AI of the app's own: the person's own agent, Claude Code, run in the folder by capsule-agents, one a document;
   other agents through the Agent Client Protocol */
import AppKit
import SwiftUI

package struct ChatStep: Identifiable, Equatable {
  package let id: String
  package let tool: String
  package let what: String          /* the file, the pattern or the command, short */
  var title = ""            /* an ACP agent's words for the step */
  var kind = ""             /* read, edit, search, execute, fetch or other */
  package var detail = ""           /* the same in full (a quote, a file's path) */
  package var paper: String?        /* the paper an app's tool was asked about, when not the chat's own */
  package var page: Int?
  package var pages: [Int] = []
  package var about = ""            /* Bash's description: what a command is for */
  package var setting = false       /* a control set to a value rather than pressed */
  package var lines: ClosedRange<Int>?   /* an edit's lines in the file after it (from 1), once done */
  package var done = false
  package var failed = false
  var words: String {
    if !title.isEmpty {
      guard !what.isEmpty else { return title }
      switch kind {
      case "read": return done ? String(localized: "Read \(what)") : String(localized: "Reading \(what)")
      case "edit": return done ? String(localized: "Edited \(what)") : String(localized: "Editing \(what)")
      case "search": return done ? String(localized: "Searched for \(what)") : String(localized: "Searching for \(what)")
      case "execute": return done ? String(localized: "Ran \(what)") : String(localized: "Running \(what)")
      default: return title
      }
    }
    switch tool {
    case "Read": return done ? String(localized: "Read \(what)") : String(localized: "Reading \(what)")
    case "Edit", "MultiEdit": return done ? String(localized: "Edited \(what)") : String(localized: "Editing \(what)")
    case "Write": return done ? String(localized: "Wrote \(what)") : String(localized: "Writing \(what)")
    case "Grep": return done ? String(localized: "Searched for \(what)") : String(localized: "Searching for \(what)")
    case "Glob": return done ? String(localized: "Listed \(what)") : String(localized: "Listing \(what)")
    case "Bash": return done ? String(localized: "Ran \(what)") : String(localized: "Running \(what)")
    case "AskUserQuestion": return done ? String(localized: "Asked you") : String(localized: "Asking you")
    default: break
    }
    /* an app's own tool, as Claude Code names an MCP server's: mcp__<app>__<tool>; the quote marks inside each phrase,
       as each language quotes in its own way */
    let q = what.count > 24 ? what.prefix(24).trimmingCharacters(in: .whitespaces) + "…" : what
    let quoted = !what.isEmpty
    switch tool.components(separatedBy: "__").last ?? tool {
    case "get_view": return done ? String(localized: "Looked at your view") : String(localized: "Looking at your view")
    case "list_marks": return done ? String(localized: "Read your marks") : String(localized: "Reading your marks")
    case "get_outline": return done ? String(localized: "Read the outline") : String(localized: "Reading the outline")
    case "find_text":
      if !quoted { return failed ? String(localized: "Not found") : done ? String(localized: "Found") : String(localized: "Finding") }
      return failed ? String(localized: "Not found: “\(q)”") : done ? String(localized: "Found “\(q)”") : String(localized: "Finding “\(q)”")
    case "add_mark":
      if !quoted { return failed ? String(localized: "Not marked") : done ? String(localized: "Marked") : String(localized: "Marking") }
      return failed ? String(localized: "Not marked: “\(q)”") : done ? String(localized: "Marked “\(q)”") : String(localized: "Marking “\(q)”")
    case "note_mark": return done ? String(localized: "Wrote a note") : String(localized: "Writing a note")
    case "remove_mark": return done ? String(localized: "Removed a mark") : String(localized: "Removing a mark")
    case "add_paper":
      if !quoted { return failed ? String(localized: "Not added") : done ? String(localized: "Added a paper") : String(localized: "Adding a paper") }
      return failed ? String(localized: "Not added: “\(q)”") : done ? String(localized: "Added “\(q)”") : String(localized: "Adding “\(q)”")
    case "search_library":
      if !quoted { return done ? String(localized: "Searched the library") : String(localized: "Searching the library") }
      return done ? String(localized: "Searched the library for “\(q)”") : String(localized: "Searching the library for “\(q)”")
    default: return tool + (what.isEmpty ? "" : " " + what)
    }
  }
}

package enum ChatPart: Equatable {
  case said(String)          /* Markdown */
  case draft(String)         /* the message so far, replaced by its said once whole */
  case steps([ChatStep])
}

/* what went with a question, as the app showed it */
package struct ChatChip: Hashable {
  package let text: String
  var number: Int? = nil
  var picked = false
  package var picture: String? = nil   /* a file going with the question: a picture (Proof: an area, a scanned page's lines) or a PDF or picture dropped on the card */
  var line: [String: Any] {
    var l: [String: Any] = ["text": text, "picked": picked]
    if let number { l["number"] = number }
    if let picture { l["picture"] = picture }
    return l
  }
  package init(text: String, number: Int? = nil, picked: Bool = false, picture: String? = nil) { self.text = text; self.number = number; self.picked = picked; self.picture = picture }
  init?(_ l: [String: Any]) {
    guard let t = l["text"] as? String else { return nil }
    text = t; number = l["number"] as? Int; picked = l["picked"] as? Bool ?? false; picture = l["picture"] as? String
  }
}
/* told: the chips in full for the agent, put before the words ("[deck.md · page 7]") */
package struct ChatContext: Equatable {
  package var chips: [ChatChip]
  package var told: String
  package init(chips: [ChatChip], told: String) { self.chips = chips; self.told = told }
}

/* words sent while the agent works, held for its turn's end; now: Send Now pressed, sent however the turn ends */
package struct ChatQueued: Identifiable, Equatable {
  package let id = UUID()
  package let words: String
  let context: ChatContext?
  var now = false
}

package struct ChatTurn: Identifiable, Equatable {
  package var id = UUID()
  package let asked: String
  var agent = ""
  var told = ""
  var chips: [ChatChip] = []
  package var parts: [ChatPart] = []
  package var over = false
  package var failed: String?        /* the error, in words */
  package var stopped = false
  package var denied = false         /* a permission denied or left unanswered */
  package var limit: String?         /* ended at a usage limit: the agent's words */
  var signIn: ChatSignIn?    /* ended for want of a sign-in */
  package var started: Date?
  var seconds: Double?       /* once over */
  package var edited: [String] {
    parts.flatMap { p -> [String] in if case .steps(let s) = p { return s.filter { ["Edit", "MultiEdit", "Write"].contains($0.tool) && $0.done && !$0.failed }.map(\.what) }; return [] }
  }
}

/* how: the agent's own words on signing in, where it offers no sign-in Capsule can start */
struct ChatSignIn: Equatable { package var how: String? }

/* a tool waiting for the person's permission (Claude Code's can_use_tool), denied by the service unanswered once its
   seconds run out */
package struct ChatRequest: Identifiable, Equatable {
  package struct Question: Equatable {
    package struct Choice: Equatable { package let label: String; package let detail: String }
    let text: String
    let choices: [Choice]
    let many: Bool   /* several may be chosen */
  }
  package enum Kind: Equatable {
    case command(String)
    case edit(file: String, old: String, new: String)
    case write(file: String, text: String)
    case questions([Question])
    case tool(name: String, what: String)
    case change(file: String)   /* another agent's file change, its text not given (Codex's) */
  }
  package let id: String
  let agentKind: String?     /* another agent's step kind (read, edit, execute…); nil, Claude Code's */
  let step: String           /* the step it holds up (its tool use's id) */
  package let tool: String
  let kind: Kind
  let until: Date            /* denied unanswered then */
  let input: [String: Any]
  package static func == (a: ChatRequest, b: ChatRequest) -> Bool { a.id == b.id }

  init?(_ m: [String: Any], folder: URL) {
    guard let id = m["id"] as? String else { return nil }
    self.id = id
    tool = m["tool"] as? String ?? ""
    input = m["input"] as? [String: Any] ?? [:]
    step = m["tool_use_id"] as? String ?? ""
    until = Date().addingTimeInterval(Double(m["seconds"] as? Int ?? 300))
    let file = Chat.what(input, folder: folder)
    agentKind = m["kind"] as? String
    let command = agentKind == "execute" && input["command"] is String
    if agentKind == "edit", input["old_string"] == nil, input["content"] == nil { kind = .change(file: file); return }
    switch command ? "Bash" : tool {
    case "Bash": kind = .command(input["command"] as? String ?? "")
    case "Edit": kind = .edit(file: file, old: input["old_string"] as? String ?? "", new: input["new_string"] as? String ?? "")
    case "Write": kind = .write(file: file, text: input["content"] as? String ?? "")
    case "AskUserQuestion":
      kind = .questions((input["questions"] as? [[String: Any]] ?? []).map { q in
        Question(text: q["question"] as? String ?? "", choices: (q["options"] as? [[String: Any]] ?? []).map { .init(label: $0["label"] as? String ?? "", detail: $0["description"] as? String ?? "") },
                 many: q["multiSelect"] as? Bool ?? false)
      })
    default: kind = .tool(name: tool.components(separatedBy: "__").last ?? tool, what: Chat.what(input, folder: folder))
    }
  }
}

package struct ChatPast: Identifiable, Equatable {
  package let id: String
  let first: String
  let turns: Int
  let at: Date?
}

@MainActor package final class Chat: ObservableObject {
  package enum State: Equatable { case idle, working, missing(String) }
  @Published package private(set) var turns: [ChatTurn] = []
  @Published package private(set) var state = State.idle
  package let folder: URL
  var name = "Claude Code"
  package var onTurnEnded: ((ChatTurn) -> Void)?
  /* files the agent may not read or change, as Claude Code's permission rules; Claude Code's alone */
  var denied: [String] = []
  package var tools = "Read,Edit,Write,Grep,Glob"
  /* in force every turn (Claude Code's --append-system-prompt) */
  package var standing: String?
  /// What the person is looking at as they ask, read at each question and put before its words, so that "this" is never
  /// taken from earlier turns; nil where the document is all there is.
  package var looking: (() -> String?)?
  /* folders beyond its own the agent may read, never change: Claude Code refuses a read outside its folder with no one
     to ask, and its Read rule covers Grep and Glob too */
  package var readable: [URL] = []
  /* the app's MCP servers by name and address; the person's own left out (--strict-mcp-config) */
  package var servers: [String: String] = [:]
  /* Claude Code's permission mode */
  package var mode = "acceptEdits"
  /* the conversation's id when the app keeps one; nil, the service's own */
  package var conversation: String?
  /* a turn's id before it begins: for the app to keep what it may undo */
  package var willAsk: ((UUID) -> Void)?

  /* "paper:<key>", "pdf:<folder>" or "deck:<path>" */
  package let doc: String
  @Published package private(set) var asking: ChatRequest?
  /* newest first */
  @Published private(set) var past: [ChatPast] = []
  /* oldest first; the card sends them */
  @Published package var queued: [ChatQueued] = []
  package var onConversation: ((String) -> Void)?
  @Published package private(set) var agent = ChatAgents.shared.defaultAgent
  @Published package private(set) var options: [ChatOption] = []
  /* the app's own prompts, shown on an empty chat */
  var prompts: [ChatPrompts.Prompt] = []
  /* option "agent" hands the conversation to another agent at its next question */
  func set(_ option: String, _ value: String) { AgentsClient.shared.set(doc, option, value) }
  func use(agent id: String) { set("agent", id) }

  package init(doc: String, folder: URL) { self.doc = doc; self.folder = folder }

  var setup: [String: Any] {
    ["agent": ChatAgents.shared.defaultAgent, "defaults": ChatAgents.shared.defaults,
     "tools": tools, "mode": mode, "denied": denied, "standing": standing ?? "", "readable": readable.map { AgentsSocket.real($0.path) }, "servers": servers, "conversation": conversation ?? ""]
  }
  /* the agent ends when no app shows the document */
  package func show() { AgentsClient.shared.show(self) }
  package func hide() { AgentsClient.shared.hide(self) }
  /* the turn comes back from the service, to every app showing the document */
  package func ask(_ words: String, with context: ChatContext? = nil) {
    let q = words.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !q.isEmpty, state != .working else { return }
    var m: [String: Any] = ["op": "ask", "doc": doc, "words": q]
    if let l = looking?(), !l.isEmpty { m["looking"] = l }
    if let context {
      m["told"] = context.told; m["chips"] = context.chips.map(\.line)
      let pictures = context.chips.compactMap(\.picture)
      if !pictures.isEmpty { m["images"] = pictures }
    }
    AgentsClient.shared.ask(m)
  }
  package func stop() { guard state == .working else { return }; AgentsClient.shared.interrupt(self) }
  /* input: as the person changed it (an edit's new text, a question's answers); a denial ends the turn */
  func answer(allow: Bool, input: [String: Any]? = nil) {
    guard let r = asking else { return }
    asking = nil
    var m: [String: Any] = ["op": "answer", "doc": doc, "id": r.id, "allow": allow]
    if let input { m["input"] = input }
    AgentsClient.shared.answer(m)
  }
  func newChat() {
    guard state != .working else { return }
    queued = []
    if let id = renew?() { conversation = id }
    AgentsClient.shared.newChat(self)
  }
  func choose(_ id: String) { guard state != .working else { return }; queued = []; AgentsClient.shared.choose(self, id) }
  package var renew: (() -> String)?

  func received(_ m: [String: Any]) {
    switch m["op"] as? String {
    case "history":
      /* sent again at every open: a turn already here keeps its id, so the card does not build every turn anew */
      var fresh = Chat.turns(from: m["lines"] as? [[String: Any]] ?? [], folder: folder)
      for i in fresh.indices where i < turns.count {
        var f = fresh[i]; f.id = turns[i].id
        if f == turns[i] { fresh[i] = f }
      }
      if fresh != turns { turns = fresh }
      if let c = m["conversation"] as? String, !c.isEmpty, conversation != nil, c != conversation { conversation = c; onConversation?(c) }
    case "past":
      let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
      past = (m["list"] as? [[String: Any]] ?? []).compactMap { p in
        guard let id = p["conversation"] as? String else { return nil }
        return ChatPast(id: id, first: p["first"] as? String ?? "", turns: p["turns"] as? Int ?? 0, at: (p["at"] as? String).flatMap { iso.date(from: $0) })
      }
    case "options":
      if let a = m["agent"] as? String { agent = a }
      options = (m["list"] as? [[String: Any]] ?? []).compactMap(ChatOption.init)
    case "line":
      if let l = m["line"] as? [String: Any] {
        line(l)
        if l["type"] as? String == "end", let a = turns.last?.agent, !a.isEmpty { ChatAgents.shared.heard(a, l) }
      }
    case "piece":
      if let t = m["text"] as? String { piece(t) }
    case "permission":
      asking = ChatRequest(m, folder: folder)
    case "answered":
      if asking?.id == m["id"] as? String { asking = nil }
    case "state":
      if m["working"] as? Bool ?? false { state = .working }
      else { if state == .working { state = .idle }; asking = nil }
    case "failed":
      let why = m["why"] as? String ?? String(localized: "The agent failed.")
      if turns.isEmpty || turns.last?.over == true, state != .working { if turns.isEmpty { state = .missing(why) }; return }
      if var t = turns.last { t.over = true; t.failed = why; turns[turns.count - 1] = t; onTurnEnded?(t) }
      state = .idle; asking = nil
    default: break
    }
  }

  static func turns(from lines: [[String: Any]], folder: URL) -> [ChatTurn] {
    var out: [ChatTurn] = []
    for l in lines {
      if l["type"] as? String == "question" {
        if var last = out.popLast() { last.over = true; out.append(last) }
        out.append(turn(asked: l))
      } else if var t = out.popLast() {
        apply(l, to: &t, folder: folder)
        out.append(t)
      }
    }
    return out
  }
  static func turn(asked l: [String: Any]) -> ChatTurn {
    var t = ChatTurn(asked: l["words"] as? String ?? "")
    t.agent = l["agent"] as? String ?? ""
    t.told = l["told"] as? String ?? ""
    t.chips = (l["chips"] as? [[String: Any]] ?? []).compactMap(ChatChip.init)
    let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    t.started = (l["at"] as? String).flatMap { iso.date(from: $0) }
    return t
  }

  /* a rule without a path holds only in the agent's own folder, so the library's rule names its path */
  /* pdf: the paper's PDF in its folder, named by its role (<key>.pdf, a preprint's <key>.arxiv.pdf); nil, none */
  package func asPaper(pdf: String?) {
    let library = AgentsSocket.real(folder.deletingLastPathComponent().path)
    denied = ["Read(*.orig.pdf)", "Read(/" + library + "/**/*.orig.pdf)", "Edit(*.pdf)", "Write(*.pdf)"]
    readable = [folder.deletingLastPathComponent()]
    standing = Chat.standing(paper: folder.lastPathComponent, pdf: pdf, library: library)
    prompts = [ChatPrompts.summary]
  }

  static func standing(paper key: String, pdf: String?, library: String) -> String {
    let file = pdf.map { """
      \($0)  the paper, with the reader's marks.
      \(key).bib  its reference.
      \(key).md   the reader's own note. Change it only when asked.
    Read the paper for anything about its content: read_pages gives its text, the text your quotes are found in, and
    see_page a page as drawn, for its figures and tables.
    Never read \($0.dropLast(4)).orig.pdf (the original Papers keeps) and never change a PDF.
    If you cannot read the PDF, say so before answering.
    """ } ?? """
      \(key).bib  its reference.
      \(key).md   the reader's own note. Change it only when asked.
    The paper has no PDF yet: say so when a question needs its content. Never change a PDF.
    """
    return """
    This folder is one paper of the reader's library.
    \(file)

    The other papers of the library are in \(library), each a folder <key>/ with <key>.bib, <key>.md and its PDF (<key>.pdf,
    or a preprint's <key>.arxiv.pdf and the like), the library's tags in library.json there (search it by that path: a
    pattern starting ../ finds nothing). Read them when a question needs them, searching the .bib files and notes first;
    change none of them. Cite another paper's words with its key: [“exact words”](<key>:N)
    You have no web access: to add a paper the library lacks, use add_paper with its DOI, arXiv id, link or title. Look
    elsewhere on this Mac only when the reader asks you to; otherwise ask them first.

    """ + citing
  }
  package static func standing(pdf name: String) -> String {
    """
    This folder holds one PDF, \(name), which the reader has open. Read it for anything about it: read_pages gives its
    text, the text your quotes are found in, and see_page a page as drawn, for its figures and tables. Nothing here may be
    changed. Look elsewhere on this Mac only when the reader asks you to; otherwise ask them first.
    If you cannot read the PDF, say so before answering.

    """ + citing
  }
  package static let checking = "\nBefore you answer, look up each quote with the find_text tool and fix any that is not found; Proof and Papers find your citations in the same text."
  private static let citing = """
    Cite what you refer to as a Markdown link holding the paper's exact words and their page:
      [“exact words from the paper”](page:N)
    Quote the words as they are in the PDF, a short phrase, so they can be found; the reader's app finds them and shows them on the page.
    Quote plain text, as printed, without Markdown or LaTeX inside the quote.
    Cite a figure, a table, an algorithm, an equation, a theorem or a section by its label as the paper prints it: [Figure 1](page:2), [Equation 3](page:4), [Section 2](page:3) where sections are numbered, otherwise the heading, [Related Work](page:3). An unnumbered equation by the words beside it, or its page.
    For a claim about a whole page or pages, link the page or the range: [p. 9](page:9), [pp. 9–10](page:9-10). Do not link a page where a quote or a label would do.
    Back each claim about the paper with a citation. When the paper does not say something, say so; do not answer it from elsewhere.
    """

  /* gathered, so a fast reply is drawn a few times a second, not at every piece */
  private var pieces = "", showing = false
  private func piece(_ text: String) {
    pieces += text
    guard !showing else { return }
    showing = true
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in
      guard let self else { return }
      self.showing = false
      guard !self.pieces.isEmpty, var t = self.turns.last, !t.over else { self.pieces = ""; return }
      if case .draft(let s)? = t.parts.last { t.parts[t.parts.count - 1] = .draft(s + self.pieces) } else { t.parts.append(.draft(self.pieces)) }
      self.pieces = ""
      self.turns[self.turns.count - 1] = t
    }
  }

  private func line(_ l: [String: Any]) {
    if l["type"] as? String == "question" {
      var t = Chat.turn(asked: l); t.started = Date()
      willAsk?(t.id)
      if var last = turns.last, !last.over { last.over = true; turns[turns.count - 1] = last }
      turns.append(t)
      state = .working
      return
    }
    guard var t = turns.last, !t.over else { return }
    if l["type"] as? String == "said" { pieces = "" }
    Chat.apply(l, to: &t, folder: folder)
    turns[turns.count - 1] = t
    if t.over { onTurnEnded?(t) }
  }
  static func apply(_ l: [String: Any], to t: inout ChatTurn, folder: URL) {
    switch l["type"] as? String {
    case "said":
      if case .draft? = t.parts.last { t.parts.removeLast() }
      if let s = l["text"] as? String { t.parts.append(.said(s)) }
    case "step":
      let input = l["input"] as? [String: Any] ?? [:]
      var step = ChatStep(id: l["id"] as? String ?? UUID().uuidString, tool: l["tool"] as? String ?? "?", what: Chat.what(input, folder: folder))
      step.title = l["title"] as? String ?? ""
      step.kind = l["kind"] as? String ?? ""
      step.detail = (input["file_path"] ?? input["quote"] ?? input["text"] ?? input["query"] ?? input["pattern"]) as? String ?? ""
      step.paper = input["paper"] as? String
      step.page = (input["page"] as? NSNumber)?.intValue
      step.pages = ((input["pages"] as? [Any]) ?? []).compactMap { ($0 as? NSNumber)?.intValue }
      step.about = input["description"] as? String ?? ""
      step.setting = input["value"] != nil
      if case .steps(var s)? = t.parts.last { s.append(step); t.parts[t.parts.count - 1] = .steps(s) } else { t.parts.append(.steps([step])) }
    case "done":
      let id = l["id"] as? String, failed = l["failed"] as? Bool ?? false
      let lines = (l["lines"] as? [Int]).flatMap { $0.count == 2 && $0[0] >= 1 && $0[1] >= $0[0] ? $0[0]...$0[1] : nil }
      for i in t.parts.indices {
        if case .steps(var s) = t.parts[i], let k = s.firstIndex(where: { $0.id == id }) { s[k].done = true; s[k].failed = failed; s[k].lines = lines; t.parts[i] = .steps(s) }
      }
    case "end":
      t.over = true
      if case .draft? = t.parts.last { t.parts.removeLast() }
      t.seconds = (l["seconds"] as? NSNumber)?.doubleValue ?? t.started.map { Date().timeIntervalSince($0) }
      let why = (l["why"] as? String).flatMap { $0.isEmpty ? nil : $0 }
      switch l["reason"] as? String {
      case "stopped": t.stopped = true
      case "denied": t.denied = true
      case "limit": t.limit = why ?? String(localized: "Usage limit reached")
      case "failed": t.failed = why ?? String(localized: "The turn failed.")
      default: break
      }
      if l["signin"] as? Bool == true { t.signIn = ChatSignIn(how: l["how"] as? String) }
    default: break
    }
  }

  nonisolated static func what(_ input: [String: Any], folder: URL) -> String {
    if let f = input["file_path"] as? String {
      let base = folder.resolvingSymlinksInPath().path + "/", path = URL(fileURLWithPath: f).resolvingSymlinksInPath().path
      return path.hasPrefix(base) ? String(path.dropFirst(base.count)) : (f as NSString).lastPathComponent
    }
    let w = (input["pattern"] as? String) ?? (input["command"] as? String) ?? (input["quote"] as? String) ?? (input["text"] as? String) ?? (input["query"] as? String) ?? ""
    let line = w.split(separator: "\n").first.map(String.init) ?? ""
    return line.count > 60 ? String(line.prefix(60)) + "…" : line
  }
}
