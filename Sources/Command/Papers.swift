/* papers: the Papers library from the terminal, on its files with Papers' own Core, whether Papers is open or not.
   Built into Papers' bundle as Contents/MacOS/papers-cli. */
import Foundation
import PDFKit
import CommonRules
import PapersCore

@main struct PapersCommand {
  static func main() async {
    var args = Array(CommandLine.arguments.dropFirst())
    let json = take(&args, "--json"), help = take(&args, "-h") || take(&args, "--help")
    let library = value(&args, "--library")
    if take(&args, "--version") { print("papers \(version)"); exit(0) }
    guard let command = args.first else { print(usage); exit(help ? 0 : 2) }
    args.removeFirst()
    if help || command == "help" { print(Help.of(args.first ?? command) ?? usage); exit(0) }
    guard Help.of(command) != nil else { fail("papers: no command \(command). Run papers --help.", code: 2) }
    if command == "skill" { Skill.run(args, Out(json: json)) }
    if ["actions", "do", "state"].contains(command) { AppWindow.run(command, args, Out(json: json)) }
    guard let root = Self.root(library) else {
      fail("papers: no library found. Open Papers once to choose one, or give its folder with --library.")
    }
    /* Library.load makes a folder that is missing: a path mistyped is said, not made */
    var dir: ObjCBool = false
    guard FileManager.default.fileExists(atPath: root.path, isDirectory: &dir), dir.boolValue else { fail("papers: no library at \(root.path).") }
    let lib = Library(root: root)
    lib.load()
    let out = Out(json: json)
    switch command {
    case "ls": ls(lib, &args, out)
    case "find": find(lib, &args, out)
    case "show": show(lib, args, out)
    case "bib": bib(lib, args)
    case "add": await add(lib, &args, out)
    case "note": note(lib, &args, out)
    case "tag": tag(lib, args, add: true, out)
    case "untag": tag(lib, args, add: false, out)
    case "tags": tags(lib, args, out)
    case "trash": trash(lib, args, out)
    case "open": open(lib, &args)
    case "select": select(lib, args)
    default: fail(usage, code: 2)
    }
  }

   // ---------- the library ----------

  /* --library or PAPERS_LIBRARY, else the one Papers keeps (the path it writes beside its bookmark, then the bookmark
     for a folder moved since: resolving it outside the app prints sandbox_extension_consume's failure), else where
     Papers looks first */
  static func root(_ given: String?) -> URL? {
    if let g = given ?? ProcessInfo.processInfo.environment["PAPERS_LIBRARY"] {
      return Library.papers(in: URL(fileURLWithPath: (g as NSString).expandingTildeInPath))
    }
    let kept = settings
    if let p = kept?.string(forKey: "libraryPath") {
      let u = URL(fileURLWithPath: (p as NSString).expandingTildeInPath)
      if FileManager.default.fileExists(atPath: u.path) { return u }
    }
    if let data = kept?.data(forKey: "library") {
      var stale = false
      if let u = try? URL(resolvingBookmarkData: data, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &stale),
         FileManager.default.fileExists(atPath: u.path), !u.path.contains("/.Trash/") { return u }
    }
    return Library.found
  }
  /* the settings of the Papers this copy is in, its own as macOS sees it (a suite named by the bundle's own id is
     refused); a copy outside any app reads the private build's */
  static var settings: UserDefaults? { Bundle.main.bundleIdentifier != nil ? .standard : UserDefaults(suiteName: "local.capsule.papers") }
  static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev" }

   // ---------- reading ----------

