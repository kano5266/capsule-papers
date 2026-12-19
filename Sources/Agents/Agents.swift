/* the agents capsule-agents knows, the person's own as the login shell finds them or a desktop app carries them; each
   one's own sign-in started in the browser, never in a terminal where the agent offers another way */
import Foundation
import CoreServices

let agentIDs = ["claude", "codex"] + acpAgents.map(\.id)
/* each agent's maker's page on installing it, for an agent not installed */
let agentInstallPages = [
  "claude": "https://code.claude.com/docs/en/quickstart", "codex": "https://developers.openai.com/codex/cli",
  "gemini": "https://geminicli.com/docs/get-started/installation/", "antigravity": "https://antigravity.google/docs/cli/install",
  "opencode": "https://opencode.ai/docs/", "qwen": "https://qwenlm.github.io/qwen-code-docs/en/users/quickstart/",
]

/* what the app lets its agent do, from the tools it gives Claude Code ("default" is all of them) */
private func tools(_ setup: [String: Any]) -> [String] {
  (setup["tools"] as? String ?? "Read,Grep,Glob").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
}
func mayWrite(_ setup: [String: Any]) -> Bool { tools(setup).contains { ["default", "Edit", "Write", "MultiEdit", "Bash"].contains($0) } }
func mayShell(_ setup: [String: Any]) -> Bool { tools(setup).contains { ["default", "Bash"].contains($0) } }

/* links resolved, as the kernel sees the path: Foundation's resolvingSymlinksInPath drops /private from /private/var */
func real(_ path: String) -> String {
  guard let r = realpath(path, nil) else { return path }
  defer { free(r) }
  return String(cString: r)
}

/* a path pattern of Claude Code's permission rules, Read(...) and Edit(...): "//" an absolute path, "**" any folders, a
   pattern with no "/" any file so named, else relative to the folder */
struct Rule {
  let tool: String
  let pattern: String
  init?(_ rule: String) {
    guard let open = rule.firstIndex(of: "("), rule.hasSuffix(")") else { return nil }
    tool = String(rule[..<open])
    pattern = String(rule[rule.index(after: open)..<rule.index(before: rule.endIndex)])
  }
  /* the pattern as a path under folder, "**" kept */
  func path(in folder: String) -> String {
    if pattern.hasPrefix("//") { return String(pattern.dropFirst()) }
    return pattern.contains("/") ? folder + "/" + pattern : folder + "/**/" + pattern
  }
  func matches(_ path: String, in folder: String) -> Bool {
    let full = self.path(in: folder)
    guard let deep = full.range(of: "/**/") else { return fnmatch(full, path, FNM_PATHNAME) == 0 }
    let base = String(full[..<deep.lowerBound]), name = String(full[deep.upperBound...])
    return path.hasPrefix(base + "/") && fnmatch(name, (path as NSString).lastPathComponent, 0) == 0
  }
}
func agentProgram(_ id: String) -> String? { agentFound(id)?.path }
/* the terminal's install first, then a desktop app's copy; app: that app's name. CAPSULE_AGENTS_<ID>: a check's
   stand-in, empty for none */
func agentFound(_ id: String) -> (path: String, app: String?)? {
  let env = ProcessInfo.processInfo.environment
  if let p = env["CAPSULE_AGENTS_" + id.uppercased()] { return p.isEmpty ? nil : (p, nil) }
  let home = FileManager.default.homeDirectoryForCurrentUser.path
  let terminal: String?
  switch id {
  case "claude": terminal = program("claude", also: [home + "/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude", home + "/.claude/local/claude"])
  case "codex": terminal = program("codex")
  default: terminal = acpAgents.first { $0.id == id }.flatMap { program($0.program) }
  }
  if let terminal { return (terminal, nil) }
  switch id {
  case "claude": return claudeAppCopy().map { ($0, "Claude") }
  case "codex": return appCopy("com.openai.codex", codexEntry)
  case "antigravity": return appCopy("com.google.GeminiMacOS") { app in app.appendingPathComponent("Contents/Helpers/agy").path }
  default: return nil
  }
}

// ---------- the copies the desktop apps carry, each private to its app and changed by its updates ----------

