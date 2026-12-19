/* Claude Code in its structured mode (claude -p, JSON lines in and out); --resume finds a session by its id even after
   its folder moved. Spoken to directly: the ACP bridge (claude-agent-acp) runs this same mode through the Agent SDK,
   and would be one more program to install. */
import Foundation

/* CAPSULE_AGENTS_PROJECTS for a check, with records of its own */
let projects = ProcessInfo.processInfo.environment["CAPSULE_AGENTS_PROJECTS"].map { URL(fileURLWithPath: $0) }
  ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects")

/* whether it can be resumed */
func transcript(_ session: String) -> URL? {
  for p in (try? FileManager.default.contentsOfDirectory(at: projects, includingPropertiesForKeys: nil)) ?? [] {
    let f = p.appendingPathComponent(session + ".jsonl")
    if FileManager.default.fileExists(atPath: f.path) { return f }
  }
  return nil
}

final class ClaudeLink: Link {
  private var interrupts = 0
  private var fresh = false   /* a session begun anew: handed the whole conversation */
  private var unsigned = false   /* this turn refused for want of a sign-in */

  init(agent: Agent) { super.init(agent: agent, id: "claude", name: "Claude Code") }

  override func start() -> String? {
    guard let agent, let conversation = records[agent.doc]?.conversation, let claude = agentProgram(id) else { return "Chat needs Claude Code. Install it, then ask again." }
    let setup = agent.setup, servers = agent.servers, choices = agent.choices(id)
    var known = session(conversation, of: id) ?? ""
    let resume = !known.isEmpty && transcript(known) != nil
    fresh = !resume
    if !resume {
      known = UUID().uuidString.lowercased()
      record(conversation, ["type": "session", "at": now(), "agent": id, "session": known])
    }
    /* --include-partial-messages: the reply in pieces as it is written (stream_event, text_delta) */
    var args = ["-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose", "--include-partial-messages",
                "--tools", setup["tools"] as? String ?? "Read,Grep,Glob", "--permission-mode", choices["mode"] ?? setup["mode"] as? String ?? "acceptEdits",
                "--permission-prompt-tool", "stdio"]   /* what would prompt asked on its output (control_request can_use_tool), as the Agent SDK has it */
    if let denied = setup["denied"] as? [String], !denied.isEmpty { args += ["--disallowedTools"] + denied }
    if let standing = setup["standing"] as? String, !standing.isEmpty { args += ["--append-system-prompt", standing] }
    let allowed = (setup["readable"] as? [String] ?? []).map { "Read(/" + $0 + "/**)" } + servers.keys.sorted().map { "mcp__" + $0 }
    if !allowed.isEmpty { args += ["--allowedTools"] + allowed }
    let config = ["mcpServers": servers.mapValues { ["type": "http", "url": $0] }]
    if let d = try? JSONSerialization.data(withJSONObject: config, options: [.sortedKeys, .withoutEscapingSlashes]), let json = String(data: d, encoding: .utf8) {
      args += ["--mcp-config", json, "--strict-mcp-config"]   /* the apps' tools alone, none of the person's own servers */
    }
    if let model = choices["model"], model != "default" { args += ["--model", model] }
    if let effort = choices["effort"] { args += ["--effort", effort] }
    args += resume ? ["--resume", known] : ["--session-id", known]
    guard run(claude, args, in: agent.folder) else { return "Claude Code could not start." }
    send(["type": "control_request", "request_id": "capsule-initialize", "request": ["subtype": "initialize"]])   /* its models and mode, for the card */
    say("\(agent.doc): started \(claude) (\(resume ? "resumed" : "new") \(known.prefix(8)) of \(conversation.prefix(8)), tools \(servers.keys.sorted()))")
    return nil
  }
  /* pictures as image blocks and PDFs as document blocks before the words, as the Messages API takes them */
  override func ask(_ words: String, missed: Missed, images: [String]) {
    let text = missed.before(words, fresh: fresh)
    fresh = false
    let blocks: [[String: Any]] = images.compactMap { p in
      guard let f = inlined(p) else { return nil }
      return isDocument(p) ? ["type": "document", "source": ["type": "base64", "media_type": f.mime, "data": f.data], "title": (p as NSString).lastPathComponent]
        : ["type": "image", "source": ["type": "base64", "media_type": f.mime, "data": f.data]]
    }
    let content: Any = blocks.isEmpty ? text : blocks + [["type": "text", "text": text]]
    send(["type": "user", "message": ["role": "user", "content": content]])
  }
  /* read on its input, closing the turn with its result, as the Agent SDK's interrupt does */
  override func interrupt() {
    interrupts += 1
    send(["type": "control_request", "request_id": "interrupt-\(interrupts)", "request": ["subtype": "interrupt"]])
  }
  /* as the Agent SDK's setModel and setPermissionMode send them */
  override func apply(_ option: String, _ value: String) {
    interrupts += 1
    switch option {
    case "model": send(["type": "control_request", "request_id": "set-\(interrupts)", "request": ["subtype": "set_model", "model": value]])
    case "mode": send(["type": "control_request", "request_id": "set-\(interrupts)", "request": ["subtype": "set_permission_mode", "mode": value]])
    case "effort": send(["type": "control_request", "request_id": "set-\(interrupts)", "request": ["subtype": "apply_flag_settings", "settings": ["effortLevel": value]]])
    default: return
    }
    options = options.map { o in var o = o; if o["id"] as? String == option { o["current"] = value }; return o }
    if option == "model" { efforts(of: value, current: agent?.choices(id)["effort"]); modes(of: value) }
    reported(options)
    if option == "model" { askEffort() }
  }
  /* the effort in force when none is chosen: the person's own setting for the model */
  private func askEffort() {
    guard agent?.choices(id)["effort"] == nil, options.contains(where: { $0["id"] as? String == "effort" }) else { return }
    send(["type": "control_request", "request_id": "capsule-settings", "request": ["subtype": "get_settings"]])
  }
  private var options: [[String: Any]] = []
  private var models: [[String: Any]] = []
  /* the model's effort levels that a running Claude Code takes: its flag settings' effortLevel has no "max"
     (session-only, given at the start) and drops a level it does not know without a word */
  private func efforts(of model: String, current: String?) {
    let i = options.firstIndex { $0["id"] as? String == "effort" }
    if let i { options.remove(at: i) }
    let levels = (models.first { $0["value"] as? String == model }?["supportedEffortLevels"] as? [String] ?? []).filter { ["low", "medium", "high", "xhigh"].contains($0) }
    guard !levels.isEmpty else { return }
    let o: [String: Any] = ["id": "effort", "name": "Effort", "category": "thought_level", "current": current.flatMap { levels.contains($0) ? $0 : nil } ?? "",
                            "values": levels.map { ["value": $0, "name": $0] }]
    options.insert(o, at: min(i ?? 1, options.count))
  }
  /* models not marked overflow: those its own /model shows first */
  private func initialized(_ r: [String: Any]) {
    guard let agent else { return }
    models = (r["models"] as? [[String: Any]] ?? []).filter { $0["overflow"] as? Bool != true }
    var list: [[String: Any]] = []
    let model = agent.choices(id)["model"] ?? "default"
    if !models.isEmpty {
      list.append(["id": "model", "name": "Model", "category": "model", "current": model,
                   "values": models.map { ["value": $0["value"] ?? "", "name": $0["displayName"] ?? $0["value"] ?? "", "description": $0["description"] ?? ""] }])
    }
    /* none for an app that lets its agent change nothing (Proof): every mode would only read */
    if mayWrite(agent.setup) {
      list.append(["id": "mode", "name": "Mode", "category": "mode", "current": r["current_permission_mode"] ?? agent.choices(id)["mode"] ?? "acceptEdits"])
    }
    options = list
    modes(of: model)
    efforts(of: model, current: agent.choices(id)["effort"])
    reported(options)
    askEffort()
  }
  /* auto only for a model that reports it can run it: Claude Code moves a session in auto to default on a model that can't */
  private func modes(of model: String) {
    guard let i = options.firstIndex(where: { $0["id"] as? String == "mode" }) else { return }
    let auto = models.first { $0["value"] as? String == model }?["supportsAutoMode"] as? Bool == true
    options[i]["values"] = [["value": "default", "name": "Ask before edits"], ["value": "acceptEdits", "name": "Accept edits"]]
      + (auto ? [["value": "auto", "name": "Auto"]] : []) + [["value": "plan", "name": "Plan"]]
    if !auto, options[i]["current"] as? String == "auto" { options[i]["current"] = "default" }
  }
  private func settled(_ r: [String: Any]) {
    guard let effort = (r["applied"] as? [String: Any])?["effort"] as? String,
          let i = options.firstIndex(where: { $0["id"] as? String == "effort" }),
          (options[i]["values"] as? [[String: Any]] ?? []).contains(where: { $0["value"] as? String == effort }) else { return }
    options[i]["current"] = effort
    reported(options)
  }
  /* denied: the SDK's interrupt with it, ending the turn */
  override func answer(allow: Bool, input: [String: Any]?, why: String, asked: [String: Any]) {
    guard let id = asked["id"] as? String else { return }
    let response: [String: Any] = allow ? ["behavior": "allow", "updatedInput": input ?? asked["input"] ?? [:]] : ["behavior": "deny", "message": why, "interrupt": true]
    send(["type": "control_response", "response": ["subtype": "success", "request_id": id, "response": response]])
  }
  override func received(_ e: [String: Any]) {
    guard let agent else { return }
    switch e["type"] as? String {
    case "control_request":   /* a tool waiting for the person */
      guard let r = e["request"] as? [String: Any], r["subtype"] as? String == "can_use_tool", let id = e["request_id"] as? String else { return }
      agent.onAsking?(agent, ["id": id, "tool": r["tool_name"] ?? "", "input": r["input"] ?? [:], "description": r["description"] ?? "", "tool_use_id": r["tool_use_id"] ?? ""])
    case "control_cancel_request":   /* that request given up, the turn interrupted */
      if let id = e["request_id"] as? String { agent.onWithdrawn?(agent, id) }
    case "control_response":
      guard let r = e["response"] as? [String: Any] else { return }
      switch r["request_id"] as? String {
      case "capsule-initialize": initialized(r["response"] as? [String: Any] ?? [:])
      case "capsule-settings": settled(r["response"] as? [String: Any] ?? [:])
      default: break
      }
    case "stream_event":   /* a reply being written, piece by piece: to the cards alone */
      if let ev = e["event"] as? [String: Any], let d = ev["delta"] as? [String: Any], d["type"] as? String == "text_delta", let text = d["text"] as? String {
        agent.onPiece?(agent, text)
      }
    case "result": agent.onTurnEnd?(agent, end(e, agent)); unsigned = false
    /* not signed in: its words ("Not logged in · Please run /login") go as the turn's end, not as a reply */
    case "assistant" where e["error"] as? String == "authentication_failed": unsigned = true
    default: for l in lines(e) { agent.onLine?(agent, l) }
    }
  }

