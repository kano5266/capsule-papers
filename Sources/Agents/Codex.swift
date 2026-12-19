/* Codex's app server (codex app-server): the JSON-RPC protocol OpenAI's own clients speak, a message a line without the
   "jsonrpc" member; its types are what `codex app-server generate-ts` writes. Spoken to directly rather than through
   codex-acp, which would be one more program to install. */
import Foundation

final class CodexLink: RPCLink {
  private var thread: String?
  private var turn: String?
  private var waiting: [(String, Missed, [String])] = []   /* questions asked before the thread is open */
  private var fresh = false                                /* a thread begun anew: handed the whole conversation */
  private var texts: [String: String] = [:]                /* each message being written, by its item */
  private var steps: [String: [String: Any]] = [:]         /* each step begun, by its item: its line, for a permission */
  private var permission: (id: Any, asked: String)?
  private var interruptDue = false                         /* stopped before turn/start answered with the turn's id */
  private var changing: [String: [String]] = [:]           /* each file change begun, by its item: its files */
  private var restartDue = false                           /* the mode changed while a turn ran: a new profile at its end */

  init(agent: Agent) { super.init(agent: agent, id: "codex", name: "Codex", header: false) }

  override func start() -> String? {
    guard let agent else { return nil }
    guard let path = agentProgram(id) else { return "Chat needs Codex. Install it, then ask again." }
    var args = ["app-server"]
    for name in agent.servers.keys.sorted() { args += ["-c", "mcp_servers.\(name).url=\"\(agent.servers[name] ?? "")\""] }
    guard run(path, args, in: agent.folder) else { return "Codex could not start." }
    say("\(agent.doc): started Codex at \(path), tools \(agent.servers.keys.sorted())")
    request("initialize", ["clientInfo": ["name": "capsule", "title": "Capsule", "version": "1"],
                           "capabilities": ["experimentalApi": false, "requestAttestation": false]]) { [weak self] result, error in
      guard let self else { return }
      guard result != nil else { self.failed(error); return }
      self.notify("initialized", [:])
      self.openThread()
      self.request("model/list", [:]) { [weak self] result, _ in self?.listed(result?["data"] as? [[String: Any]] ?? []) }
    }
    return nil
  }
  /* pictures as Codex's local images, before the words; a PDF, which it takes no other way, named by its path */
  override func ask(_ words: String, missed: Missed, images: [String]) {
    guard let thread else { waiting.append((words, missed, images)); return }
    let text = missed.before(words, fresh: fresh)
    fresh = false
    let pdfs = images.filter(isDocument), said = pdfs.isEmpty ? text : text + "\n\n[PDFs going with this question, as files: " + pdfs.joined(separator: ", ") + "]"
    let input: [[String: Any]] = images.filter { !isDocument($0) }.map { ["type": "localImage", "path": $0] } + [["type": "text", "text": said, "text_elements": [Any]()]]
    var params: [String: Any] = ["threadId": thread, "input": input]
    if let model = agent?.choices(id)["model"] { params["model"] = model }   /* the conversation's model and effort, from this turn on */
    if let effort = agent?.choices(id)["effort"] { params["effort"] = effort }
    if mode != threadMode, !confined {
      threadMode = mode
      params["sandboxPolicy"] = ["type": sandbox == "read-only" ? "readOnly" : "workspaceWrite"]
      params["approvalsReviewer"] = reviewer
    }
    request("turn/start", params) { [weak self] result, error in
      guard let self else { return }
      if let id = (result?["turn"] as? [String: Any])?["id"] as? String {
        self.turn = id
        if self.interruptDue { self.interruptDue = false; self.request("turn/interrupt", ["threadId": thread, "turnId": id]) { _, _ in } }
      } else if result == nil { self.ended(status: "failed", error: ["message": self.why(error)]) }
    }
  }
  override func interrupt() {
    if let p = permission {
      permission = nil
      respond(p.id, ["decision": "cancel"])
      if let agent { agent.onWithdrawn?(agent, p.asked) }
    }
    guard let thread else { waiting = []; ended(status: "interrupted", error: nil); return }
    if let turn { request("turn/interrupt", ["threadId": thread, "turnId": turn]) { _, _ in } } else { interruptDue = true }
  }
  /* a denial ends the turn, as Claude Code's does */
  override func answer(allow: Bool, input: [String: Any]?, why: String, asked: [String: Any]) {
    guard let p = permission, asked["id"] as? String == p.asked else { return }
    permission = nil
    respond(p.id, ["decision": allow ? "accept" : "decline"])
    if !allow, let thread, let turn { request("turn/interrupt", ["threadId": thread, "turnId": turn]) { _, _ in } }
  }