/* CAPSULE_AGENTS_APPS, for a check: a folder standing in for the Mac, its Library and its Applications */
private let appsRoot = ProcessInfo.processInfo.environment["CAPSULE_AGENTS_APPS"].map { URL(fileURLWithPath: $0) }

/* Claude.app downloads Claude Code into claude-code/<version>/<id>/, marking one whole with.verified beside it; a
   download under way is a.partial file in the version's folder */
private func claudeAppCopy() -> String? {
  let fm = FileManager.default
  let root = (appsRoot ?? fm.homeDirectoryForCurrentUser).appendingPathComponent("Library/Application Support/Claude/claude-code")
  let versions = (try? fm.contentsOfDirectory(atPath: root.path)) ?? []
  for v in versions.sorted(by: { $0.compare($1, options: .numeric) == .orderedDescending }) {
    let folder = root.appendingPathComponent(v)
    for id in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] {
      let copy = folder.appendingPathComponent(id), path = copy.appendingPathComponent("claude.app/Contents/MacOS/claude").path
      if fm.fileExists(atPath: copy.appendingPathComponent(".verified").path), fm.isExecutableFile(atPath: path) { return path }
    }
  }
  return nil
}
/* the ChatGPT app, once the Codex app and still its bundle id, carries Codex in codex-cli/, its program the entrypoint
   its codex-package.json names */
private func codexEntry(_ app: URL) -> String? {
  let cli = app.appendingPathComponent("Contents/Resources/codex-cli")
  guard let d = FileManager.default.contents(atPath: cli.appendingPathComponent("codex-package.json").path),
        let manifest = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
        let entry = manifest["entrypoint"] as? String else { return nil }
  return cli.appendingPathComponent(entry).standardizedFileURL.path
}
/* the first app with this bundle id whose program is there, with the app's name; the Gemini app runs its agy from
   Contents/Helpers, as its own log says ("Found bundled agy helper") */
private func appCopy(_ bundleID: String, _ program: (URL) -> String?) -> (path: String, app: String?)? {
  let apps: [URL]
  if let appsRoot {
    let folder = appsRoot.appendingPathComponent("Applications")
    apps = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
      .filter { info($0)?["CFBundleIdentifier"] as? String == bundleID }
  } else {
    let found = LSCopyApplicationURLsForBundleIdentifier(bundleID as CFString, nil)?.takeRetainedValue() as? [URL] ?? []
    apps = found.filter { $0.path.hasPrefix("/Applications/") } + found.filter { !$0.path.hasPrefix("/Applications/") }
  }
  for app in apps {
    guard let path = program(app), FileManager.default.isExecutableFile(atPath: path) else { continue }
    let i = info(app)
    return (path, i?["CFBundleDisplayName"] as? String ?? i?["CFBundleName"] as? String ?? app.deletingPathExtension().lastPathComponent)
  }
  return nil
}
private func info(_ app: URL) -> [String: Any]? {
  NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) as? [String: Any]
}

/* the environment the person's terminal gives an agent, from an interactive login shell: an app opened from the Dock
   has launchd's alone, without what the person's shell files set up (PATH to an npm install's node or Homebrew's
   poppler, which Claude Code reads a PDF with; ANTHROPIC_API_KEY; ANTHROPIC_BASE_URL to a local model), and keys are
   often exported in.zshrc, which a login shell alone does not read. A non-interactive login shell where that one gives
   nothing (a.zshrc that starts tmux), else the service's own. */
let agentEnvironment: [String: String] = {
  var env = ProcessInfo.processInfo.environment
  guard let shell = shellEnvironment(env["SHELL"] ?? "/bin/zsh", "-ilc") ?? shellEnvironment(env["SHELL"] ?? "/bin/zsh", "-lc") else {
    say("the login shell gave no environment: the service's own used")
    return env
  }
  for (k, v) in shell where !["PWD", "OLDPWD", "SHLVL", "_"].contains(k) { env[k] = v }
  return env
}()
/* read between markers, so what the shell files print is left out, and given up after 10 s, since a program they start
   can keep the pipe open after the shell ends */