  private func lines(_ e: [String: Any]) -> [[String: Any]] {
    switch e["type"] as? String {
    case "assistant":
      return ((e["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []).compactMap { c in
        switch c["type"] as? String {
        case "text":
          guard let t = c["text"] as? String, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
          return ["type": "said", "text": t]
        case "tool_use":
          let tool = c["name"] as? String ?? ""
          return ["type": "step", "id": c["id"] ?? "", "tool": tool, "kind": kind(tool), "input": short(c["input"] as? [String: Any] ?? [:])]
        default: return nil
        }
      }
    case "user":
      /* an edit's lines in the file after it, from the patch the live stream gives with its result */
      let patch = (e["tool_use_result"] as? [String: Any])?["structuredPatch"] as? [[String: Any]]
      let edited: [Int]? = {
        guard let first = patch?.first, let last = patch?.last, let a = first["newStart"] as? Int, let b = last["newStart"] as? Int, let c = last["newLines"] as? Int else { return nil }
        return [a, max(a, b + c - 1)]
      }()
      return ((e["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []).compactMap { c in
        guard c["type"] as? String == "tool_result" else { return nil }
        var l: [String: Any] = ["type": "done", "id": c["tool_use_id"] ?? "", "failed": c["is_error"] as? Bool ?? false]
        if let edited { l["lines"] = edited }
        return l
      }
    default: return []
    }
  }
  private func end(_ e: [String: Any], _ agent: Agent) -> [String: Any] {
    var end: [String: Any] = ["type": "end"]
    if let ms = e["duration_ms"] as? Double { end["seconds"] = ms / 1000 } else if let at = agent.asked { end["seconds"] = Date().timeIntervalSince(at) }
    let words = (e["result"] as? String).flatMap { $0.isEmpty ? nil : $0 }
    if agent.interrupted { end["reason"] = "stopped" }
    else if agent.denied { end["reason"] = "denied" }
    else if e["is_error"] as? Bool == true {
      end["reason"] = words.map(limit) ?? false ? "limit" : "failed"
      end["why"] = words ?? "The turn failed."
      if unsigned { end["signin"] = true }
    } else { end["reason"] = "done" }
    return end
  }
  /* as ACP names kinds */
  private func kind(_ tool: String) -> String {
    switch tool {
    case "Read", "NotebookRead": return "read"
    case "Edit", "MultiEdit", "Write", "NotebookEdit": return "edit"
    case "Grep", "Glob", "WebSearch": return "search"
    case "Bash": return "execute"
    case "WebFetch": return "fetch"
    default: return "other"
    }
  }
}

/* the fields a step is shown and found by */
func short(_ input: [String: Any]) -> [String: Any] {
  let keep = ["file_path", "command", "description", "quote", "text", "query", "pattern", "paper", "page", "pages", "value", "kind", "colour"]
  var out: [String: Any] = [:]
  for (k, v) in input where keep.contains(k) { out[k] = (v as? String).map { String($0.prefix(400)) } ?? v }
  return out
}
