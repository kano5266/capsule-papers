/* an agent of the Agent Client Protocol (agentclientprotocol.com, protocol version 1): JSON-RPC 2.0, a message a line
   on its standard input and output. The client offers no file system and no terminal, so the agent uses its own tools.
   session/resume replays no history; session/load's replay is ignored, the record being Capsule's own. */
import Foundation

struct ACPAgent {
  let id: String        /* as the record and the apps name it */
  let name: String
  let program: String
  let args: [String]
}
let acpAgents = [
  ACPAgent(id: "gemini", name: "Gemini CLI", program: "gemini", args: ["--acp"]),
  ACPAgent(id: "antigravity", name: "Antigravity", program: "agy", args: ["acp"]),
  ACPAgent(id: "opencode", name: "OpenCode", program: "opencode", args: ["acp"]),
  ACPAgent(id: "qwen", name: "Qwen Code", program: "qwen", args: ["--acp"]),
]

final class ACPLink: RPCLink {
  let spec: ACPAgent
  private var capabilities: [String: Any] = [:]
  private var authMethods: [[String: Any]] = []
  private var sessionID: String?
  private var waiting: [(String, Missed, [String])] = []  /* questions asked before the session is open */
  private var fresh = false                    /* a session begun anew: handed the whole conversation */
  private var loading = false                  /* session/load replaying the conversation: its updates ignored */
  private var standingDue = false              /* a new session of an agent that takes no system prompt: the standing note goes before the first question */
  private var text = ""                        /* the message being written */
  private var begun: Set<String> = [], finished: Set<String> = []
  private var held: [String: [String: Any]] = [:]   /* steps announced, not yet under way: their target may come later */
  private var heldOrder: [String] = []
  private var permission: (id: Any, asked: String, options: [[String: Any]])?
  private var configs: [[String: Any]] = []                 /* its models and modes, as the card's options */
  private var legacy: Set<String> = []                      /* those given as the older models and modes, set by set_model and set_mode */

  init(agent: Agent, spec: ACPAgent) { self.spec = spec; super.init(agent: agent, id: spec.id, name: spec.name, header: true) }

  override func start() -> String? {
    guard let agent else { return nil }
    guard let path = agentProgram(spec.id) else { return "Chat needs \(spec.name). Install it, then ask again." }
    guard run(path, spec.args, in: agent.folder, errors: true) else { return "\(spec.name) could not start." }
    say("\(agent.doc): started \(spec.name) at \(path)")
    request("initialize", ["protocolVersion": 1,
                           "clientCapabilities": ["fs": ["readTextFile": false, "writeTextFile": false], "terminal": false],
                           "clientInfo": ["name": "capsule", "title": "Capsule", "version": "1"]]) { [weak self] result, error in
      guard let self else { return }
      guard let result else { self.failed(error); return }
      self.capabilities = result["agentCapabilities"] as? [String: Any] ?? [:]
      self.authMethods = result["authMethods"] as? [[String: Any]] ?? []
      self.openSession()
    }
    return nil
  }
  /* pictures as image blocks where the agent takes them (promptCapabilities.image), else named by their files */
  override func ask(_ words: String, missed: Missed, images: [String]) {
    guard let session = sessionID else { waiting.append((words, missed, images)); return }
    var prompt = missed.before(words, fresh: fresh)
    if standingDue, let s = standing { prompt = s + "\n\n" + prompt }
    standingDue = false; fresh = false
    let inline = (capabilities["promptCapabilities"] as? [String: Any])?["image"] as? Bool == true
    var blocks: [[String: Any]] = []
    let pictures = images.filter { !isDocument($0) }, pdfs = images.filter(isDocument)
    if inline { blocks = pictures.compactMap(inlined).map { ["type": "image", "mimeType": $0.mime, "data": $0.data] } }
    else if !pictures.isEmpty { prompt += "\n\n[Pictures going with this question, as files: " + pictures.joined(separator: ", ") + "]" }
    if !pdfs.isEmpty { prompt += "\n\n[PDFs going with this question, as files: " + pdfs.joined(separator: ", ") + "]" }
    request("session/prompt", ["sessionId": session, "prompt": blocks + [["type": "text", "text": prompt]]]) { [weak self] result, error in
      guard let self else { return }
      self.said()
      self.ended(result?["stopReason"] as? String, error)
    }
  }
  /* a permission waiting answered as cancelled first, as the protocol asks */
  override func interrupt() {
    if let p = permission {
      permission = nil
      respond(p.id, ["outcome": ["outcome": "cancelled"]])
      if let agent { agent.onWithdrawn?(agent, p.asked) }
    }
    if let session = sessionID { notify("session/cancel", ["sessionId": session]) } else { waiting = []; ended(nil, nil) }
  }
  /* once before always; a denial cancels the turn, as Claude Code's does */
  override func answer(allow: Bool, input: [String: Any]?, why: String, asked: [String: Any]) {
    guard let p = permission, asked["id"] as? String == p.asked else { return }
    permission = nil
    let kinds = allow ? ["allow_once", "allow_always"] : ["reject_once", "reject_always"]
    if let option = kinds.lazy.compactMap({ k in p.options.first { $0["kind"] as? String == k } }).first {
      respond(p.id, ["outcome": ["outcome": "selected", "optionId": option["optionId"] ?? ""]])
    } else {
      respond(p.id, ["outcome": ["outcome": "cancelled"]])
    }
    if !allow, let session = sessionID { notify("session/cancel", ["sessionId": session]) }
  }