private func shellEnvironment(_ shell: String, _ flags: String) -> [String: String]? {
  let sh = Process(), out = Pipe(), mark = Data("<<capsule-env>>".utf8)
  sh.executableURL = URL(fileURLWithPath: shell)
  sh.arguments = [flags, "printf %s '<<capsule-env>>'; /usr/bin/env -0; printf %s '<<capsule-env>>'"]
  sh.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
  sh.standardInput = FileHandle.nullDevice; sh.standardOutput = out; sh.standardError = FileHandle.nullDevice
  let lock = NSLock(), done = DispatchSemaphore(value: 0)
  var data = Data(), over = false
  out.fileHandleForReading.readabilityHandler = { h in
    let d = h.availableData
    lock.lock(); defer { lock.unlock() }
    guard !over else { return }
    data.append(d)
    if d.isEmpty || data.split(separator: mark, omittingEmptySubsequences: false).count >= 3 { over = true; done.signal() }
  }
  guard (try? sh.run()) != nil else { return nil }
  _ = done.wait(timeout: .now() + 10)
  out.fileHandleForReading.readabilityHandler = nil
  if sh.isRunning { sh.terminate() }
  lock.lock(); let got = data; lock.unlock()
  let parts = got.split(separator: mark, omittingEmptySubsequences: false)
  guard parts.count >= 3 else { return nil }
  var env: [String: String] = [:]
  for pair in parts[1].split(separator: 0) {
    let s = String(decoding: pair, as: UTF8.self)
    if let eq = s.firstIndex(of: "=") { env[String(s[..<eq])] = String(s[s.index(after: eq)...]) }
  }
  return env
}
// ---------- what was last seen of each agent ----------

/* agents-known.json beside the socket: {"options": {agent: [option]}, "signedIn": {agent: bool}} */
let knownURL = capsule.appendingPathComponent("agents-known.json")
private var known: [String: Any] = (try? JSONSerialization.jsonObject(with: Data(contentsOf: knownURL)) as? [String: Any]) ?? [:]
private let knownLock = NSLock()
private func change(_ key: String, _ agent: String, _ value: Any) {
  knownLock.lock(); defer { knownLock.unlock() }
  var part = known[key] as? [String: Any] ?? [:]
  if let was = part[agent] as? NSObject, let now = value as? NSObject, was.isEqual(now) { return }
  part[agent] = value
  known[key] = part
  if let d = try? JSONSerialization.data(withJSONObject: known, options: [.sortedKeys]) { try? d.write(to: knownURL, options: .atomic) }
}
func remember(options: [[String: Any]], of agent: String) { if !options.isEmpty { change("options", agent, options) } }
func remember(signedIn: Bool, of agent: String) { change("signedIn", agent, signedIn) }
func knownOptions(_ agent: String) -> [[String: Any]] {
  knownLock.lock(); defer { knownLock.unlock() }
  return (known["options"] as? [String: Any])?[agent] as? [[String: Any]] ?? []
}
private func knownSignedIn(_ agent: String) -> Bool? {
  knownLock.lock(); defer { knownLock.unlock() }
  return (known["signedIn"] as? [String: Any])?[agent] as? Bool
}

/* signedIn: the agent's last answer, false once a turn ended needing a sign-in, true once one was answered or a sign-in
   finished; never asked of the agent, which signs in by its own means too (an API key, a local model) */
func agentList() -> [[String: Any]] {
  agentIDs.map { id in
    var e: [String: Any] = ["id": id, "name": agentName(id), "options": knownOptions(id)]
    guard let found = agentFound(id) else { e["installed"] = false; e["install"] = agentInstallPages[id]; return e }
    e["installed"] = true
    if let app = found.app { e["app"] = app }
    if let signed = knownSignedIn(id) { e["signedIn"] = signed }
    return e
  }
}

func runQuiet(_ path: String, _ args: [String], seconds: TimeInterval = 20) -> (Int32, String) {
  let p = Process(), out = Pipe()
  p.executableURL = URL(fileURLWithPath: path); p.arguments = args
  p.environment = agentEnvironment
  p.standardOutput = out; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
  guard (try? p.run()) != nil else { return (-1, "") }
  let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
  DispatchQueue.global().asyncAfter(deadline: .now() + seconds, execute: killer)
  let data = out.fileHandleForReading.readDataToEndOfFile()
  p.waitUntilExit(); killer.cancel()
  return (p.terminationStatus, String(decoding: data, as: UTF8.self))
}
/* CAPSULE_AGENTS_OPEN for a check */
func openLink(_ url: String) {
  _ = runQuiet(ProcessInfo.processInfo.environment["CAPSULE_AGENTS_OPEN"] ?? "/usr/bin/open", [url], seconds: 10)
}

