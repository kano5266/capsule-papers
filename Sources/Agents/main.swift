/* capsule-agents: an app's chat agents, one a document. Each app with a chat runs its own copy as its child (decided:
   no app's install changing another's), its socket, records and log in the app's own folder (AgentsSocket.folder). The
   app connects while it shows a Chat, a line of JSON each way: hello {app} → hello open {doc, folder, setup} setup:
   agent, defaults ({agent: {option: value}}), tools, mode, denied, standing, readable, servers, and conversation (the
   id the app keeps, used when the service has none) ask {doc, words, looking?, told?, chips?, images?} looking: what
   the person is looking at as they ask, the app's window; told: what the words are about; both put before them as
   "[looking\ntold]"; chips: as the app showed them ([{text, number?, picked?, picture?}]); images: pictures' files
   going with it new {doc, conversation?} the old one kept among the document's earlier ones choose {doc, conversation}
   an earlier conversation made its conversation again close {doc} seen {doc} the last reply seen: its unread mark taken
   off answer {doc, id, allow, input?} input: the tool's input as changed, a question's answers set {doc, option, value}
   option "agent", or a model or mode of its agent's agents → agents {list} signin {agent} → signedIn {agent, ok, why?}
   and is sent, for each document it shows: history {doc, lines, conversation}, line {doc, line}, piece {doc, text}
   (never recorded), state {doc, working}, failed {doc, why} (the agent could not start), options {doc, agent, list}
   ([{id, name, category, current, values: [{value, name, description?}]}]), past {doc, list} (newest first), permission
   {doc, id, tool, input, description, seconds}, answered {doc, id}. A card opening with servers the agent was started
   without ends it between turns, as Claude Code never retries a server down at its start. The unread mark is posted a
   moment later, so a reply seen as it ends never shows as unseen. The conversations are not kept in a paper's folder:
   that syncs through iCloud, and a conversation stays on this Mac. capsule-agents list the agents running, from the
   running copy capsule-agents stop <doc> one agent ended capsule-agents mcp-bridge <url> an app's tools (its MCP server
   over HTTP) on standard input and output */
import Foundation

let capsule = AgentsSocket.folder, socketPath = AgentsSocket.path
let recordsURL = AgentsSocket.records
let queue = DispatchQueue(label: "capsule.agents")

func say(_ s: String) {
  let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
  FileHandle.standardError.write(Data("\(f.string(from: Date())) \(s)\n".utf8))
}

// ---------- the socket ----------

final class Connection {
  let fd: Int32
  var app = "?"
  var docs: Set<String> = []
  private var buffer = Data()
  private var source: DispatchSourceRead?
  init(fd: Int32, onLine: @escaping (Connection, [String: Any]) -> Void, onEnd: @escaping (Connection) -> Void) {
    self.fd = fd
    var one: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
    let s = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
    s.setEventHandler { [weak self] in
      guard let self else { return }
      var chunk = [UInt8](repeating: 0, count: 65536)
      let n = read(fd, &chunk, chunk.count)
      if n <= 0 { self.end(); onEnd(self); return }
      self.buffer.append(contentsOf: chunk[0..<n])
      while let nl = self.buffer.firstIndex(of: 0x0A) {
        let l = self.buffer[self.buffer.startIndex..<nl]
        self.buffer.removeSubrange(self.buffer.startIndex...nl)
        if let m = try? JSONSerialization.jsonObject(with: l) as? [String: Any] { onLine(self, m) }
      }
    }
    source = s; s.resume()
  }
  func send(_ v: [String: Any]) { _ = AgentsSocket.write(fd, AgentsSocket.line(v)) }
  func end() { source?.cancel(); source = nil; close(fd) }
}

// ---------- the documents' conversations ----------

/* agent, choices: as chosen in the card, by agent; nil, the app's defaults. A new conversation starts without them */
struct Record: Codable {
  var folder: String; var conversation: String; var unread: Bool? = nil; var past: [String]? = nil
  var agent: String? = nil; var choices: [String: [String: String]]? = nil
}
var records: [String: Record] = (try? JSONDecoder().decode([String: Record].self, from: Data(contentsOf: recordsURL))) ?? [:]
func saveRecords() {
  if let d = try? JSONEncoder().encode(records) { try? d.write(to: recordsURL, options: .atomic) }
}
var telling: DispatchWorkItem?
func unread(_ doc: String, _ on: Bool) {
  guard var r = records[doc], (r.unread == true) != on else { return }
  r.unread = on ? true : nil; records[doc] = r; saveRecords()
  telling?.cancel()
  let w = DispatchWorkItem { DistributedNotificationCenter.default().postNotificationName(AgentsSocket.unread, object: capsule.path, userInfo: nil, deliverImmediately: true) }
  telling = w
  queue.asyncAfter(deadline: .now() + 0.4, execute: w)
}