   // ---------- its models ----------

  private var options: [[String: Any]] = []
  private var models: [[String: Any]] = []
  private func listed(_ all: [[String: Any]]) {
    models = all.filter { $0["hidden"] as? Bool != true }
    options = []
    if !models.isEmpty {
      let current = agent?.choices(id)["model"] ?? models.first { $0["isDefault"] as? Bool == true }?["model"] as? String ?? ""
      options = [["id": "model", "name": "Model", "category": "model", "current": current,
                  "values": models.map { ["value": $0["model"] ?? "", "name": $0["displayName"] ?? $0["model"] ?? "", "description": $0["description"] ?? ""] }]]
      efforts(of: current)
    }
    /* Claude Code's ids, so that the card names them alike; none for an app that lets its agent change nothing */
    if writes {
      options.append(["id": "mode", "name": "Mode", "category": "mode", "current": mode,
                      "values": [["value": "default", "name": "Ask before edits"], ["value": "acceptEdits", "name": "Accept edits"], ["value": "auto", "name": "Auto"]]])
    }
    if !options.isEmpty { reported(options) }
  }
  private func efforts(of model: String) {
    options.removeAll { $0["id"] as? String == "effort" }
    guard let m = models.first(where: { $0["model"] as? String == model }), let all = m["supportedReasoningEfforts"] as? [[String: Any]], !all.isEmpty else { return }
    let chosen = agent?.choices(id)["effort"]
    let current = chosen.flatMap { c in all.contains { $0["reasoningEffort"] as? String == c } ? c : nil } ?? m["defaultReasoningEffort"] as? String ?? ""
    options.insert(["id": "effort", "name": "Effort", "category": "thought_level", "current": current,
                    "values": all.map { ["value": $0["reasoningEffort"] ?? "", "name": $0["reasoningEffort"] ?? "", "description": $0["description"] ?? ""] }],
                   at: min(1, options.count))
  }
  /* given with the next turn; a mode under a profile by starting Codex again, its thread resumed with the profile the
     mode asks for: a turn's sandboxPolicy would replace the profile */
  override func apply(_ option: String, _ value: String) {
    options = options.map { o in var o = o; if o["id"] as? String == option { o["current"] = value }; return o }
    if option == "model" { efforts(of: value) }
    reported(options)
    if option == "mode", confined, thread != nil, mode != threadMode {
      if agent?.working == true { restartDue = true } else { letGo() }
    }
  }

   // ---------- the thread ----------

  private var standing: String? { (agent?.setup["standing"] as? String).flatMap { $0.isEmpty ? nil : $0 } }
  private var writes: Bool { mayWrite(agent?.setup ?? [:]) }
  /* the conversation's mode, else the app's; one Codex has no counterpart of (Claude Code's plan) is Accept edits */
  private var mode: String {
    let m = agent?.choices(id)["mode"] ?? agent?.setup["mode"] as? String ?? "acceptEdits"
    return ["default", "acceptEdits", "auto"].contains(m) ? m : "acceptEdits"
  }
  /* Ask before edits is Codex's read-only sandbox, which asks to go beyond it on request; Auto has Codex's own reviewer
     answer what would be asked */
  private var sandbox: String { writes && mode != "default" ? "workspace-write" : "read-only" }
  private var reviewer: String { writes && mode == "auto" ? "auto_review" : "user" }
  private var threadMode: String?   /* the mode the thread was opened or last turned in */