// ---------- signing in ----------

func signIn(_ id: String) -> (Bool, String?) {
  guard let path = agentProgram(id) else { return (false, "\(agentName(id)) is not installed.") }
  let result: (Bool, String?)
  switch id {
  case "claude":
    let (code, _) = runQuiet(path, ["auth", "login"], seconds: 600)
    result = code == 0 ? (true, nil) : (false, "Claude Code's sign-in did not finish.")
  case "codex":
    result = rpcSignIn(path, ["app-server"], header: false) { s in
      s.request("initialize", ["clientInfo": ["name": "capsule", "title": "Capsule", "version": "1"], "capabilities": ["experimentalApi": false, "requestAttestation": false]])
      s.notify("initialized", [:])
      guard let r = s.request("account/login/start", ["type": "chatgpt"]), let url = r["authUrl"] as? String else { return (false, "Codex gave no sign-in link.") }
      openLink(url)
      let done = s.wait { $0["method"] as? String == "account/login/completed" }
      let p = done?["params"] as? [String: Any]
      return p?["success"] as? Bool == true ? (true, nil) : (false, p?["error"] as? String ?? "Codex's sign-in did not finish.")
    }
  default:
    guard let spec = acpAgents.first(where: { $0.id == id }) else { return (false, nil) }
    result = rpcSignIn(path, spec.args, header: true) { s in
      let r = s.request("initialize", ["protocolVersion": 1, "clientCapabilities": ["fs": ["readTextFile": false, "writeTextFile": false], "terminal": false],
                                       "clientInfo": ["name": "capsule", "title": "Capsule", "version": "1"]])
      let methods = r?["authMethods"] as? [[String: Any]] ?? []
      guard let method = methods.first(where: { ($0["type"] as? String ?? "agent") == "agent" }), let methodID = method["id"] as? String else {
        return (false, methods.first?["description"] as? String ?? "\(spec.name) offers no sign-in of its own.")
      }
      var error: [String: Any]?
      if s.request("authenticate", ["methodId": methodID], error: &error) != nil { return (true, nil) }
      return (false, (error?["message"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? method["description"] as? String ?? "\(spec.name)'s sign-in did not finish.")
    }
  }
  if result.0 { remember(signedIn: true, of: id) }
  say("\(id): sign-in \(result.0 ? "done" : "not done: \(result.1 ?? "")")")
  return result
}

/* a request answered before the next is sent */
final class RPCSession {
  private let p = Process()
  private var input: FileHandle?
  private var lines: [[String: Any]] = []
  private var buffer = Data()
  private let lock = NSCondition()
  private var next = 0
  private let header: Bool
  init?(_ path: String, _ args: [String], header: Bool) {
    self.header = header
    let inp = Pipe(), out = Pipe()
    p.executableURL = URL(fileURLWithPath: path); p.arguments = args
    p.currentDirectoryURL = FileManager.default.temporaryDirectory
    p.environment = agentEnvironment
    p.standardInput = inp; p.standardOutput = out; p.standardError = FileHandle.nullDevice
    out.fileHandleForReading.readabilityHandler = { [weak self] h in
      guard let self else { return }
      let d = h.availableData
      self.lock.lock()
      self.buffer.append(d)
      while let nl = self.buffer.firstIndex(of: 0x0A) {
        if let m = try? JSONSerialization.jsonObject(with: self.buffer[self.buffer.startIndex..<nl]) as? [String: Any] { self.lines.append(m) }
        self.buffer.removeSubrange(self.buffer.startIndex...nl)
      }
      if d.isEmpty { self.lines.append(["ended": true]) }
      self.lock.broadcast(); self.lock.unlock()
    }
    guard (try? p.run()) != nil else { return nil }
    input = inp.fileHandleForWriting
  }
  func end() { try? input?.close(); if p.isRunning { p.terminate() } }
  private func send(_ m: [String: Any]) { var m = m; if header { m["jsonrpc"] = "2.0" }; input?.write(AgentsSocket.line(m)) }
  func notify(_ method: String, _ params: [String: Any]) { send(["method": method, "params": params]) }
  @discardableResult func request(_ method: String, _ params: [String: Any]) -> [String: Any]? { var e: [String: Any]?; return request(method, params, error: &e) }
  /* its answer's result; nil, with its error, when it failed or none came */
  func request(_ method: String, _ params: [String: Any], error: inout [String: Any]?) -> [String: Any]? {
    next += 1
    let id = next
    send(["id": id, "method": method, "params": params])
    guard let m = wait({ ($0["id"] as? NSNumber)?.intValue == id && $0["method"] == nil }) else { return nil }
    error = m["error"] as? [String: Any]
    return error == nil ? (m["result"] as? [String: Any] ?? [:]) : nil
  }
  func wait(_ matches: ([String: Any]) -> Bool) -> [String: Any]? {
    let until = Date().addingTimeInterval(600)
    lock.lock(); defer { lock.unlock() }
    while true {
      while !lines.isEmpty {
        let m = lines.removeFirst()
        if m["ended"] != nil { return nil }
        if matches(m) { return m }
        if let id = m["id"], m["method"] != nil { lock.unlock(); send(["id": id, "error": ["code": -32601, "message": "Method not found"]]); lock.lock() }
      }
      if !lock.wait(until: until) { return nil }
    }
  }
}
private func rpcSignIn(_ path: String, _ args: [String], header: Bool, _ body: (RPCSession) -> (Bool, String?)) -> (Bool, String?) {
  guard let s = RPCSession(path, args, header: header) else { return (false, "It could not start.") }
  defer { s.end() }
  return body(s)
}

// ---------- the apps' tools for an agent that takes MCP servers on its standard input and output alone ----------

let selfPath = Bundle.main.executablePath ?? CommandLine.arguments[0]

/* a notification's 202 answers nothing; the app's server answers each request at once as JSON (ToolServer.swift, no
   stream of its own). One gone answers an error, so the agent's call fails rather than waits */
func mcpBridge(_ address: String) -> Never {
  guard let url = URL(string: address) else { exit(2) }
  let session = URLSession(configuration: .ephemeral)
  while let line = readLine(strippingNewline: true) {
    guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
    var req = URLRequest(url: url, timeoutInterval: 600)
    req.httpMethod = "POST"
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
    req.httpBody = Data(line.utf8)
    let done = DispatchSemaphore(value: 0)
    var answer: Data?, status = 0
    session.dataTask(with: req) { d, r, _ in answer = d; status = (r as? HTTPURLResponse)?.statusCode ?? 0; done.signal() }.resume()
    done.wait()
    if status == 202 { continue }
    if status == 200, let answer, !answer.isEmpty, let m = try? JSONSerialization.jsonObject(with: answer), let one = try? JSONSerialization.data(withJSONObject: m) {
      FileHandle.standardOutput.write(one + Data("\n".utf8))
    } else if let m = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any], let id = m["id"] {
      let error: [String: Any] = ["jsonrpc": "2.0", "id": id, "error": ["code": -32603, "message": "The app's tools did not answer (\(status))."]]
      if let one = try? JSONSerialization.data(withJSONObject: error) { FileHandle.standardOutput.write(one + Data("\n".utf8)) }
    }
  }
  exit(0)
}

// ---------- a question's pictures ----------

/* a picture file as an agent takes it inline: its type and its bytes in base64; nil when it cannot be read */
func inlined(_ path: String) -> (mime: String, data: String)? {
  guard let d = FileManager.default.contents(atPath: path) else { return nil }
  let ext = (path as NSString).pathExtension.lowercased()
  return (ext == "pdf" ? "application/pdf" : ext == "jpg" || ext == "jpeg" ? "image/jpeg" : "image/png", d.base64EncodedString())
}
/* a PDF going with a question (dropped in the field), read by an agent as a document, not as a picture */
func isDocument(_ path: String) -> Bool { (path as NSString).pathExtension.lowercased() == "pdf" }