/* Capsule's own record of a conversation, whichever agent answers: conversations/<id>.jsonl beside the socket, one JSON
   object a line, each with its type and when (at): session {agent, session} an agent's own session of the conversation,
   from here on question {words, agent, looking?, told?, chips?, pictures?} pictures: the files given said {text} whole
   step {id, tool, kind, input} kind: ACP's (read, edit, search, execute, fetch, other) done {id, failed, lines?} lines:
   an edit's lines in the file after it, first to last end {reason, why?, seconds?} reason: done, stopped, denied,
   failed or limit What tools gave back is never kept (a PDF's pages as pictures: a record of 14 MB held the service at
   5 GB). */

/* Claude Code's own record (~/.claude/projects) is never read: its format is private */
let conversations = capsule.appendingPathComponent("conversations")
func own(_ conversation: String) -> URL { conversations.appendingPathComponent(conversation + ".jsonl") }

func record(_ conversation: String, _ line: [String: Any]) {
  try? FileManager.default.createDirectory(at: conversations, withIntermediateDirectories: true)
  let u = own(conversation)
  if !FileManager.default.fileExists(atPath: u.path) { FileManager.default.createFile(atPath: u.path, contents: nil) }
  guard let h = try? FileHandle(forWritingTo: u) else { return }
  defer { try? h.close() }
  _ = try? h.seekToEnd()
  try? h.write(contentsOf: AgentsSocket.line(line))
}
func now() -> String { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f.string(from: Date()) }

final class Kept { var read: UInt64 = 0; var lines: [[String: Any]] = []; var rest = Data() }
var kept: [String: Kept] = [:]
func lines(_ u: URL) -> [[String: Any]] {
  guard let h = try? FileHandle(forReadingFrom: u) else { return [] }
  defer { try? h.close() }
  let size = (try? h.seekToEnd()) ?? 0
  var k = kept[u.path] ?? Kept()
  if size < k.read { k = Kept() }   /* the record rewritten (shorter): read again from its start */
  try? h.seek(toOffset: k.read)
  while k.read < size {
    let chunk: Data? = autoreleasepool { try? h.read(upToCount: 1 << 20) }
    guard let chunk, !chunk.isEmpty else { break }
    k.read += UInt64(chunk.count)
    k.rest.append(chunk)
    while let nl = k.rest.firstIndex(of: 0x0A) {
      let l = k.rest[k.rest.startIndex..<nl]
      autoreleasepool {
        if let e = try? JSONSerialization.jsonObject(with: l) as? [String: Any] { k.lines.append(e) }
      }
      k.rest.removeSubrange(k.rest.startIndex...nl)
    }
  }
  kept[u.path] = k
  return k.lines
}
/* nil when nothing was asked in it */
func summary(_ conversation: String) -> [String: Any]? {
  guard FileManager.default.fileExists(atPath: own(conversation).path) else { return nil }
  let all = lines(own(conversation))
  let asked = all.filter { $0["type"] as? String == "question" }
  guard let first = asked.first else { return nil }
  return ["conversation": conversation, "first": String((first["words"] as? String ?? "").prefix(200)), "turns": asked.count, "at": all.last?["at"] as? String ?? ""]
}
func pastList(_ doc: String) -> [[String: Any]] { (records[doc]?.past ?? []).reversed().compactMap(summary) }

func history(_ conversation: String) -> [[String: Any]] {
  let out = lines(own(conversation))
  let questions = out.indices.filter { out[$0]["type"] as? String == "question" }
  return questions.count > 30 ? Array(out[questions[questions.count - 30]...]) : out
}
func session(_ conversation: String, of agent: String) -> String? {
  lines(own(conversation)).last { $0["type"] as? String == "session" && $0["agent"] as? String == agent }?["session"] as? String
}
func agentName(_ id: String) -> String {
  id == "claude" ? "Claude Code" : id == "codex" ? "Codex" : acpAgents.first { $0.id == id }?.name ?? id
}
/* a question's looking and told, as the agent reads them before its words */
func leading(_ line: [String: Any]) -> String {
  ["looking", "told"].compactMap { line[$0] as? String }.filter { !$0.isEmpty }.joined(separator: "\n")
}
/* since: the turns after the agent's own last one; all: every turn, for a session of its begun anew */
struct Missed {
  var since = "", all = ""
  func lead(fresh: Bool) -> String { fresh ? all : since }
  func before(_ words: String, fresh: Bool) -> String { let l = lead(fresh: fresh); return l.isEmpty ? words : l + "\n\n" + words }
}
func missed(_ conversation: String, by agent: String) -> Missed {
  struct Turn { var agent: String; var question: String; var said: [String] = []; var edited: [String] = [] }
  var turns: [Turn] = []
  for l in lines(own(conversation)) {
    switch l["type"] as? String {
    case "question":
      let words = l["words"] as? String ?? "", lead = leading(l)
      turns.append(Turn(agent: l["agent"] as? String ?? "", question: lead.isEmpty ? words : "[\(lead)] " + words))
    case "said":
      if let t = l["text"] as? String, !turns.isEmpty { turns[turns.count - 1].said.append(t) }
    case "step":
      guard l["kind"] as? String == "edit", let f = (l["input"] as? [String: Any])?["file_path"] as? String, !turns.isEmpty else { break }
      let name = (f as NSString).lastPathComponent
      if !turns[turns.count - 1].edited.contains(name) { turns[turns.count - 1].edited.append(name) }
    default: break
    }
  }
  func told(_ list: ArraySlice<Turn>) -> String {
    guard !list.isEmpty else { return "" }
    var parts: [String] = [], size = 0
    for t in list.reversed() {
      var p = "Question: " + t.question + "\nAnswer by " + agentName(t.agent) + ": " + (t.said.isEmpty ? "(none)" : t.said.joined(separator: "\n\n"))
      if !t.edited.isEmpty { p += "\nEdited: " + t.edited.joined(separator: ", ") }
      if size + p.count > 60_000 && !parts.isEmpty { break }
      parts.insert(p, at: 0); size += p.count
    }
    let left = list.count - parts.count
    return "[What was said in this conversation that you have not seen" + (left > 0 ? ", the \(left) turns before these left out" : "") + ":]\n\n"
      + parts.joined(separator: "\n\n") + "\n\n[My question now:]"
  }
  let last = turns.lastIndex { $0.agent == agent }
  return Missed(since: told(turns[(last.map { $0 + 1 } ?? 0)...]), all: told(turns[...]))
}