  /* where the app gives Claude Code no shell, Codex's commands reach what Claude Code's tools reach, by Codex's own
     permission profile (developers.openai.com/codex/permissions, beta in 0.177; given, it replaces the sandbox setting,
     which is then left out), with neither its web search nor the person's skills */
  private var confined: Bool { !mayShell(agent?.setup ?? [:]) }
  private var denied: [Rule] { (agent?.setup["denied"] as? [String] ?? []).compactMap(Rule.init) }
  private var folder: String { real(agent?.folder ?? "") }
  private var config: [String: Any] {
    guard confined, let agent else { return [:] }
    var files = [":minimal": "read", ":tmpdir": "write"]
    /* Codex runs itself in the sandbox, to read AGENTS.md: its program's folder, and its target's above its bin */
    if let program = agentProgram(id) {
      let u = URL(fileURLWithPath: real(program))
      files[(program as NSString).deletingLastPathComponent] = "read"
      files[u.deletingLastPathComponent().deletingLastPathComponent().path] = "read"
    }
    for r in agent.setup["readable"] as? [String] ?? [] { files[r] = "read" }
    let writes = sandbox == "workspace-write"
    files[folder] = writes ? "write" : "read"
    /* a glob only denies, reading too, so a file not to be changed is named as it is now and only read */
    let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
    for rule in denied {
      if rule.tool == "Read" { files[rule.path(in: folder)] = "deny" }
      else if writes, ["Edit", "Write"].contains(rule.tool) {
        for n in names where rule.matches(folder + "/" + n, in: folder) && files[folder + "/" + n] == nil { files[folder + "/" + n] = "read" }
      }
    }
    return ["default_permissions": "capsule", "permissions": ["capsule": ["filesystem": files]],
            "web_search": "disabled", "skills": ["include_instructions": false]]
  }
  private func refused(_ path: String, _ tools: [String]) -> Bool {
    denied.contains { tools.contains($0.tool) && $0.matches(path, in: folder) }
  }