  static func ls(_ lib: Library, _ args: inout [String], _ out: Out) {
    let tag = value(&args, "--tag")
    list(lib.papers.filter { tag == nil || $0.carries(tag!) }, lib, out)
  }
  static func find(_ lib: Library, _ args: inout [String], _ out: Out) {
    let tag = value(&args, "--tag"), words = args.joined(separator: " ")
    guard !words.trimmingCharacters(in: .whitespaces).isEmpty else { fail("papers find: give words to find. Run papers find --help.", code: 2) }
    list(lib.papers.filter { (tag == nil || $0.carries(tag!)) && Search.matches($0, words) }, lib, out)
  }
  /* newest added first, as the library's list */
  static func list(_ papers: [Paper], _ lib: Library, _ out: Out) {
    let sorted = papers.sorted { $0.added != $1.added ? $0.added > $1.added : $0.key < $1.key }
    if out.json { out.print(["papers": sorted.map { record($0, lib, whole: false) }]); return }
    for p in sorted { print([p.key, p.year, p.title].joined(separator: "\t")) }
  }
  static func show(_ lib: Library, _ args: [String], _ out: Out) {
    guard let key = args.first else { fail("papers show: give a paper's key. Run papers ls to see them.", code: 2) }
    guard let p = lib.paper(key) else { fail("papers: no paper \(key) in the library.") }
    let r = record(p, lib, whole: true)
    if out.json { out.print(r); return }
    for k in ["key", "title", "authors", "year", "venue", "doi", "arxiv", "tags", "files", "note", "folder"] {
      switch r[k] {
      case let s as String where !s.isEmpty: print("\(k): \(s)")
      case let a as [String] where !a.isEmpty: print("\(k): \(a.joined(separator: k == "authors" ? "; " : ", "))")
      default: break
      }
    }
  }
  /* as Papers copies BibTeX (Paper.shared): each paper's own entry, its tags left out */
  static func bib(_ lib: Library, _ args: [String]) {
    guard !args.isEmpty else { fail("papers bib: give one or more keys.", code: 2) }
    var missing: [String] = []
    for key in args {
      if let p = lib.paper(key) { print(p.shared) } else { missing.append(key) }
    }
    if !missing.isEmpty { fail("papers: no paper \(missing.joined(separator: ", ")) in the library.") }
  }
  static func record(_ p: Paper, _ lib: Library, whole: Bool) -> [String: Any] {
    var r: [String: Any] = ["key": p.key, "title": p.title, "authors": p.authors, "year": p.year,
                            "venue": p.venueShown(own: lib.info.venues ?? [:]), "tags": p.tags, "added": p.added]
    if let d = p.doi { r["doi"] = d }
    if let a = p.arXiv { r["arxiv"] = a }
    if whole {
      r["files"] = p.files
      r["folder"] = lib.folder(p.key).path
      let note = lib.noteURL(p.key)
      if FileManager.default.fileExists(atPath: note.path) { r["note"] = note.path }
    }
    return r
  }

   // ---------- a paper's note, tags, Trash and documents ----------