// ---------- the agents' programs ----------

/* the terminal's install; CAPSULE_AGENTS_APPS_ONLY, for a trial, passes over it */
func program(_ name: String, also: [String] = []) -> String? {
  guard ProcessInfo.processInfo.environment["CAPSULE_AGENTS_APPS_ONLY"] == nil else { return nil }
  for p in also where FileManager.default.isExecutableFile(atPath: p) { return p }
  for dir in (agentEnvironment["PATH"] ?? "").split(separator: ":") {
    let p = "\(dir)/\(name)"
    if FileManager.default.isExecutableFile(atPath: p) { return p }
  }
  return nil
}
/* a usage limit is said in words alone, varying ("… usage limit reached", "You're out of extra usage · resets 6:40pm") */
func limit(_ words: String) -> Bool {
  words.range(of: "limit", options: .caseInsensitive) != nil || words.range(of: "out of extra usage", options: .caseInsensitive) != nil
}

class Link {
  weak var agent: Agent?
  let id: String            /* the agent's, as the record names it */
  let name: String
  private(set) var process: Process?
  private var input: FileHandle?
  private var buffer = Data()
  var open: Bool { input != nil }

  init(agent: Agent, id: String, name: String) { self.agent = agent; self.id = id; self.name = name }

  /* nil when started, else why not, in the person's words */
  func start() -> String? { nil }
  /* words: the question as the agent reads it; missed: what it has not seen of the conversation, put before them;
     images: pictures' files going with it */
  func ask(_ words: String, missed: Missed, images: [String]) {}
  func interrupt() {}
  func answer(allow: Bool, input: [String: Any]?, why: String, asked: [String: Any]) {}
  func received(_ e: [String: Any]) {}
  func apply(_ option: String, _ value: String) {}
  func reported(_ options: [[String: Any]]) {
    guard let agent, agent.link === self else { return }
    agent.options = options
    agent.onOptions?(agent)
  }

  /* errors: its standard error into the service's log */
  func run(_ path: String, _ args: [String], in folder: String, errors: Bool = false) -> Bool {
    let p = Process(), inp = Pipe(), out = Pipe()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    p.currentDirectoryURL = URL(fileURLWithPath: folder)
    p.environment = agentEnvironment
    p.standardInput = inp; p.standardOutput = out; p.standardError = errors ? FileHandle.standardError : FileHandle.nullDevice
    out.fileHandleForReading.readabilityHandler = { [weak self] h in
      let d = h.availableData
      queue.async { self?.read(d) }
    }
    p.terminationHandler = { [weak self] ended in queue.async { self?.ended(ended) } }
    do { try p.run() } catch { return false }
    process = p; input = inp.fileHandleForWriting
    return true
  }
  func send(_ v: [String: Any]) { input?.write(AgentsSocket.line(v)) }
  /* its input closed: it finishes what it is doing and ends */
  func letGo() { try? input?.close(); input = nil }
  private func read(_ d: Data) {
    guard !d.isEmpty else { return }
    buffer.append(d)
    while let nl = buffer.firstIndex(of: 0x0A) {
      let l = buffer[buffer.startIndex..<nl]
      buffer.removeSubrange(buffer.startIndex...nl)
      if let e = try? JSONSerialization.jsonObject(with: l) as? [String: Any] { received(e) }
    }
  }
  /* a newer link may have taken its place: one let go to be started with more tools, or another agent */
  private func ended(_ p: Process) {
    guard process === p else { return }
    process = nil; input = nil
    guard let agent else { return }
    say("\(agent.doc): \(name) ended")
    if agent.link === self { agent.onEnd?(agent) }
  }
}