  override func notified(_ method: String, _ params: [String: Any]) {
    if method == "session/update" { update(params) }
  }

   // ---------- the session ----------

  private var standing: String? { (agent?.setup["standing"] as? String).flatMap { $0.isEmpty ? nil : $0 } }
  private var sessionCapabilities: [String: Any] { capabilities["sessionCapabilities"] as? [String: Any] ?? [:] }
  /* over HTTP when the agent takes that; else through this program's bridge on standard input and output, which every
     ACP agent must take */
  private var servers: [[String: Any]] {
    guard let agent else { return [] }
    let http = (capabilities["mcpCapabilities"] as? [String: Any])?["http"] as? Bool == true
    return agent.servers.keys.sorted().map { name in
      let url = agent.servers[name] ?? ""
      return http ? ["type": "http", "name": name, "url": url, "headers": [[String: Any]]()]
                  : ["name": name, "command": selfPath, "args": ["mcp-bridge", url], "env": [[String: Any]]()]
    }
  }
  private func openSession() {
    guard let agent, let conversation = records[agent.doc]?.conversation else { return }
    var params: [String: Any] = ["cwd": agent.folder, "mcpServers": servers]
    /* the folders the app lets its agent read beyond its own, so reading them asks nothing */
    if let readable = agent.setup["readable"] as? [String], !readable.isEmpty, sessionCapabilities["additionalDirectories"] is [String: Any] {
      params["additionalDirectories"] = readable
    }
    if let s = standing, sessionCapabilities["systemPrompt"] is [String: Any] {
      params["systemPrompt"] = ["mode": "append", "content": [["type": "text", "text": s]]]
    }
    let fresh = { [weak self] in
      self?.request("session/new", params) { result, error in
        guard let self else { return }
        guard let id = result?["sessionId"] as? String else { self.failed(error); return }
        record(conversation, ["type": "session", "at": now(), "agent": self.spec.id, "session": id])
        self.configured(result ?? [:])
        self.standingDue = params["systemPrompt"] == nil && self.standing != nil
        self.opened(id, new: true)
      }
    }
    guard let known = session(conversation, of: spec.id) else { fresh(); return }
    var again = params; again["sessionId"] = known
    let method = sessionCapabilities["resume"] is [String: Any] ? "session/resume" : capabilities["loadSession"] as? Bool == true ? "session/load" : nil
    guard let method else { fresh(); return }
    loading = method == "session/load"
    request(method, again) { [weak self] result, _ in
      guard let self else { return }
      self.loading = false
      if let result { self.configured(result); self.opened(known, new: false) } else { fresh() }
    }
  }
  private func opened(_ id: String, new: Bool) {
    sessionID = id; fresh = new
    if let agent {
      var choices = agent.choices(spec.id)
      /* no mode chosen: the agent's like the app's, never one that asks less */
      if choices["mode"] == nil, let wanted = agent.setup["mode"] as? String, let mode = configs.first(where: { $0["category"] as? String == "mode" }),
         let id = mode["id"] as? String, let like = (mode["values"] as? [[String: Any]] ?? []).compactMap({ $0["value"] as? String }).first(where: { same($0, wanted) }) {
        choices[id] = like
      }
      for (option, value) in choices where configs.contains(where: { $0["id"] as? String == option && $0["current"] as? String != value }) { apply(option, value) }
    }
    if let agent { say("\(agent.doc): \(new ? "new" : "resumed") \(spec.name) session \(id.prefix(12))") }
    let asked = waiting; waiting = []
    for (words, missed, images) in asked { ask(words, missed: missed, images: images) }
  }
  private func failed(_ error: [String: Any]?) {
    guard let agent else { return }
    waiting = []
    if agent.working {
      var end: [String: Any] = ["type": "end", "reason": "failed", "why": why(error)]
      if let at = agent.asked { end["seconds"] = Date().timeIntervalSince(at) }
      signIn(error, &end)
      agent.onTurnEnd?(agent, end)
    }
    letGo()
    process?.terminate()
  }
  /* -32000: the protocol's "authentication required" */
  private func why(_ error: [String: Any]?) -> String {
    if error?["code"] as? Int == -32000 { return "Sign in to \(spec.name), then ask again." }
    return (error?["message"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "\(spec.name) could not answer."
  }
  /* how: where the agent offers no sign-in it runs itself (an auth method of type agent, the protocol's default), the
     words of its first method, which say how to sign in by other means */
  private func signIn(_ error: [String: Any]?, _ end: inout [String: Any]) {
    guard error?["code"] as? Int == -32000 else { return }
    end["signin"] = true
    if !authMethods.contains(where: { ($0["type"] as? String ?? "agent") == "agent" }), let m = authMethods.first {
      end["how"] = (m["description"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? m["name"] as? String
    }
  }

   // ---------- a turn ----------

  private func update(_ params: [String: Any]) {
    guard let agent, !loading, params["sessionId"] as? String == sessionID, let u = params["update"] as? [String: Any] else { return }
    switch u["sessionUpdate"] as? String {
    case "agent_message_chunk":
      guard let c = u["content"] as? [String: Any], c["type"] as? String == "text", let t = c["text"] as? String else { return }
      text += t
      agent.onPiece?(agent, t)
    case "config_option_update":
      configured(u)
    case "current_mode_update":
      if let mode = u["currentModeId"] as? String { current("mode", mode) }
    case "tool_call", "tool_call_update":
      guard let id = u["toolCallId"] as? String else { return }
      if !begun.contains(id) {
        if held[id] == nil {
          guard u["title"] is String else { return }
          said()
          held[id] = [:]; heldOrder.append(id)
        }
        for (k, v) in u where !(v is NSNull) { held[id]?[k] = v }
        if (u["status"] as? String ?? "pending") != "pending" { begin(id) }
      }
      finish(u)
    default: break
    }
  }
  private func said() {
    guard let agent, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { text = ""; return }
    agent.onLine?(agent, ["type": "said", "text": text])
    text = ""
  }
  /* the file it acts on named file_path, as Claude Code's tools name it */
  private func begin(_ id: String) {
    guard let agent, let u = held.removeValue(forKey: id) else { return }
    heldOrder.removeAll { $0 == id }
    begun.insert(id)
    var input = u["rawInput"] as? [String: Any] ?? [:]
    if input["file_path"] == nil {
      let path = ["path", "absolute_path", "filePath", "file"].lazy.compactMap { input[$0] as? String }.first
        ?? (u["locations"] as? [[String: Any]])?.first?["path"] as? String
      if let path { input["file_path"] = path }
    }
    let title = u["title"] as? String ?? ""
    if let tool = appTool(u["name"] as? String) {   /* named as Claude Code names it, so the card words it */
      agent.onLine?(agent, ["type": "step", "id": id, "tool": tool, "kind": "other", "input": short(input)])
      return
    }
    agent.onLine?(agent, ["type": "step", "id": id, "tool": title, "title": title, "kind": kind(u["kind"]), "input": short(input)])
  }
  /* Antigravity names them mcp_papers_list_marks, others mcp__papers__list_marks as Claude Code does */
  private func appTool(_ name: String?) -> String? {
    guard let name, let agent else { return nil }
    for server in agent.servers.keys {
      for prefix in ["mcp__\(server)__", "mcp_\(server)_"] where name.hasPrefix(prefix) { return "mcp__\(server)__" + name.dropFirst(prefix.count) }
    }
    return nil
  }
  private func beginHeld() { for id in heldOrder { begin(id) } }
  private func finish(_ u: [String: Any]) {
    guard let agent, let id = u["toolCallId"] as? String, begun.contains(id), !finished.contains(id) else { return }
    let status = u["status"] as? String
    guard status == "completed" || status == "failed" else { return }
    finished.insert(id)
    agent.onLine?(agent, ["type": "done", "id": id, "failed": status == "failed"])
  }
  private func ended(_ stop: String?, _ error: [String: Any]?) {
    guard let agent else { return }
    beginHeld()
    var end: [String: Any] = ["type": "end"]
    if let at = agent.asked { end["seconds"] = Date().timeIntervalSince(at) }
    if agent.interrupted { end["reason"] = "stopped" }
    else if agent.denied { end["reason"] = "denied" }
    else if let error {
      let words = why(error)
      end["reason"] = limit(words) ? "limit" : "failed"
      end["why"] = words
      signIn(error, &end)
    } else {
      switch stop {
      case "cancelled": end["reason"] = "stopped"
      case "max_tokens": end["reason"] = "failed"; end["why"] = "The reply reached its length limit."
      case "max_turn_requests": end["reason"] = "failed"; end["why"] = "The turn reached its limit of steps."
      case "refusal": end["reason"] = "failed"; end["why"] = "\(spec.name) declined to answer."
      default: end["reason"] = "done"
      }
    }
    agent.onTurnEnd?(agent, end)
  }
   // ---------- models and modes ----------

  private func configured(_ r: [String: Any]) {
    if let all = r["configOptions"] as? [[String: Any]] {
      configs = all.compactMap { o in
        guard (o["type"] as? String ?? "select") == "select", let id = o["id"] as? String else { return nil }
        let flat = (o["options"] as? [[String: Any]] ?? []).flatMap { g in g["options"] as? [[String: Any]] ?? [g] }
        return ["id": id, "name": o["name"] ?? id, "category": o["category"] ?? "", "current": o["currentValue"] ?? "",
                "values": flat.map { ["value": $0["value"] ?? "", "name": $0["name"] ?? $0["value"] ?? "", "description": $0["description"] ?? ""] }]
      }
      legacy = []
    } else {
      var list: [[String: Any]] = []
      if let m = r["models"] as? [String: Any], let all = m["availableModels"] as? [[String: Any]] {
        list.append(["id": "model", "name": "Model", "category": "model", "current": m["currentModelId"] ?? "",
                     "values": all.map { ["value": $0["modelId"] ?? "", "name": $0["name"] ?? $0["modelId"] ?? "", "description": $0["description"] ?? ""] }])
      }
      if let m = r["modes"] as? [String: Any], let all = m["availableModes"] as? [[String: Any]] {
        list.append(["id": "mode", "name": "Mode", "category": "mode", "current": m["currentModeId"] ?? "",
                     "values": all.map { ["value": $0["id"] ?? "", "name": $0["name"] ?? $0["id"] ?? "", "description": $0["description"] ?? ""] }])
      }
      guard !list.isEmpty else { return }
      configs = list; legacy = Set(list.compactMap { $0["id"] as? String })
    }
    configs = configs.map(main)
    reported(configs)
  }
  /* the models the agent names free left out, but the one in use: ACP gives a model its id and name alone, and OpenCode
     names its free tier so ("opencode/flint-v1.1-free", "Flint 40B Free"), a list that changes with its service */
  private func main(_ option: [String: Any]) -> [String: Any] {
    guard option["category"] as? String == "model", let values = option["values"] as? [[String: Any]] else { return option }
    let current = option["current"] as? String
    let kept = values.filter { v in
      let id = (v["value"] as? String ?? "").lowercased(), name = (v["name"] as? String ?? "").lowercased()
      return v["value"] as? String == current || !(id.hasSuffix("-free") || id.hasSuffix(":free") || name.hasSuffix(" free"))
    }
    var o = option
    o["values"] = kept
    return o
  }
  private func current(_ option: String, _ value: String) {
    configs = configs.map { o in var o = o; if o["id"] as? String == option { o["current"] = value }; return o }
    reported(configs)
  }
  override func apply(_ option: String, _ value: String) {
    guard let session = sessionID else { return }   /* applied once the session is open */
    if legacy.contains(option) {
      request(option == "mode" ? "session/set_mode" : "session/set_model", option == "mode" ? ["sessionId": session, "modeId": value] : ["sessionId": session, "modelId": value]) { _, _ in }
      current(option, value)
    } else {
      request("session/set_config_option", ["sessionId": session, "configId": option, "value": value]) { [weak self] result, _ in
        if let result, result["configOptions"] != nil { self?.configured(result) } else { self?.current(option, value) }
      }
    }
  }

  private func same(_ a: String, _ b: String) -> Bool {
    let letters = { (s: String) in s.lowercased().filter(\.isLetter) }
    return letters(a) == letters(b)
  }

  private func kind(_ k: Any?) -> String {
    let k = k as? String ?? ""
    switch k {
    case "read", "edit", "search", "execute", "fetch": return k
    case "delete", "move": return "edit"
    default: return "other"
    }
  }

   // ---------- requests from the agent ----------

  override func requested(_ method: String, _ id: Any, _ params: [String: Any]) {
    guard method == "session/request_permission", let agent, let call = params["toolCall"] as? [String: Any] else { fail(id); return }
    let asked = "acp-\(id)"
    if let step = call["toolCallId"] as? String, held[step] != nil {
      for (k, v) in call where !(v is NSNull) { held[step]?[k] = v }
      begin(step)
    }
    /* the app's own tools allowed unasked, as Claude Code is given them (--allowedTools mcp__<server>) */
    if appTool(call["name"] as? String) != nil, let option = (params["options"] as? [[String: Any]] ?? []).first(where: { $0["kind"] as? String == "allow_once" }) {
      respond(id, ["outcome": ["outcome": "selected", "optionId": option["optionId"] ?? ""]])
      return
    }
    permission = (id, asked, params["options"] as? [[String: Any]] ?? [])
    agent.onAsking?(agent, ["id": asked, "tool": call["title"] as? String ?? "", "kind": kind(call["kind"] ?? held[call["toolCallId"] as? String ?? ""]?["kind"]),
                            "input": call["rawInput"] as? [String: Any] ?? [:], "description": "", "tool_use_id": call["toolCallId"] as? String ?? ""])
  }
}