  /* the note and the PDF's marks, or with --append words put at the note's end; a note is never written over */
  static func note(_ lib: Library, _ args: inout [String], _ out: Out) {
    let append = value(&args, "--append")
    guard let key = args.first else { fail("papers note: give a paper's key.", code: 2) }
    guard let p = lib.paper(key) else { fail("papers: no paper \(key) in the library.") }
    if let append {
      do { try lib.note(append, to: key) } catch { fail("papers: the note of \(key) could not be written: \(error.localizedDescription)") }
      if out.json { out.print(["key": key, "note": lib.noteURL(key).path]) } else { print("Added to the note of \(key)") }
      return
    }
    let text = try? String(contentsOf: lib.noteURL(key), encoding: .utf8)
    var marks: [[String: Any]] = []
    if let doc = p.mainDocument.map({ lib.folder(key).appendingPathComponent($0) }), doc.pathExtension.lowercased() == "pdf",
       let pdf = PDFDocument(url: doc) { marks = PaperMarks.list(pdf) }
    if out.json { out.print(["key": key, "note": text ?? NSNull(), "marks": marks]); return }
    if let text { print(text.hasSuffix("\n") ? String(text.dropLast()) : text) }
    if !marks.isEmpty {
      if text != nil { print("") }
      print("## Marks\n")
      /* a mark with words or a comment a line; ink and the like, which hold neither, counted by page and kind */
      var i = 0
      while i < marks.count {
        let m = marks[i], words = m["words"] as? String, note = m["note"] as? String
        if words != nil || note != nil {
          print("- p. \(m["page"]!), \(m["kind"]!):\(words.map { " “\($0)”" } ?? "")\(note.map { " (\($0))" } ?? "")")
          i += 1; continue
        }
        var n = 0
        while i < marks.count, marks[i]["words"] == nil, marks[i]["note"] == nil,
              marks[i]["page"] as? Int == m["page"] as? Int, marks[i]["kind"] as? String == m["kind"] as? String { n += 1; i += 1 }
        print("- p. \(m["page"]!): \(n) \(m["kind"]!) \(n == 1 ? "mark" : "marks")")
      }
    }
    if text == nil && marks.isEmpty { print("\(key) has no note and no marks.") }
  }
  static func tag(_ lib: Library, _ args: [String], add: Bool, _ out: Out) {
    guard args.count >= 2 else { fail("papers \(add ? "tag" : "untag"): give a paper's key and one or more tags.", code: 2) }
    guard var p = lib.paper(args[0]) else { fail("papers: no paper \(args[0]) in the library.") }
    let given = args.dropFirst().map { TagName.clean($0) }.filter { !$0.isEmpty }
    if add { for t in given where !p.tags.contains(t) { p.tags.append(t) } } else { p.tags.removeAll { given.contains($0) } }
    let now: [String]
    if AppWindow.holds(lib.root) {
      for t in given { _ = AppWindow.ask("run_action", ["id": add ? "paper.tag" : "paper.untag", "argument": t, "papers": [p.key]]) }
      now = p.tags
    } else {
      do { try lib.save(p) } catch { fail("papers: \(p.key) could not be written: \(error.localizedDescription)") }
      now = lib.paper(p.key)?.tags ?? p.tags
    }
    if out.json { out.print(["key": p.key, "tags": now]) } else { print("\(p.key): \(now.isEmpty ? "no tags" : now.joined(separator: ", "))") }
  }
  /* every tag and how many papers carry it, or one renamed on every paper */
  static func tags(_ lib: Library, _ args: [String], _ out: Out) {
    if args.first == "rename" {
      guard args.count == 3 else { fail("papers tags rename: give the tag and its new name.", code: 2) }
      let n: Int
      do { n = try lib.renameTag(args[1], to: args[2]) } catch { fail("papers: the tag could not be renamed: \(error.localizedDescription)") }
      if out.json { out.print(["renamed": args[1], "to": TagName.clean(args[2]), "papers": n]) } else { print("Renamed \(args[1]) to \(TagName.clean(args[2])) on \(n) \(n == 1 ? "paper" : "papers")") }
      return
    }
    guard args.isEmpty else { fail("papers tags: no command \(args[0]). Run papers tags --help.", code: 2) }
    var counts: [String: Int] = [:]
    for p in lib.papers { for t in p.tags { counts[t, default: 0] += 1 } }
    let sorted = counts.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    if out.json { out.print(["tags": sorted.map { ["tag": $0, "papers": counts[$0]!] }]); return }
    for t in sorted { print("\(t)\t\(counts[t]!)") }
  }
  /* to the library's own Trash, which Papers restores from */
  static func trash(_ lib: Library, _ args: [String], _ out: Out) {
    guard !args.isEmpty else { fail("papers trash: give one or more keys.", code: 2) }
    let missing = args.filter { lib.paper($0) == nil }
    guard missing.isEmpty else { fail("papers: no paper \(missing.joined(separator: ", ")) in the library.") }
    var moved: [String] = []
    for key in args {
      do { try lib.trash(key); moved.append(key) } catch { fail("papers: \(key) could not be moved to the Trash: \(error.localizedDescription)") }
    }
    if out.json { out.print(["trashed": moved]) } else { for k in moved { print("Moved \(k) to Papers' Trash") } }
  }
  /* both through Papers' link, so Papers opens the document as its own Open does: in its reader, or in the reader it is
     set to use */
  static func open(_ lib: Library, _ args: inout [String]) {
    let page = value(&args, "--page")
    guard let key = args.first else { fail("papers open: give a paper's key.", code: 2) }
    if let page, Int(page).map({ $0 < 1 }) ?? true { fail("papers open: --page takes a page number.", code: 2) }
    guard let p = lib.paper(key) else { fail("papers: no paper \(key) in the library.") }
    guard let doc = p.mainDocument else { fail("papers: \(key) has no document. Run papers show \(key) to see its files.") }
    ask(.open(key, page: page.flatMap(Int.init)), "\(doc) could not be opened")
  }
  static func select(_ lib: Library, _ args: [String]) {
    guard let key = args.first else { fail("papers select: give a paper's key.", code: 2) }
    guard lib.paper(key) != nil else { fail("papers: no paper \(key) in the library.") }
    ask(.select(key), "Papers could not be asked to show \(key)")
  }
  /* to the Papers this command is inside, not whichever copy Launch Services would pick for the link */
  static func ask(_ link: PaperLink, _ failed: String) {
    let app = Bundle.main.executableURL?.resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let run = Process()
    run.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    run.arguments = (app.flatMap { $0.pathExtension == "app" ? ["-a", $0.path] : nil } ?? []) + [link.url.absoluteString]
    do { try run.run(); run.waitUntilExit() } catch { fail("papers: \(failed).") }
    if run.terminationStatus != 0 { fail("papers: \(failed).") }
  }