/* header: false for Codex's app server, which leaves out the "jsonrpc" member. CAPSULE_AGENTS_LOG=1 puts every message
   from the agent in the service's log */
class RPCLink: Link {
  private var next = 0
  private var replies: [Int: (_ result: [String: Any]?, _ error: [String: Any]?) -> Void] = [:]
  private let header: Bool
  private static let logged = ProcessInfo.processInfo.environment["CAPSULE_AGENTS_LOG"] == "1"

  init(agent: Agent, id: String, name: String, header: Bool) { self.header = header; super.init(agent: agent, id: id, name: name) }

  func requested(_ method: String, _ id: Any, _ params: [String: Any]) { fail(id) }
  func notified(_ method: String, _ params: [String: Any]) {}

  override func received(_ e: [String: Any]) {
    if RPCLink.logged, let d = try? JSONSerialization.data(withJSONObject: e, options: [.withoutEscapingSlashes]) {
      say("\(id) ← " + String(decoding: d.prefix(1500), as: UTF8.self))
    }
    if let method = e["method"] as? String {
      let params = e["params"] as? [String: Any] ?? [:]
      if let id = e["id"] { requested(method, id, params) } else { notified(method, params) }
      return
    }
    guard let id = (e["id"] as? NSNumber)?.intValue, let reply = replies.removeValue(forKey: id) else { return }
    let error = e["error"] as? [String: Any]
    reply(error == nil ? (e["result"] as? [String: Any] ?? [:]) : nil, error)
  }
  func request(_ method: String, _ params: [String: Any], _ reply: @escaping (_ result: [String: Any]?, _ error: [String: Any]?) -> Void) {
    next += 1
    replies[next] = reply
    message(["id": next, "method": method, "params": params])
  }
  func notify(_ method: String, _ params: [String: Any]) { message(["method": method, "params": params]) }
  func respond(_ id: Any, _ result: [String: Any]) { message(["id": id, "result": result]) }
  func fail(_ id: Any) { message(["id": id, "error": ["code": -32601, "message": "Method not found"]]) }
  private func message(_ m: [String: Any]) {
    var m = m
    if header { m["jsonrpc"] = "2.0" }
    send(m)
  }
}

final class Agent {
  let doc: String
  var folder: String
  var setup: [String: Any] = [:]
  var servers: [String: String] = [:]          /* the apps' MCP servers, as the apps showing it name them */
  var started: Set<String> = []                /* the servers it was started with */
  var link: Link?
  var working = false
  var idle: DispatchWorkItem?
  var asked: Date?          /* when the turn under way was asked */
  var interrupted = false   /* asked to stop its turn: the turn's end told as stopped, not as an answer or a failure */
  var denied = false        /* a permission denied, which ends the turn: its end told as denied */
  var asking: [String: Any]?   /* the permission or question waiting for the person, as the apps are told it */
  var unanswered: DispatchWorkItem?
  var options: [[String: Any]] = []   /* its link's models and modes, as it reports them */
  private var interrupts = 0
  var onLine: ((Agent, [String: Any]) -> Void)?
  var onPiece: ((Agent, String) -> Void)?
  var onAsking: ((Agent, [String: Any]) -> Void)?
  var onWithdrawn: ((Agent, String) -> Void)?
  var onTurnEnd: ((Agent, [String: Any]) -> Void)?
  var onEnd: ((Agent) -> Void)?
  var onOptions: ((Agent) -> Void)?

  init(doc: String, folder: String) { self.doc = doc; self.folder = folder }