  private func openThread() {
    guard let agent, let conversation = records[agent.doc]?.conversation else { return }
    threadMode = mode
    var params: [String: Any] = ["cwd": agent.folder, "approvalPolicy": "on-request", "approvalsReviewer": reviewer]
    if confined { params["config"] = config } else { params["sandbox"] = sandbox }
    if let s = standing { params["developerInstructions"] = s }
    let fresh = { [weak self] in
      self?.request("thread/start", params) { result, error in
        guard let self else { return }
        guard let id = (result?["thread"] as? [String: Any])?["id"] as? String else { self.failed(error); return }
        record(conversation, ["type": "session", "at": now(), "agent": self.id, "session": id])
        self.opened(id, new: true)
      }
    }
    guard let known = session(conversation, of: id) else { fresh(); return }
    var again = params; again["threadId"] = known; again["excludeTurns"] = true
    request("thread/resume", again) { [weak self] result, _ in
      guard let self else { return }
      if result != nil { self.opened(known, new: false) } else { fresh() }
    }
  }
  private func opened(_ id: String, new: Bool) {
    thread = id; fresh = new
    if let agent { say("\(agent.doc): \(new ? "new" : "resumed") Codex thread \(id.prefix(12))") }
    let asked = waiting; waiting = []
    for (words, missed, images) in asked { ask(words, missed: missed, images: images) }
  }
  private func failed(_ error: [String: Any]?) {
    waiting = []
    ended(status: "failed", error: ["message": why(error)])
    letGo()
    process?.terminate()
  }
  private func why(_ error: [String: Any]?) -> String {
    (error?["message"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Codex could not answer."
  }

   // ---------- a turn ----------

  override func notified(_ method: String, _ params: [String: Any]) {
    guard let agent else { return }
    switch method {
    case "item/agentMessage/delta":
      guard let item = params["itemId"] as? String, let d = params["delta"] as? String else { return }
      texts[item, default: ""] += d
      agent.onPiece?(agent, d)
    case "item/started":
      if let item = params["item"] as? [String: Any], let line = step(item) {
        let id = line["id"] as? String ?? ""
        steps[id] = line
        if let changes = item["changes"] as? [[String: Any]] { changing[id] = changes.compactMap { $0["path"] as? String } }
        agent.onLine?(agent, line)
      }
    case "item/completed":
      guard let item = params["item"] as? [String: Any], let id = item["id"] as? String else { return }
      if item["type"] as? String == "agentMessage" {
        let text = item["text"] as? String ?? texts[id] ?? ""
        texts[id] = nil
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { agent.onLine?(agent, ["type": "said", "text": text]) }
      } else if steps[id] != nil {
        steps[id] = nil; changing[id] = nil
        agent.onLine?(agent, ["type": "done", "id": id, "failed": ["failed", "declined"].contains(item["status"] as? String ?? "")])
      }
    case "turn/completed":
      let t = params["turn"] as? [String: Any] ?? [:]
      ended(status: t["status"] as? String ?? "completed", error: t["error"] as? [String: Any])
    case "serverRequest/resolved":   /* a permission settled without the person (the turn ended) */
      if let p = permission, "\(params["requestId"] ?? "")" == "\(p.id)" {
        permission = nil
        agent.onWithdrawn?(agent, p.asked)
      }
    default: break
    }
  }
  private func step(_ item: [String: Any]) -> [String: Any]? {
    guard let id = item["id"] as? String else { return nil }
    switch item["type"] as? String {
    case "commandExecution":
      /* the commands inside the shell Codex wraps them in, and what it reads them as */
      let actions = item["commandActions"] as? [[String: Any]] ?? []
      let inner = actions.compactMap { $0["command"] as? String }.joined(separator: " && ")
      let command = inner.isEmpty ? item["command"] as? String ?? "" : inner
      var line: [String: Any] = ["type": "step", "id": id, "tool": "commandExecution", "title": command, "kind": "execute", "input": short(["command": command])]
      if let read = actions.last(where: { $0["type"] as? String == "read" }), var path = read["path"] as? String {
        if !path.hasPrefix("/"), let cwd = item["cwd"] as? String { path = cwd + "/" + path }
        line["kind"] = "read"; line["input"] = ["file_path": path]
      } else if let search = actions.first(where: { $0["type"] as? String == "search" }) {
        line["kind"] = "search"; line["input"] = ["pattern": search["query"] as? String ?? command]
      }
      return line
    case "fileChange":
      let path = (item["changes"] as? [[String: Any]])?.first?["path"] as? String ?? ""
      return ["type": "step", "id": id, "tool": "fileChange", "title": path, "kind": "edit", "input": ["file_path": path]]
    case "mcpToolCall":
      return ["type": "step", "id": id, "tool": "mcp__\(item["server"] ?? "")__\(item["tool"] ?? "")", "kind": "other",
              "input": short(item["arguments"] as? [String: Any] ?? [:])]
    default: return nil
    }
  }
  private func ended(status: String, error: [String: Any]?) {
    guard let agent, agent.working else { return }
    turn = nil
    if restartDue { restartDue = false; letGo() }
    var end: [String: Any] = ["type": "end"]
    if let at = agent.asked { end["seconds"] = Date().timeIntervalSince(at) }
    if agent.interrupted { end["reason"] = "stopped" }
    else if agent.denied { end["reason"] = "denied" }
    else if status == "interrupted" { end["reason"] = "stopped" }
    else if status == "failed" {
      let kind = error?["codexErrorInfo"], info = kind as? String, words = why(error)
      /* an upstream HTTP status comes inside an object kind ({"httpConnectionFailed": {"httpStatusCode": 401}} with no
         account), as Codex's CodexErrorInfo type says */
      let http = (kind as? [String: Any])?.values.compactMap { ($0 as? [String: Any])?["httpStatusCode"] as? Int }.first
      let signin = info == "unauthorized" || http == 401
      end["reason"] = info == "usageLimitExceeded" || (info == nil && limit(words)) ? "limit" : "failed"
      end["why"] = signin ? "Sign in to Codex, then ask again." : words
      if signin { end["signin"] = true }
    } else { end["reason"] = "done" }
    agent.onTurnEnd?(agent, end)
  }

   // ---------- requests from Codex ----------

  override func requested(_ method: String, _ id: Any, _ params: [String: Any]) {
    guard let agent, method == "item/commandExecution/requestApproval" || method == "item/fileChange/requestApproval" else { fail(id); return }
    let item = params["itemId"] as? String ?? "", step = steps[item]
    /* the app's denied files never offered, as Claude Code refuses them: a change to one, or a command reading one
       asking to leave the sandbox */
    let reads = (params["commandActions"] as? [[String: Any]] ?? []).filter { $0["type"] as? String == "read" }.compactMap { $0["path"] as? String }
      .map { $0.hasPrefix("/") ? $0 : (params["cwd"] as? String ?? folder) + "/" + $0 }
    if (changing[item] ?? []).contains(where: { refused($0, ["Edit", "Write"]) }) || reads.contains(where: { refused($0, ["Read"]) }) {
      say("\(agent.doc): Codex refused \((changing[item] ?? []) + reads), denied by the app")
      respond(id, ["decision": "decline"])
      return
    }
    let asked = "codex-\(id)"
    permission = (id, asked)
    var request: [String: Any] = ["id": asked, "description": params["reason"] as? String ?? "", "tool_use_id": item]
    if method == "item/commandExecution/requestApproval" {
      let command = params["command"] as? String ?? step?["title"] as? String ?? ""
      request["tool"] = command; request["kind"] = "execute"; request["input"] = ["command": command]
    } else {
      let path = step?["title"] as? String ?? params["grantRoot"] as? String ?? ""
      request["tool"] = "apply_patch"; request["kind"] = "edit"; request["input"] = ["file_path": path]   /* Codex's own name for the tool */
    }
    agent.onAsking?(agent, request)
  }
}
