/* the MCP server "papers" for the agent of a paper's Chat, in Papers and in Proof while Papers runs. Reading only: the
   library's changes stay the reader's */
import AppKit
import PDFKit
import PapersCore
import ProofCore

@MainActor enum PaperTools {
  /* told by the window that shows the library */
  static weak var shelf: Shelf?

  static let server = ToolServer(name: "papers", title: "Capsule Papers", port: 23122, instructions: instructions, tools: tools) { chat, tool, args in
    await PaperTools.call(chat, tool, args)
  }
  static func address(paper key: String) -> String { server.address(for: key) }

  private static let instructions = "The reader's paper library in Capsule Papers: search_library finds papers by their record or by the words in their PDFs and notes (as Papers' search field does); read_pages gives a paper's text as Papers and Proof read it, the text your citations are found in, and see_page a page as drawn, for its figures and tables; find_text checks a quote against that text; list_marks and get_outline read a paper's marks and sections. A paper is named by its key; none means the paper of this chat. Reading only."
  private static let paper: [String: Any] = ["type": "string", "description": "A paper's key (its folder's name); none: the paper of this chat."]
  private static let tools: [[String: Any]] = [
    ToolServer.tool("search_library", "Search the library", "Papers matching every word, as Papers' search field matches them: in a paper's title, authors, key, venue, year, tags or abstract, or in its PDFs' and note's text. A phrase in quotation marks is one term. Each: key, title, authors, year, tags, and where the words were (the record, or only the files' text). At most 30.",
                    ["query": ["type": "string", "description": "Words, all of which must be found."]], required: ["query"]),
    ToolServer.tool("find_text", "Where words are in a paper", "Each place the words are in a paper's PDF, with its page and the words just before and after, as Papers and Proof read the text (the text a citation is found in). Use it to check a quote before you cite it.",
                    ["text": ["type": "string", "description": "The words, a short phrase. Case, accents, spaces, hyphens and ligatures do not count."], "paper": paper], required: ["text"]),
    ToolServer.tool("list_marks", "A paper's marks", "The highlights, underlines and notes in a paper's PDF: kind, page, the words, the note, the author.", ["paper": paper]),
    ToolServer.tool("get_outline", "A paper's sections", "A paper's PDF outline: each section's title, depth and page; empty when it has none.", ["paper": paper]),
  ] + PageTools.tools(["paper": paper])

  private static func call(_ chat: String, _ tool: String, _ args: [String: Any]) async -> [String: Any] {
    guard let shelf else { return ToolServer.text("Capsule Papers has no library open.", bad: true) }
    if tool == "search_library" {
      guard let query = args["query"] as? String, !Search.words(query).isEmpty else { return ToolServer.text("Give the words.", bad: true) }
      let words = Search.words(query)
      let inText = await spotlight(words.filter { $0.count >= 3 }, in: shelf.root)
      let found = shelf.papers.filter { Search.matches($0, words, also: [$0.venue], inText: inText) }
      let rows = found.prefix(30).map { p -> [String: Any] in
        ["key": p.key, "title": p.title, "authors": p.shortAuthors, "year": p.year, "tags": p.tags,
         "matched": Search.matches(p, words, also: [p.venue]) ? "record" : "files' text"]
      }
      return ToolServer.json(["found": found.count, "papers": Array(rows)])
    }
    let key = (args["paper"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? chat
    guard shelf.paper(key) != nil else { return ToolServer.text("No paper \(key) in the library.", bad: true) }
    guard let u = shelf.opened(key), u.pathExtension.lowercased() == "pdf", let doc = SpaceWidths.document(at: u) else { return ToolServer.text("\(key) has no PDF Papers can read.", bad: true) }
    if let answer = PageTools.call(tool, args, doc) { return answer }
    switch tool {
    case "find_text":
      guard let words = args["text"] as? String else { return ToolServer.text("Give the text.", bad: true) }
      let found = Quotes.places(words, in: doc)
      if found.isEmpty { return ToolServer.text("Not found in \(key): “\(words)”. A quote must be the paper's exact words.") }
      let places = found.prefix(20).map { f -> [String: Any] in
        let (b, a) = Quotes.around(f.place, on: doc.page(at: f.page - 1)!)
        return ["page": f.page, "before": b, "after": a]
      }
      return ToolServer.json(["paper": key, "found": found.count, "places": Array(places)])
    case "list_marks":
      return ToolServer.json(["paper": key, "marks": PaperMarks.list(doc)])
    case "get_outline":
      var out: [[String: Any]] = []
      func walk(_ o: PDFOutline, _ depth: Int) {
        for i in 0..<o.numberOfChildren {
          guard let c = o.child(at: i) else { continue }
          out.append(["title": c.label ?? "", "depth": depth, "page": c.destination?.page.map { doc.index(for: $0) + 1 } ?? NSNull()])
          walk(c, depth + 1)
        }
      }
      if let root = doc.outlineRoot { walk(root, 1) }
      return ToolServer.json(["paper": key, "outline": out])
    default:
      return ToolServer.text("No tool \(tool).", bad: true)
    }
  }

  /* as FullText.swift asks Spotlight, waited for */
  private static func spotlight(_ words: [String], in root: URL) async -> [String: Set<String>] {
    var out: [String: Set<String>] = [:]
    let base = root.standardizedFileURL.path
    for w in words {
      out[w] = await withCheckedContinuation { (done: CheckedContinuation<Set<String>, Never>) in
        let q = NSMetadataQuery()
        q.searchScopes = [root]
        q.predicate = NSPredicate(format: "%K CONTAINS[cd] %@", NSMetadataItemTextContentKey, w)
        var token: NSObjectProtocol?
        token = NotificationCenter.default.addObserver(forName: .NSMetadataQueryDidFinishGathering, object: q, queue: .main) { _ in
          q.disableUpdates()
          var keys = Set<String>()
          for i in 0..<q.resultCount {
            guard let path = (q.result(at: i) as? NSMetadataItem)?.value(forAttribute: NSMetadataItemPathKey) as? String, path.hasPrefix(base + "/") else { continue }
            if let key = path.dropFirst(base.count + 1).split(separator: "/").first, !key.hasPrefix(".") { keys.insert(String(key)) }
          }
          q.stop()
          if let token { NotificationCenter.default.removeObserver(token) }
          done.resume(returning: keys)
        }
        q.start()
      }
    }
    return out
  }
}