   // ---------- adding ----------

  /* as Papers' + does (Shelf.add): each argument a link, a DOI, an arXiv id, an ISBN, a title or BibTeX */
  static func add(_ lib: Library, _ args: inout [String], _ out: Out) async {
    var tags: [String] = []
    while let t = value(&args, "--tag") { tags.append(t) }
    let pdfOnAdd = !take(&args, "--no-pdf")
    guard !args.isEmpty else { fail("papers add: give a link, a DOI, an arXiv id or a title. Run papers add --help.", code: 2) }
    Lookup.email = { settings?.string(forKey: "unpaywallEmail").flatMap { $0.isEmpty ? nil : $0 } }
    let day = ZoteroItem.now()
    var results: [[String: Any]] = [], failed = false
    for given in args {
      for m in Material.given(given) {
        let taken = await Material.take(m, added: day, .live) { e in
          lib.load()
          guard pdfOnAdd, !(lib.same(as: e)?.hasPaperPDF ?? false) else { return nil }
          return await Lookup.findPDF(for: e, email: Lookup.email())
        }
        var r: [String: Any] = ["given": given]
        lib.load()
        if let e = taken.entry, let a = try? lib.add(e, pdf: taken.pdf, tags: tags) {
          switch a {
          case .new(let k): r["key"] = k; r["status"] = taken.found ? "added" : "added, no details found"
          case .updated(let k): r["key"] = k; r["status"] = "updated"
          case .published(let k): r["key"] = k; r["status"] = "updated to its published version"
          case .unchanged(let k): r["key"] = k; r["status"] = "already in the library"
          }
          r["pdf"] = taken.pdfFound || taken.pdf != nil
          if !taken.found { failed = true }
        } else { r["status"] = "nothing found"; failed = true }
        results.append(r)
      }
    }
    if out.json { out.print(["results": results]) }
    else {
      for r in results {
        let key = r["key"] as? String, status = r["status"] as? String ?? ""
        print(key.map { "\(status.prefix(1).uppercased() + status.dropFirst()) \($0)\(r["pdf"] as? Bool == true ? ", with its PDF" : "")" }
              ?? "Nothing found for \(r["given"] as? String ?? "")")
      }
    }
    exit(failed ? 1 : 0)
  }

   // ---------- the skill: setting agents up to use papers, after Rex's ----------

