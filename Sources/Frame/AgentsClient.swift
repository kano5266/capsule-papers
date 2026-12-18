import AppKit

@MainActor package final class AgentsClient {
  package static let shared = AgentsClient()
  /* this app, as the service's log names it */
  package let app = ProcessInfo.processInfo.processName
  private var fd: Int32 = -1
  private let io = DispatchQueue(label: "capsule.agents.client")
  private var shown: [String: Chat] = [:]

  private init() {}
  /* CAPSULE_AGENTS_DEBUG: a trial's look at what is sent and what comes, in ms since the app started */
  private let debugging = ProcessInfo.processInfo.environment["CAPSULE_AGENTS_DEBUG"] != nil
  private func debug(_ s: @autoclosure () -> String) {
    guard debugging else { return }
    let ms = Int((ProcessInfo.processInfo.systemUptime - Self.started) * 1000)
    FileHandle.standardError.write(Data("agents \(ms): \(s())\n".utf8))
  }
  private static let started = ProcessInfo.processInfo.systemUptime

   // ---------- what the Chats and the app ask ----------

  package func show(_ chat: Chat) {
    shown[chat.doc] = chat
    debug("open \(chat.doc), connected \(fd >= 0)")
    send(["op": "open", "doc": chat.doc, "folder": chat.folder.path, "setup": chat.setup])
  }
  package func hide(_ chat: Chat) {
    guard shown[chat.doc] === chat else { return }
    shown[chat.doc] = nil
    debug("close \(chat.doc)")
    send(["op": "close", "doc": chat.doc], connecting: false)
    letGoIfIdle()
  }
  package func ask(_ m: [String: Any]) { send(m) }
  package func newChat(_ chat: Chat) { send(["op": "new", "doc": chat.doc, "conversation": chat.conversation ?? ""]) }
  package func interrupt(_ chat: Chat) { send(["op": "interrupt", "doc": chat.doc]) }
  package func answer(_ m: [String: Any]) { send(m) }
  package func choose(_ chat: Chat, _ id: String) { send(["op": "choose", "doc": chat.doc, "conversation": id]) }
  /* sent only while its card is shown, so connected */
  package func seen(_ doc: String) { send(["op": "seen", "doc": doc]) }
  package func set(_ doc: String, _ option: String, _ value: String) { send(["op": "set", "doc": doc, "option": option, "value": value]) }
  package func agents() { send(["op": "agents"]) }
  package func signIn(_ agent: String) { send(["op": "signin", "agent": agent]) }
  package func reopen() {
    guard fd >= 0 else { return }
    for chat in shown.values { send(["op": "open", "doc": chat.doc, "folder": chat.folder.path, "setup": chat.setup]) }
  }

   // ---------- the connection ----------

  private func send(_ m: [String: Any], connecting: Bool = true) {
    if fd < 0 {
      if !connecting { guard let probe = AgentsSocket.connect() else { return }; close(probe) }   /* running: join it; else nothing to tell */
      guard open() else {
        for chat in shown.values { chat.received(["op": "failed", "doc": chat.doc, "why": "Chat needs Capsule Agents, which did not start."]) }
        return
      }
      if m["op"] as? String == "open" { return }   /* open() has just sent it */
    }
    if !AgentsSocket.write(fd, AgentsSocket.line(m)) { lost() }
  }
  private func open() -> Bool {
    let t0 = ProcessInfo.processInfo.systemUptime
    var c = AgentsSocket.connect()
    if c == nil, let pid = start() {
      debug("the service not running: started")
      var ended = false, status: Int32 = 0
      for _ in 0..<40 where c == nil && !ended { usleep(50_000); c = AgentsSocket.connect(); ended = waitpid(pid, &status, WNOHANG) == pid }
      if !ended { Thread.detachNewThread { var s: Int32 = 0; waitpid(pid, &s, 0) } }
    }
    debug("connected \(c != nil) in \(Int((ProcessInfo.processInfo.systemUptime - t0) * 1000)) ms, the main thread held")
    guard let c else { return false }
    fd = c
    let me = fd
    io.async { [weak self] in self?.read(me) }
    AgentsSocket.write(fd, AgentsSocket.line(["op": "hello", "app": app]))
    for chat in shown.values { AgentsSocket.write(fd, AgentsSocket.line(["op": "open", "doc": chat.doc, "folder": chat.folder.path, "setup": chat.setup])) }
    return true
  }
  /* the service watches this app and quits with it */
  private func start() -> pid_t? {
    let env = ProcessInfo.processInfo.environment
    guard let path = env["CAPSULE_AGENTS"] ?? Bundle.main.url(forAuxiliaryExecutable: "capsule-agents")?.path,
          FileManager.default.isExecutableFile(atPath: path) else { return nil }
    try? FileManager.default.createDirectory(at: AgentsSocket.folder, withIntermediateDirectories: true)
    let log = AgentsSocket.folder.appendingPathComponent("agents.log").path
    var attr = posix_spawnattr_t(nil as OpaquePointer?)
    posix_spawnattr_init(&attr)
    posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT))
    var files = posix_spawn_file_actions_t(nil as OpaquePointer?)
    posix_spawn_file_actions_init(&files)
    posix_spawn_file_actions_addopen(&files, 0, "/dev/null", O_RDONLY, 0)
    posix_spawn_file_actions_addopen(&files, 1, log, O_WRONLY | O_CREAT | O_APPEND, 0o644)
    posix_spawn_file_actions_adddup2(&files, 1, 2)
    var pid: pid_t = 0
    let argv: [UnsafeMutablePointer<CChar>?] = [strdup(path), strdup("serve"), nil]
    let ok = posix_spawn(&pid, path, &files, &attr, argv, environ) == 0
    argv.forEach { free($0) }
    posix_spawn_file_actions_destroy(&files); posix_spawnattr_destroy(&attr)
    return ok ? pid : nil
  }
  private nonisolated func read(_ fd: Int32) {
    var buffer = Data(), chunk = [UInt8](repeating: 0, count: 65536)
    while true {
      let n = Darwin.read(fd, &chunk, chunk.count)
      if n <= 0 { break }
      buffer.append(contentsOf: chunk[0..<n])
      while let nl = buffer.firstIndex(of: 0x0A) {
        let l = Data(buffer[buffer.startIndex..<nl])
        buffer.removeSubrange(buffer.startIndex...nl)
        if let m = try? JSONSerialization.jsonObject(with: l) as? [String: Any] {
          DispatchQueue.main.async { MainActor.assumeIsolated { AgentsClient.shared.received(m) } }
        }
      }
    }
    DispatchQueue.main.async { MainActor.assumeIsolated { AgentsClient.shared.ended(fd) } }
  }
  private func received(_ m: [String: Any]) {
    debug("came \(m["op"] ?? "?") \(m["doc"] ?? "") shown \(shown[m["doc"] as? String ?? ""] != nil)")
    if m["op"] as? String == "agents" || m["op"] as? String == "signedIn" {
      ChatAgents.shared.received(m)
      return
    }
    guard let doc = m["doc"] as? String, let chat = shown[doc] else { return }
    let t0 = ProcessInfo.processInfo.systemUptime
    chat.received(m)
    if debugging, m["op"] as? String == "history" {
      DispatchQueue.main.async { self.debug("history for \(doc) held the main thread \(Int((ProcessInfo.processInfo.systemUptime - t0) * 1000)) ms") }
    }
    if ProcessInfo.processInfo.environment["CAPSULE_AGENTS_DEBUG"] != nil {
      let last: String = { switch chat.turns.last?.parts.last { case .draft(let t)?: return "draft \(t.count)"; case .said(let t)?: return "said \(t.count)"; case .steps?: return "steps"; case nil: return "none" } }()
      FileHandle.standardError.write(Data("agents:   turns \(chat.turns.count), last part \(last), state \(chat.state)\n".utf8))
    }
  }
  private func reconnect() {
    guard fd < 0, !shown.isEmpty else { return }
    _ = open()
  }
  private func ended(_ which: Int32) {
    guard which == fd else { return }
    lost()
  }
  private func lost() {
    if fd >= 0 { close(fd); fd = -1 }
    for chat in shown.values where chat.state == .working { chat.received(["op": "failed", "doc": chat.doc, "why": "Capsule Agents stopped."]) }
    if !shown.isEmpty { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.reconnect() } }
  }
  /* closed while no Chat is shown, so the service may quit */
  private func letGoIfIdle() {
    guard shown.isEmpty, fd >= 0 else { return }
    let old = fd; fd = -1
    debug("no chat shown: the connection let go")
    shutdown(old, SHUT_RDWR); close(old)
  }
}
