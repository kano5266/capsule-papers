/* shared by capsule-agents and the app: a Unix socket in this account's Application Support, so only this account
   reaches it and no web page can */
import Foundation

enum AgentsSocket {
  /* the app's own, so no app shares another's: Bundle.main is the app for the service too, which runs from the app's
     Contents/MacOS */
  static let folder = ProcessInfo.processInfo.environment["CAPSULE_AGENTS_FOLDER"].map { URL(fileURLWithPath: $0) }
    ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("Capsule/agents/" + (Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName))
  static let path = folder.appendingPathComponent("agents.sock").path
  /* posted by the service when a reply becomes unseen or seen, its folder the object; agents.json says which */
  static let unread = Notification.Name("local.capsule.agents.unread")
  static let records = folder.appendingPathComponent("agents.json")

  static func address(_ path: String) -> sockaddr_un {
    var a = sockaddr_un()
    a.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutableBytes(of: &a.sun_path) { raw in
      let b = Array(path.utf8.prefix(raw.count - 1))
      raw.copyBytes(from: b); raw[b.count] = 0
    }
    return a
  }
  /* nil when none answers */
  static func connect(_ path: String = path) -> Int32? {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return nil }
    var a = address(path)
    let ok = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
    if ok != 0 { close(fd); return nil }
    var one: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
    return fd
  }
  /* a path as Claude Code sees it: /private/var, never /var, which Foundation's resolvingSymlinksInPath turns it back into */
  static func real(_ path: String) -> String {
    guard let r = realpath(path, nil) else { return path }
    defer { free(r) }
    return String(cString: r)
  }
  static func line(_ v: [String: Any]) -> Data {
    var d = (try? JSONSerialization.data(withJSONObject: v, options: [.withoutEscapingSlashes])) ?? Data("{}".utf8)
    d.append(0x0A); return d
  }
  @discardableResult static func write(_ fd: Int32, _ d: Data) -> Bool {
    d.withUnsafeBytes { raw in
      var off = 0
      while off < raw.count {
        let n = Darwin.write(fd, raw.baseAddress! + off, raw.count - off)
        if n <= 0 { if n < 0, errno == EINTR { continue }; return false }
        off += n
      }
      return true
    }
  }
}