  var process: Process? { link?.process }
  var open: Bool { link?.open ?? false }
  /* the app's default changed, a conversation under way keeps its agent */
  var chosen: String {
    if let r = records[doc] {
      if let a = r.agent { return a }
      if let a = lines(own(r.conversation)).last(where: { $0["type"] as? String == "question" })?["agent"] as? String { return a }
    }
    return (setup["agent"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? agentIDs.first { agentProgram($0) != nil } ?? ""
  }
  func choices(_ agent: String) -> [String: String] {
    var c = (setup["defaults"] as? [String: [String: String]])?[agent] ?? [:]
    for (k, v) in records[doc]?.choices?[agent] ?? [:] { c[k] = v }
    return c
  }

  func start() -> String? {
    var r = records[doc] ?? Record(folder: folder, conversation: UUID().uuidString.lowercased())
    r.folder = folder; records[doc] = r; saveRecords()
    let l: Link
    if chosen == "claude" { l = ClaudeLink(agent: self) }
    else if chosen == "codex" { l = CodexLink(agent: self) }
    else if let spec = acpAgents.first(where: { $0.id == chosen }) { l = ACPLink(agent: self, spec: spec) }
    else if chosen.isEmpty { return "Chat needs an agent on this Mac, such as Claude Code or Codex. Install one, then ask again." }
    else { return "Chat doesn't know this agent." }
    if let why = l.start() { return why }
    link = l; started = Set(servers.keys)
    return nil
  }
  func ask(_ words: String, missed: Missed, images: [String] = []) {
    idle?.cancel()
    link?.ask(words, missed: missed, images: images)
  }
  /* the card's stop button: the agent and its conversation kept */
  func interrupt() {
    guard let link, link.open, working else { return }
    interrupts += 1; interrupted = true
    link.interrupt()
    let n = interrupts
    queue.asyncAfter(deadline: .now() + 5) { [weak self] in
      guard let self, self.working, self.interrupted, self.interrupts == n else { return }
      say("\(self.doc): the turn still under way after the interrupt, interrupting the program")
      self.process?.interrupt()
    }
  }
  /* a denial ends the turn, as Claude Code's terminal stops to be told what to do instead */
  func answer(allow: Bool, input: [String: Any]?, why: String = "The person denied this.") {
    guard let asked = asking else { return }
    unanswered?.cancel(); unanswered = nil; asking = nil
    if !allow { denied = true }
    link?.answer(allow: allow, input: input, why: why, asked: asked)
  }
  func letGo() { link?.letGo() }
}

// ---------- the service ----------

final class Service {
  var connections: [Int32: Connection] = [:]
  var agents: [String: Agent] = [:]
  var setups: [String: [Int32: [String: Any]]] = [:]   /* each document's setup, by the connection showing it */
  var opened: [String: [Int32]] = [:]   /* each document's connections in the order they opened it, as a dictionary keeps none */
  var learning: Set<String> = []   /* the agents started to learn their models and modes, once each while this copy runs */
  var quitting: DispatchWorkItem?
  static let idleAgent: TimeInterval = 30 * 60, idleService: TimeInterval = 60

  func accepted(_ fd: Int32) {
    let c = Connection(fd: fd, onLine: { [weak self] c, m in self?.handle(c, m) }, onEnd: { [weak self] c in self?.gone(c) })
    connections[fd] = c
    quitting?.cancel(); quitting = nil
  }
  func gone(_ c: Connection) {
    connections[c.fd] = nil
    for doc in c.docs { leave(c, doc) }
    say("\(c.app) left")
    maybeQuit()
  }
  func showing(_ doc: String) -> [Connection] { connections.values.filter { $0.docs.contains(doc) } }
  func tell(_ doc: String, _ v: [String: Any]) { for c in showing(doc) { c.send(v) } }

  func handle(_ c: Connection, _ m: [String: Any]) {
    let op = m["op"] as? String ?? "", doc = m["doc"] as? String ?? ""
    if ["open", "ask", "close", "new", "choose"].contains(op) { say("\(c.app) \(op) \(doc)") }
    switch op {
    case "hello":
      c.app = m["app"] as? String ?? "?"
      c.send(["op": "hello"])
      say("\(c.app) connected")
    case "open":
      guard !doc.isEmpty, let folder = m["folder"] as? String else { return }
      c.docs.insert(doc)
      let setup = m["setup"] as? [String: Any] ?? [:]
      setups[doc, default: [:]][c.fd] = setup
      opened[doc, default: []].removeAll { $0 == c.fd }; opened[doc, default: []].append(c.fd)
      let a = agents[doc] ?? wired(Agent(doc: doc, folder: folder))
      a.folder = folder
      agents[doc] = a
      merge(a)
      /* Slides makes and keeps each deck's id, its decks sharing one folder */
      if records[doc] == nil, let given = setup["conversation"] as? String, !given.isEmpty {
        records[doc] = Record(folder: folder, conversation: given); saveRecords()
      }
      let conversation = records[doc]?.conversation
      c.send(["op": "history", "doc": doc, "lines": conversation.map(history) ?? [], "conversation": conversation ?? ""])
      c.send(["op": "past", "doc": doc, "list": pastList(doc)])
      c.send(["op": "state", "doc": doc, "working": a.working])
      c.send(optionsMessage(a))
      if let asked = a.asking { c.send(waiting(a, asked)) }
      if knownOptions(a.chosen).isEmpty, !learning.contains(a.chosen) { learning.insert(a.chosen); warm(a) }
      if a.process != nil, !a.working, !Set(a.servers.keys).isSubset(of: a.started) || a.link?.id != a.chosen { a.letGo() }
    case "ask":
      guard let a = agents[doc], c.docs.contains(doc), let words = m["words"] as? String else { return }
      if a.working { c.send(["op": "state", "doc": doc, "working": true]); return }
      if a.process == nil || !a.open {
        if let why = a.start() { say("\(doc): \(why)"); c.send(["op": "failed", "doc": doc, "why": why]); return }
      }
      a.working = true; a.asked = Date()
      let unseen = records[doc].map { missed($0.conversation, by: a.chosen) } ?? Missed()   /* before the question is written */
      let chips = m["chips"] as? [[String: Any]] ?? []
      var line: [String: Any] = ["type": "question", "words": words, "agent": a.chosen]
      for k in ["looking", "told"] { if let v = m[k] as? String, !v.isEmpty { line[k] = v } }
      if !chips.isEmpty { line["chips"] = chips }
      let images = (m["images"] as? [String] ?? []).filter { FileManager.default.fileExists(atPath: $0) }
      if !images.isEmpty { line["pictures"] = images }
      write(doc, line)
      tell(doc, ["op": "state", "doc": doc, "working": true])
      let lead = leading(line)
      a.ask(lead.isEmpty ? words : "[\(lead)]\n" + words, missed: unseen, images: images)   /* what the agent reads; the cards show the words and chips */
    case "new":
      guard let a = agents[doc], !a.working else { return }
      unread(doc, false)
      let given = (m["conversation"] as? String).flatMap { $0.isEmpty ? nil : $0 }
      var past = records[doc]?.past ?? []
      if let old = records[doc]?.conversation, summary(old) != nil { past.removeAll { $0 == old }; past.append(old) }
      let fresh = given ?? UUID().uuidString.lowercased()
      records[doc] = Record(folder: a.folder, conversation: fresh, past: past.isEmpty ? nil : past); saveRecords()
      a.letGo()
      tell(doc, ["op": "history", "doc": doc, "lines": [], "conversation": fresh])
      tell(doc, ["op": "past", "doc": doc, "list": pastList(doc)])
    case "choose":
      guard let a = agents[doc], !a.working, let chosen = m["conversation"] as? String, var r = records[doc], r.conversation != chosen,
            (r.past ?? []).contains(chosen) else { return }
      unread(doc, false)
      r = records[doc] ?? r
      var past = r.past ?? []
      past.removeAll { $0 == chosen }
      if summary(r.conversation) != nil { past.append(r.conversation) }
      r.conversation = chosen; r.past = past.isEmpty ? nil : past
      records[doc] = r; saveRecords()
      a.letGo()
      say("\(doc): back to \(chosen.prefix(8))")
      tell(doc, ["op": "history", "doc": doc, "lines": history(chosen), "conversation": chosen])
      tell(doc, ["op": "past", "doc": doc, "list": pastList(doc)])
    case "close":
      leave(c, doc)
      maybeQuit()
    case "seen":
      unread(doc, false)
    case "list":
      c.send(["op": "list", "agents": agents.values.map { a -> [String: Any] in
        ["doc": a.doc, "running": a.process != nil, "working": a.working, "apps": showing(a.doc).map(\.app), "tools": a.servers.keys.sorted(),
         "conversation": records[a.doc]?.conversation ?? ""] }])
    case "interrupt":
      if let a = agents[doc], a.working { say("\(doc): interrupted by \(c.app)"); a.interrupt() }
    case "answer":
      guard let a = agents[doc], let id = m["id"] as? String, a.asking?["id"] as? String == id else { return }
      let allow = m["allow"] as? Bool ?? false
      say("\(doc): \(allow ? "allowed" : "denied") by \(c.app)")
      a.answer(allow: allow, input: m["input"] as? [String: Any])
      tell(doc, ["op": "answered", "doc": doc, "id": id])
    case "stop":
      agents[doc]?.letGo()
      c.send(["op": "stopped", "doc": doc])
    case "set":
      guard let a = agents[doc], let option = m["option"] as? String, let value = m["value"] as? String else { return }
      var r = records[doc] ?? Record(folder: a.folder, conversation: UUID().uuidString.lowercased())
      if option == "agent" {
        guard agentIDs.contains(value) else { return }
        r.agent = value
        records[doc] = r; saveRecords()
        if a.process != nil, !a.working, a.link?.id != value { a.letGo() }
        warm(a)   /* the other started now: its models and modes shown, its first answer sooner */
      } else {
        let agent = a.chosen
        var mine = r.choices?[agent] ?? [:]
        mine[option] = value
        r.choices = (r.choices ?? [:]).merging([agent: mine]) { $1 }
        records[doc] = r; saveRecords()
        if a.link?.id == agent, a.open { a.link?.apply(option, value) }
      }
      say("\(doc): \(option) set to \(value) by \(c.app)")
      tell(doc, optionsMessage(a))
    case "agents":
      c.send(["op": "agents", "list": agentList()])
    case "signin":
      guard let agent = m["agent"] as? String, agentIDs.contains(agent) else { return }
      say("\(agent): sign-in asked by \(c.app)")
      DispatchQueue.global().async {
        let (ok, why) = signIn(agent)
        let list = agentList()
        queue.async {
          var done: [String: Any] = ["op": "signedIn", "agent": agent, "ok": ok]
          if let why { done["why"] = why }
          c.send(done); c.send(["op": "agents", "list": list])
        }
      }
    default: break
    }
  }
  func merge(_ a: Agent) {
    let all = setups[a.doc] ?? [:]
    if let fd = opened[a.doc]?.last(where: { all[$0] != nil }), let last = all[fd] { a.setup = last }
    var servers: [String: String] = [:]
    for s in all.values { for (k, v) in s["servers"] as? [String: String] ?? [:] { servers[k] = v } }
    a.servers = servers
  }
  func leave(_ c: Connection, _ doc: String) {
    c.docs.remove(doc)
    setups[doc]?[c.fd] = nil
    opened[doc]?.removeAll { $0 == c.fd }
    guard let a = agents[doc] else { return }
    if showing(doc).isEmpty {
      if a.working { return }   /* let go once its turn ends */
      a.letGo()
      if a.process == nil { agents[doc] = nil }
    } else { merge(a) }
  }
  /* seconds: left before it is denied unanswered */
  func waiting(_ a: Agent, _ asked: [String: Any]) -> [String: Any] {
    var m = asked; m["op"] = "permission"; m["doc"] = a.doc
    m["seconds"] = max(0, Int(((asked["until"] as? Date) ?? Date()).timeIntervalSinceNow.rounded()))
    m["until"] = nil
    return m
  }
  /* CAPSULE_AGENTS_ASK_SECONDS for a check */
  static let unanswered: TimeInterval = ProcessInfo.processInfo.environment["CAPSULE_AGENTS_ASK_SECONDS"].flatMap(Double.init) ?? 300
  func asking(_ a: Agent, _ request: [String: Any]) {
    guard let id = request["id"] as? String else { return }
    var asked = request; asked["until"] = Date().addingTimeInterval(Service.unanswered)
    a.asking = asked
    say("\(a.doc): asking to use \(request["tool"] ?? "?")")
    let w = DispatchWorkItem { [weak self, weak a] in
      guard let self, let a, a.asking?["id"] as? String == id else { return }
      say("\(a.doc): unanswered, denied")
      a.answer(allow: false, input: nil, why: "No answer came in time, so this was denied.")
      self.tell(a.doc, ["op": "answered", "doc": a.doc, "id": id])
    }
    a.unanswered = w
    queue.asyncAfter(deadline: .now() + Service.unanswered, execute: w)
    tell(a.doc, waiting(a, asked))
  }
  func withdrawn(_ a: Agent, _ id: String) {
    guard a.asking?["id"] as? String == id else { return }
    a.unanswered?.cancel(); a.unanswered = nil; a.asking = nil
    tell(a.doc, ["op": "answered", "doc": a.doc, "id": id])
  }
  func wired(_ a: Agent) -> Agent {
    a.onLine = { [weak self] a, l in self?.write(a.doc, l) }
    a.onPiece = { [weak self] a, text in self?.tell(a.doc, ["op": "piece", "doc": a.doc, "text": text]) }
    a.onAsking = { [weak self] a, r in self?.asking(a, r) }
    a.onWithdrawn = { [weak self] a, id in self?.withdrawn(a, id) }
    a.onTurnEnd = { [weak self] a, end in self?.turnEnded(a, end) }
    a.onEnd = { [weak self] a in self?.agentEnded(a) }
    a.onOptions = { [weak self] a in
      guard let self, let id = a.link?.id else { return }
      remember(options: a.options, of: id)
      self.tell(a.doc, self.optionsMessage(a))
    }
    return a
  }
  func warm(_ a: Agent) {
    guard !a.working, !showing(a.doc).isEmpty, a.process == nil || !a.open || a.link?.id != a.chosen else { return }
    if a.process != nil { a.letGo() }
    if let why = a.start() { say("\(a.doc): \(why)"); return }
    let w = DispatchWorkItem { [weak a] in if a?.working == false { a?.letGo() } }
    a.idle = w
    queue.asyncAfter(deadline: .now() + Service.idleAgent, execute: w)
  }
  func optionsMessage(_ a: Agent) -> [String: Any] {
    let agent = a.chosen
    let base = a.link?.id == agent && !a.options.isEmpty ? a.options : knownOptions(agent)
    let choices = a.choices(agent)
    let list = base.map { o -> [String: Any] in
      var o = o
      /* a choice the agent no longer offers (auto, after a model that can't run it) is not shown as the current one */
      if let id = o["id"] as? String, let v = choices[id],
         (o["values"] as? [[String: Any]])?.contains(where: { $0["value"] as? String == v }) ?? true { o["current"] = v }
      return o
    }
    return ["op": "options", "doc": a.doc, "agent": agent, "list": list]
  }
  func write(_ doc: String, _ line: [String: Any]) {
    var l = line; l["at"] = now()
    if let c = records[doc]?.conversation { record(c, l) }
    tell(doc, ["op": "line", "doc": doc, "line": l])
  }
  func turnEnded(_ a: Agent, _ end: [String: Any]) {
    if let id = a.link?.id {
      if end["signin"] as? Bool == true { remember(signedIn: false, of: id) }
      else if end["reason"] as? String == "done" { remember(signedIn: true, of: id) }
    }
    write(a.doc, end)
    a.interrupted = false; a.denied = false
    a.working = false
    unread(a.doc, true)   /* before the apps hear the turn is over, so a card looking on takes it off at once (seen) */
    tell(a.doc, ["op": "state", "doc": a.doc, "working": false])
    if showing(a.doc).isEmpty { a.letGo(); return }
    let w = DispatchWorkItem { [weak a] in a?.letGo() }
    a.idle = w
    queue.asyncAfter(deadline: .now() + Service.idleAgent, execute: w)
  }
  func agentEnded(_ a: Agent) {
    if let id = a.asking?["id"] as? String {
      a.unanswered?.cancel(); a.unanswered = nil; a.asking = nil
      tell(a.doc, ["op": "answered", "doc": a.doc, "id": id])
    }
    if a.working {
      a.working = false
      unread(a.doc, true)   /* the failure is the reply */
      var end: [String: Any] = ["type": "end", "reason": a.interrupted ? "stopped" : "failed"]
      if !a.interrupted { end["why"] = "\(a.link?.name ?? "The agent") stopped." }
      if let at = a.asked { end["seconds"] = Date().timeIntervalSince(at) }
      a.interrupted = false; a.denied = false
      write(a.doc, end)
      tell(a.doc, ["op": "state", "doc": a.doc, "working": false])
    }
    if showing(a.doc).isEmpty { agents[a.doc] = nil }
    maybeQuit()
  }
  func maybeQuit() {
    guard connections.isEmpty, agents.values.allSatisfy({ $0.process == nil }) else { return }
    quitting?.cancel()
    let w = DispatchWorkItem { [weak self] in
      guard let self, self.connections.isEmpty, self.agents.values.allSatisfy({ $0.process == nil }) else { return }
      say("quitting: nothing to do")
      unlink(socketPath); exit(0)
    }
    quitting = w
    queue.asyncAfter(deadline: .now() + Service.idleService, execute: w)
  }
}

// ---------- the program ----------

func serve() -> Never {
  try? FileManager.default.createDirectory(at: capsule, withIntermediateDirectories: true)
  if let fd = AgentsSocket.connect() { close(fd); say("another copy is running"); exit(0) }
  unlink(socketPath)   /* a copy that ended without tidying */
  let fd = socket(AF_UNIX, SOCK_STREAM, 0)
  var a = AgentsSocket.address
  let bound = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
  guard bound == 0, listen(fd, 16) == 0 else {
    /* bound by another copy between the look and the bind: that copy serves */
    say("the socket is taken"); exit(0)
  }
  chmod(socketPath, 0o600)
  signal(SIGPIPE, SIG_IGN)
  let service = Service()
  let accept = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
  accept.setEventHandler {
    let c = Darwin.accept(fd, nil, nil)
    if c >= 0 { service.accepted(c) }
  }
  accept.resume()
  let parent = getppid()
  if parent == 1 { say("started with no app"); unlink(socketPath); exit(0) }
  let watch = DispatchSource.makeProcessSource(identifier: parent, eventMask: .exit, queue: queue)
  watch.setEventHandler {
    say("the app quit: ending its agents")
    for a in service.agents.values { a.letGo(); a.process?.terminate() }
    unlink(socketPath); exit(0)
  }
  watch.resume()
  if getppid() != parent { say("the app quit as this copy started"); unlink(socketPath); exit(0) }
  queue.async { service.maybeQuit() }
  say("serving at \(socketPath) for process \(parent)")
  DispatchQueue.global().async { _ = agentEnvironment }   /* after the socket: the app waits for it with its main thread held */
  dispatchMain()
}

func request(_ m: [String: Any]) -> Never {
  guard let fd = AgentsSocket.connect() else { print("capsule-agents is not running"); exit(1) }
  _ = AgentsSocket.write(fd, AgentsSocket.line(["op": "hello", "app": "capsule-agents"]))
  _ = AgentsSocket.write(fd, AgentsSocket.line(m))
  var got = Data(), chunk = [UInt8](repeating: 0, count: 65536)
  while true {
    let n = read(fd, &chunk, chunk.count)
    if n <= 0 { break }
    got.append(contentsOf: chunk[0..<n])
    let lines = got.split(separator: 0x0A)
    if lines.count >= 2, let last = try? JSONSerialization.jsonObject(with: Data(lines[1])),
       let d = try? JSONSerialization.data(withJSONObject: last, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) {
      print(String(data: d, encoding: .utf8) ?? ""); exit(0)
    }
  }
  exit(1)
}

let args = Array(CommandLine.arguments.dropFirst())
switch args.first {
case nil, "serve": serve()
case "list": request(["op": "list"])
case "stop" where args.count >= 2: request(["op": "stop", "doc": args[1]])
case "mcp-bridge" where args.count >= 2: mcpBridge(args[1])
default: print("capsule-agents [serve | list | stop <doc> | mcp-bridge <url>]"); exit(2)
}
