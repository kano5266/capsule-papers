/* papers actions / do / state: Papers' window, after Rex's actions, do and inspect. Asked of the Papers that is running
   through its tool server, which a paper's Chat uses too; started when it is not running */
import Foundation

enum AppWindow {
  /* the app's own port (PaperTools.swift), or a trial's */
  static let port = ProcessInfo.processInfo.environment["CAPSULE_TOOLS_PORT_PAPERS"] ?? "23122"

  static func run(_ command: String, _ args: [String], _ out: PapersCommand.Out) -> Never {
    switch command {
    case "actions":
      let rows = ask("list_actions", [:])["actions"] as? [[String: Any]] ?? []
      if out.json { out.print(rows); exit(0) }
      for r in rows {
        let id = r["id"] as? String ?? "", use = r["use"] as? String ?? "", title = r["title"] as? String ?? ""
        let what = [(r["papers"] as? Bool ?? false) ? "papers" : nil, (r["argument"] as? String).map { "argument: \($0)" }].compactMap { $0 }
        print([id, use, title, what.joined(separator: "; ")].joined(separator: "\t"))
      }
    case "do":
      var args = args
      var papers: [String] = []
      if let i = args.firstIndex(of: "--papers") { papers = Array(args[(i + 1)...]); args.removeSubrange(i...) }
      guard let id = args.first else { PapersCommand.fail("papers do: give an action's id. Run papers actions to list them.", code: 2) }
      var call: [String: Any] = ["id": id]
      if args.count > 1 { call["argument"] = args.dropFirst().joined(separator: " ") }
      if !papers.isEmpty { call["papers"] = papers }
      let r = ask("run_action", call)
      if out.json { out.print(r) } else { print("Ran \(id)") }
    case "state":
      let s = ask("get_state", [:])
      if out.json { out.print(s); exit(0) }
      func line(_ p: Any?) -> String {
        guard let p = p as? [String: Any] else { return "" }
        return "\(p["key"] as? String ?? "")\t\(p["title"] as? String ?? "")"
      }
      if let shown = s["shown"] as? [String: Any] {
        let page = (shown["page"] as? Int).map { n in "\tpage \(shown["pageLabel"] as? String ?? String(n)) of \(shown["pages"] as? Int ?? 0)" } ?? ""
        print("Shown:\t" + line(shown) + page)
      } else { print("Shown:\tthe library") }
      print("List:\t\(s["list"] as? String ?? "")")
      if let q = s["search"] as? String, !q.isEmpty { print("Search:\t\(q)") }
      if let t = s["tagFilter"] as? [String], !t.isEmpty { print("Tags:\t\(t.joined(separator: ", "))") }
      if let c = s["card"] as? String { print("Card:\t\(c)") }
      for c in s["chosen"] as? [Any] ?? [] { print("Chosen:\t" + line(c)) }
      for t in s["tabs"] as? [Any] ?? [] { print("Tab:\t" + line(t)) }
    default: break
    }
    exit(0)
  }

  /* the tool's JSON; its error said and exit 1 */
  static func ask(_ tool: String, _ arguments: [String: Any]) -> [String: Any] {
    var started = false
    for _ in 0..<60 {
      if let answer = once(tool, arguments) { return answer }
      if !started { started = true; launch() }
      usleep(250_000)
    }
    PapersCommand.fail("papers: Papers did not answer.")
  }
  /* whether the Papers running has this library open, so that a change goes through it and its Undo; never starts it */
  static func holds(_ root: URL) -> Bool {
    guard let path = once("get_state", [:])?["library"] as? String else { return false }
    return URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL == root.resolvingSymlinksInPath().standardizedFileURL
  }
  /* nil when no Papers answers */
  private static func once(_ tool: String, _ arguments: [String: Any]) -> [String: Any]? {
    let body: [String: Any] = ["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": tool, "arguments": arguments]]
    guard let result = post(body) else { return nil }
    let text = ((result["content"] as? [[String: Any]])?.first?["text"] as? String) ?? ""
    if result["isError"] as? Bool == true { PapersCommand.fail("papers: \(text)") }
    return (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] ?? [:]
  }

  private static func post(_ body: [String: Any]) -> [String: Any]? {
    guard let url = URL(string: "http://127.0.0.1:\(port)/mcp/papers-command"), let data = try? JSONSerialization.data(withJSONObject: body) else { return nil }
    var req = URLRequest(url: url, timeoutInterval: 60)
    req.httpMethod = "POST"
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.httpBody = data
    nonisolated(unsafe) var answer: [String: Any]?
    let done = DispatchSemaphore(value: 0)
    URLSession.shared.dataTask(with: req) { d, _, _ in
      answer = d.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }?["result"] as? [String: Any]
      done.signal()
    }.resume()
    done.wait()
    return answer
  }

  /* the Papers this command is inside, in the background, as papers open asks it */
  private static func launch() {
    guard let app = Bundle.main.executableURL?.resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent(),
          app.pathExtension == "app" else { PapersCommand.fail("papers: Papers is not running.") }
    let run = Process()
    run.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    run.arguments = ["-g", "-a", app.path]
    try? run.run(); run.waitUntilExit()
  }
}