  enum Skill {
    /* the command as an agent runs it, by its path: no PATH needed */
    static var command: String { (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])).resolvingSymlinksInPath().path }
    static var home: URL { URL(fileURLWithPath: ProcessInfo.processInfo.environment["HOME"] ?? NSHomeDirectory()) }
    /* where each agent reads skills, found by its own folder: Claude Code its own, the others ~/.agents/skills, as Rex
       puts its skill */
    struct Agent { let name: String; let found: Bool; let skill: URL }
    static var agents: [Agent] {
      let fm = FileManager.default, shared = home.appendingPathComponent(".agents/skills/papers")
      func has(_ p: String) -> Bool { fm.fileExists(atPath: home.appendingPathComponent(p).path) }
      return [Agent(name: "Claude Code", found: has(".claude"), skill: home.appendingPathComponent(".claude/skills/papers")),
              Agent(name: "Codex", found: has(".codex"), skill: shared),
              Agent(name: "OpenCode", found: has(".config/opencode"), skill: shared),
              Agent(name: "Pi", found: has(".pi"), skill: shared)]
    }
    enum State: String { case current, outdated, missing, other = "not papers'" }
    static func state(_ dir: URL) -> State {
      guard let t = try? String(contentsOf: dir.appendingPathComponent("SKILL.md"), encoding: .utf8) else { return .missing }
      return !t.contains(Guide.marker) ? .other : t == Guide.stub(command: command) ? .current : .outdated
    }
    static func run(_ args: [String], _ out: Out) -> Never {
      switch args.first {
      case "show": print(Guide.text(command: command)); exit(0)
      case "status": report(out); exit(0)
      case "setup":
        var done = Set<String>()
        for a in agents where a.found && !done.contains(a.skill.path) {
          done.insert(a.skill.path)
          guard state(a.skill) != .other else { continue }
          try? FileManager.default.createDirectory(at: a.skill, withIntermediateDirectories: true)
          try? Data(Guide.stub(command: command).utf8).write(to: a.skill.appendingPathComponent("SKILL.md"), options: .atomic)
        }
        report(out); exit(0)
      case "remove":
        for dir in Set(agents.map(\.skill)) where [.current, .outdated].contains(state(dir)) {
          try? FileManager.default.removeItem(at: dir.appendingPathComponent("SKILL.md"))
          try? FileManager.default.removeItem(at: dir)   /* only when left empty */
        }
        report(out); exit(0)
      default: print(Help.of("skill")!); exit(args.isEmpty ? 0 : 2)
      }
    }
    static func report(_ out: Out) {
      let shown = home.path
      let rows = agents.map { a -> [String: Any] in
        ["agent": a.name, "found": a.found, "skill": state(a.skill).rawValue, "path": a.skill.path]
      }
      if out.json { out.print(["agents": rows]); return }
      for r in rows {
        let path = (r["path"] as! String).replacingOccurrences(of: shown, with: "~")
        print("\(r["agent"]!) (\((r["found"] as! Bool) ? "found" : "not found"))")
        print("  skill  \((r["skill"] as! String).padding(toLength: 12, withPad: " ", startingAt: 0)) \(path)")
      }
    }
  }

   // ---------- the command line ----------

  struct Out {
    let json: Bool
    func print(_ o: Any) {
      guard let d = try? JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
            let s = String(data: d, encoding: .utf8) else { return }
      Swift.print(s)
    }
  }
  static func take(_ args: inout [String], _ flag: String) -> Bool {
    guard let i = args.firstIndex(of: flag) else { return false }
    args.remove(at: i); return true
  }
  /* --flag value, or --flag=value */
  static func value(_ args: inout [String], _ flag: String) -> String? {
    if let i = args.firstIndex(where: { $0.hasPrefix(flag + "=") }) { let v = String(args[i].dropFirst(flag.count + 1)); args.remove(at: i); return v }
    guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
    let v = args[i + 1]; args.removeSubrange(i...(i + 1)); return v
  }
  static func fail(_ words: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data((words + "\n").utf8)); exit(code)
  }

  static let usage = """
  Your Capsule Papers library, from the terminal.

  Usage:
    papers COMMAND [ARGUMENTS] [OPTIONS]

  Papers:
    add     Add papers by link, DOI, arXiv id, ISBN, title or BibTeX
    ls      List papers
    find    Find papers by the words of their record
    show    Show one paper
    bib     Print papers' BibTeX, as Papers exports it
    note    Print a paper's note and its PDF's marks, or add to the note
    open    Open a paper's document in its reader
    select  Show a paper in Papers
    trash   Move papers to Papers' Trash

  Tags:
    tag     Tag a paper
    untag   Take tags off a paper
    tags    List the tags, or rename one

  Papers' window:
    state   Show what Papers' window shows: its tabs, list and chosen papers
    actions List the actions papers do can run in Papers' window
    do      Run an action in Papers' window

  Agents:
    skill   Set agents such as Claude Code and Codex up to use papers

  Options:
        --json          print JSON
        --library PATH  use the library at PATH, not the one Papers keeps
    -h, --help          help for papers, or for a command
        --version       print the version

  Run papers COMMAND --help for a command's own options.
  """
  enum Help {
    static func of(_ command: String) -> String? {
      switch command {
      case "add": return """
        Add papers as Papers' + does: each argument a link, a DOI, an arXiv id, an ISBN, a title or BibTeX. The record is
        looked up, and the PDF found when it can be. Prints each paper's key.

        Usage:
          papers add LINK|DOI|ID|TITLE... [--tag TAG]... [--no-pdf]

        Options:
              --tag TAG   tag the papers added (repeatable)
              --no-pdf    do not look for the PDF
        """
      case "ls": return """
        List papers, newest added first: key, year and title, separated by tabs.

        Usage:
          papers ls [--tag TAG]
        """
      case "find": return """
        Find papers whose record holds every word: title, authors, abstract, venue, year, key, tags.

        Usage:
          papers find WORDS... [--tag TAG]
        """
      case "show": return """
        Show one paper: its record, tags, files, note and folder.

        Usage:
          papers show KEY
        """
      case "bib": return """
        Print papers' BibTeX as Papers exports it for LaTeX: each paper's own entry, without its tags.

        Usage:
          papers bib KEY...
        """
      case "note": return """
        Print a paper's note and the marks in its PDF (highlights, underlines, notes), or add words at the note's end.
        A note is never written over.

        Usage:
          papers note KEY
          papers note KEY --append WORDS
        """
      case "tag": return """
        Tag a paper. A tag may be nested, as a/b. With Papers open on the library, through Papers, whose Undo takes it
        back.

        Usage:
          papers tag KEY TAG...
        """
      case "untag": return """
        Take tags off a paper. With Papers open on the library, through Papers, whose Undo takes it back.

        Usage:
          papers untag KEY TAG...
        """
      case "tags": return """
        List every tag and how many papers carry it, or rename a tag on every paper.

        Usage:
          papers tags
          papers tags rename TAG NEW
        """
      case "trash": return """
        Move papers to the library's Trash, from which Papers restores them. Nothing is deleted.

        Usage:
          papers trash KEY...
        """
      case "open": return """
        Open a paper's document as Papers opens it: in Papers' own reader, or in the reader Papers is set to use. With
        --page, at that page, in Papers' reader or in Proof; another reader opens it where it last was. Papers opens if
        it is not running.

        Usage:
          papers open KEY [--page N]
        """
      case "select": return """
        Show a paper in Papers' window, chosen in the library. Papers opens if it is not running.

        Usage:
          papers select KEY
        """
      case "state": return """
        Show what Papers' window shows: the tab shown (a paper and its page, or the library), the list, the search and
        the tag filter, the papers chosen, the card's page and the open tabs. Papers opens if it is not running.

        Usage:
          papers state [--json]
        """
      case "actions": return """
        List the actions papers do can run in Papers' window: id, use, title, and whether it acts on papers or takes an
        argument. A use is shows (the window changes), quiet (the library changes, the window stays as it is) or asks
        (the person runs it). Papers opens if it is not running.

        Usage:
          papers actions [--json]
        """
      case "do": return """
        Run an action in Papers' window, as its menu item or key would, with Papers' Undo. An action on papers acts on
        the papers given, else on those chosen in the window, whose selection stays as it is.

        Usage:
          papers do ID [ARGUMENT] [--papers KEY...]
        """
      case "skill": return """
        Set agents such as Claude Code and Codex up to use papers: a skill in each agent found on this Mac teaches it the
        commands. The skill runs this papers by its path, so the agent needs no PATH, and prints the guide this version
        gives, so it changes as papers does. Safe to run again.

        Usage:
          papers skill setup | status | remove | show

        Commands:
          setup    install the skill into each agent found
          status   say whether each agent has it
          remove   take it out of each agent
          show     print the guide the skill gives
        """
      default: return nil
      }
    }
  }
}
