/* an MCP server on this Mac alone, as Capsule Slides' AgentTools.swift: the protocol's Streamable HTTP, each request
   answered at once as JSON, no stream of the server's own. One address a chat, so two windows' agents never act on each
   other's document */
import Foundation

package final class ToolServer: @unchecked Sendable {   /* its state is touched on its queue only */
  package typealias Call = @MainActor (_ chat: String, _ tool: String, _ args: [String: Any]) async -> [String: Any]
  let name: String, port: UInt16
  private let title: String, instructions: String, tools: [[String: Any]], call: Call
  private let queue: DispatchQueue
  private let server: LocalServer
  private var started = false

  package init(name: String, title: String, port: UInt16, instructions: String, tools: [[String: Any]], call: @escaping Call) {
    /* a trial's own port, so it never meets the installed app's server */
    let own = ProcessInfo.processInfo.environment["CAPSULE_TOOLS_PORT_" + name.uppercased()].flatMap { UInt16($0) }
    self.name = name; self.title = title; self.port = own ?? port; self.instructions = instructions; self.tools = tools; self.call = call
    queue = DispatchQueue(label: "capsule.tools." + name)
    server = LocalServer(port: own ?? port, queue: queue)
    server.handle = { [weak self] req, reply in self?.handle(req, reply) }
  }
  /// Listening from now, not from the first chat's address.
  package func start() { if !started { started = true; server.start() } }
  package func address(for chat: String) -> String {
    start()
    return "http://127.0.0.1:\(port)/mcp/" + (chat.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? chat)
  }

  /* ---------- the protocol ---------- */
  private func handle(_ req: LocalServer.Request, _ reply: @escaping LocalServer.Reply) {
    /* this machine only, and no web page: a page made to point here names its own host, and sends its origin */
    guard LocalServer.fromLoopback(req), LocalServer.fromNoStrangerPage(req) else {
      return reply(403, "text/plain", Data("Only this Mac may ask.".utf8))
    }
    guard req.path.hasPrefix("/mcp/"), let chat = String(req.path.dropFirst(5)).removingPercentEncoding, !chat.isEmpty else { return reply(404, "text/plain", Data()) }
    guard req.method == "POST" else { return reply(405, "text/plain", Data()) }
    let queue = self.queue
    Task { @MainActor in
      let answer: Any?
      if let many = req.json as? [[String: Any]] {
        var all: [[String: Any]] = []
        for m in many { if let a = await self.answer(m, chat) { all.append(a) } }
        answer = all.isEmpty ? nil : all
      } else if let one = req.json as? [String: Any] { answer = await self.answer(one, chat) }
      else { answer = Self.error(nil, -32700, "Not JSON.") }
      queue.async {
        guard let answer else { return reply(202, nil, Data()) }   /* a notification: nothing to say */
        reply(200, "application/json", (try? JSONSerialization.data(withJSONObject: answer)) ?? Data())
      }
    }
  }
  @MainActor private func answer(_ m: [String: Any], _ chat: String) async -> [String: Any]? {
    let id = m["id"], method = m["method"] as? String ?? ""
    guard id != nil else { return nil }
    switch method {
    case "initialize":
      let asked = (m["params"] as? [String: Any])?["protocolVersion"] as? String ?? ""
      let known = ["2025-11-25", "2025-06-18", "2025-03-26"]
      return Self.result(id, ["protocolVersion": known.contains(asked) ? asked : known[0], "capabilities": ["tools": [:]],
                              "serverInfo": ["name": name, "title": title, "version": "1"], "instructions": instructions])
    case "ping": return Self.result(id, [:])
    case "tools/list": return Self.result(id, ["tools": tools])
    case "tools/call":
      let p = m["params"] as? [String: Any] ?? [:]
      return Self.result(id, await call(chat, p["name"] as? String ?? "", p["arguments"] as? [String: Any] ?? [:]))
    default: return Self.error(id, -32601, "No method \(method).")
    }
  }
  private static func result(_ id: Any?, _ r: [String: Any]) -> [String: Any] { ["jsonrpc": "2.0", "id": id ?? NSNull(), "result": r] }
  private static func error(_ id: Any?, _ code: Int, _ message: String) -> [String: Any] {
    ["jsonrpc": "2.0", "id": id ?? NSNull(), "error": ["code": code, "message": message]]
  }

  /* ---------- for the tools ---------- */
  package static func text(_ s: String, bad: Bool = false) -> [String: Any] { ["content": [["type": "text", "text": s]], "isError": bad] }
  package static func json(_ v: Any) -> [String: Any] {
    let d = (try? JSONSerialization.data(withJSONObject: v, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])) ?? Data()
    return text(String(data: d, encoding: .utf8) ?? "")
  }
  package static func tool(_ name: String, _ title: String, _ description: String, _ properties: [String: Any] = [:], required: [String] = [], reads: Bool = true) -> [String: Any] {
    ["name": name, "title": title, "description": description,
     "inputSchema": ["type": "object", "properties": properties, "required": required],
     "annotations": ["readOnlyHint": reads, "destructiveHint": false]]
  }
}
