// BibTeX read and written, two records of one paper merged, and search over a library's papers.
import Foundation
import PapersCore
import Testing

@Suite struct BibTeXTests {
    static let bib = """
    @string{icml = "International Conference on Machine Learning"}
    @inproceedings{doe2024trips,
      author = {Doe, Jane and M{\\"u}ller, Max},
      title = {{Trips} Through a Paper},
      booktitle = icml # " 2024",
      year = 2024,
      pages = "1--10"
    }
    """

    @Test func readsEachFormOfValue() throws {
        let e = try #require(BibTeX.parse(Self.bib).first)
        #expect(e.type == "inproceedings" && e.key == "doe2024trips")
        #expect(e["title"] == "{Trips} Through a Paper")
        #expect(e["booktitle"].map(BibTeX.plain) == "International Conference on Machine Learning 2024")
        #expect(e["year"] == "2024" && e["pages"] == "1--10")
        #expect(e.names.map(BibTeX.lastName) == ["Doe", "Müller"])
    }

    @Test func writtenAndReadBackTheSame() throws {
        let e = try #require(BibTeX.parse(Self.bib).first)
        let again = try #require(BibTeX.parse(e.text).first)
        #expect(again == e)
        #expect(BibTeX.parse(again.text).first == e)
    }
}

@Suite struct MergingTests {
    static func entry(_ type: String, _ key: String, _ fields: [(String, String)]) -> BibEntry {
        BibEntry(type: type, key: key, fields: fields.map { BibField(name: $0.0, value: $0.1) })
    }

    @Test func aPreprintTakesItsPublishedRecordAndKeepsItsOwn() {
        let preprint = Self.entry("misc", "doe2024trips", [("title", "Trips Through a Paper"), ("author", "Doe, Jane"),
            ("eprint", "2401.01234"), ("archiveprefix", "arXiv"), ("added", "2024-01-05"), ("abstract", "We count trips.")])
        let published = Self.entry("inproceedings", "Doe2024", [("title", "Trips Through a Paper"), ("author", "Doe, Jane"),
            ("booktitle", "ICML"), ("year", "2024"), ("doi", "10.1000/trips")])
        let merged = Record.merge(preprint, with: published)
        #expect(merged.type == "inproceedings" && merged.key == "doe2024trips")
        #expect(merged["booktitle"] == "ICML" && merged["doi"] == "10.1000/trips")
        #expect(merged["eprint"] == "2401.01234" && merged["abstract"] == "We count trips.")
        #expect(merged["added"] == "2024-01-05")
    }

    @Test func twoPublishedRecordsFillEachOthersGaps() {
        let a = Self.entry("article", "a", [("title", "T"), ("journal", "J"), ("tags", "mine")])
        let b = Self.entry("article", "b", [("title", "T2"), ("volume", "3"), ("tags", "theirs")])
        let merged = Record.merge(a, with: b)
        #expect(merged.key == "a" && merged["title"] == "T" && merged["volume"] == "3" && merged["tags"] == "mine")
    }
}

@Suite struct SearchTests {
    static let papers = [
        Paper(entry: BibTeX.parse("@article{erdos1959, author = {Erd{\\H{o}}s, Paul}, title = {On Random Graphs}, journal = {Publ. Math.}, year = {1959}, tags = {graphs/random}}").first!, files: []),
        Paper(entry: BibTeX.parse("@misc{doe2024, author = {Doe, Jane}, title = {Trips Through a Paper}, year = {2024}, abstract = {Readers move between figures.}}").first!, files: []),
    ]
    static func found(_ query: String) -> [String] { papers.filter { Search.matches($0, query) }.map(\.key) }

    @Test func everyWordInTheRecordAnyOrderNoAccents() {
        #expect(Self.found("random erdos") == ["erdos1959"])
        #expect(Self.found("Erdős") == ["erdos1959"])
        #expect(Self.found("figures readers") == ["doe2024"])
        #expect(Self.found("graphs") == ["erdos1959"])
        #expect(Self.found("random trips").isEmpty)
        #expect(Self.found("").count == 2)
    }

    @Test func aWordStartsAWordAndQuotesKeepAPhrase() {
        #expect(Self.found("andom").isEmpty)
        #expect(Search.words("\"random graphs\" erdos") == ["random graphs", "erdos"])
        #expect(Self.found("\"graphs on\"").isEmpty)
    }
}

struct PaperLinkTests {
    @Test func citing() {
    #expect(PaperLink(citing: "a", locator: nil) == .select("a"))
    #expect(PaperLink(citing: "a", locator: "p. 854") == .open("a", page: 854))
    #expect(PaperLink(citing: "a", locator: "pp. 3-5") == .open("a", page: 3))
    #expect(PaperLink(citing: "a", locator: "Page 4") == .open("a", page: 4))
    #expect(PaperLink(citing: "a", locator: "33") == .open("a", page: 33))
    #expect(PaperLink(citing: "a", locator: "chap. 2") == .select("a"))
    #expect(PaperLink(citing: "a", locator: "sec. 3, p. 4") == .select("a"))
  }
  @Test func roundTrip() {
        for l in [PaperLink.select("wachter2017counterfactual"), .open("doe:2020.a-b_c", page: 4), .open("k", page: nil), .note("k")] {
            #expect(PaperLink(l.url) == l)
        }
        #expect(PaperLink.open("k", page: 4).url.absoluteString == "capsule-papers://open/k?page=4")
        #expect(PaperLink(URL(string: "capsule-papers://open/k?page=0")!) == .open("k", page: nil))
        #expect(PaperLink(URL(string: "capsule-papers://other/k")!) == nil)
        #expect(PaperLink(URL(string: "zotero://select/k")!) == nil)
        #expect(PaperLink(URL(string: "capsule-papers://select/")!) == nil)
    }
}

struct NoteCitesTests {
  @Test func readsCitesAndTitle() {
    let text = "---\ntags: [x]\n---\n# Recourse method\n\nThe closest counterfactual [@wachter2017] ignores what can be changed. Its loss trades closeness [@wachter2017, p. 854; @mothilal2020].\n\n```\n[@incode]\n```\n- See [@karimi2021, chap. 2] there\n"
    let (title, cites) = NoteCites.read(text, name: "file")
    #expect(title == "Recourse method")
    #expect(cites.map(\.key) == ["wachter2017", "mothilal2020", "karimi2021"])
    #expect(cites[0].sentence == "The closest counterfactual [@wachter2017] ignores what can be changed.")
    #expect(cites[1].sentence == "Its loss trades closeness [@wachter2017, p. 854; @mothilal2020].")
    #expect(cites[2].sentence == "See [@karimi2021, chap. 2] there")
    #expect(NoteCites.read("Just words [@a , p. 4] and [see @b].", name: "n").cites.isEmpty)
    #expect(NoteCites.read("Plain first line\nmore", name: "n").title == "Plain first line")
    #expect(NoteCites.read("Plain first line", name: "2026-12-19", words: false).title == "2026-12-19")
  }

  @Test func keptByDate() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("notecites-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir.appendingPathComponent("days"), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: dir.appendingPathComponent(".trash/x"), withIntermediateDirectories: true)
    try "# One\nSee [@a].".write(to: dir.appendingPathComponent("one.md"), atomically: true, encoding: .utf8)
    try "Today [@a; @b].".write(to: dir.appendingPathComponent("days/2026-12-19.md"), atomically: true, encoding: .utf8)
    try "# Gone\n[@a]".write(to: dir.appendingPathComponent(".trash/x/gone.md"), atomically: true, encoding: .utf8)
    var c = CitedIn()
    #expect(Set(c.reconcile(dir)) == ["one.md", "days/2026-12-19.md"])
    #expect(Set(c.citing("a").map(\.note.title)) == ["One", "2026-12-19"])
    #expect(c.citing("b").map(\.note.file) == ["days/2026-12-19.md"])
    #expect(c.reconcile(dir).isEmpty)   /* nothing changed: nothing read */
    try "# One\nNow [@b] only.".write(to: dir.appendingPathComponent("one.md"), atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: dir.appendingPathComponent("one.md").path)
    #expect(c.reconcile(dir) == ["one.md"])
    #expect(c.citing("a").map(\.note.file) == ["days/2026-12-19.md"])
    #expect(Set(c.citing("b").map(\.note.file)) == ["one.md", "days/2026-12-19.md"])
    try FileManager.default.removeItem(at: dir.appendingPathComponent("days/2026-12-19.md"))
    c.reconcile(dir)
    #expect(c.citing("a").isEmpty)
    let kept = try JSONDecoder().decode(CitedIn.self, from: JSONEncoder().encode(c))
    #expect(kept == c && kept.citing("b").map(\.note.file) == ["one.md"])
  }
}

/* NOTECITES_SCALE=5000,20000 swift test -c release --filter NoteCitesScale: the notes read with no cache, a launch from
   the cache (decoded, then reconciled by dates), and one note changed, each timed */
struct NoteCitesScale {
  @Test func scale() throws {
    guard let sizes = ProcessInfo.processInfo.environment["NOTECITES_SCALE"] else { return }
    for n in sizes.split(separator: ",").compactMap({ Int($0) }) {
      let dir = FileManager.default.temporaryDirectory.appendingPathComponent("notecites-scale-\(n)")
      if !FileManager.default.fileExists(atPath: dir.appendingPathComponent("note\(n - 1).md").path) {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for i in 0..<n {
          let body = (0..<12).map { j in "Sentence \(j) of note \(i) says something about counterfactual recourse and loss functions" + (j % 4 == 0 ? " [@paper\(i % 500)]" : "") + "." }.joined(separator: " ")
          try "# Note \(i)\n\n\(body)\n\n- an item\n- another [@paper\((i * 7) % 500), p. \(i % 30)]\n".write(to: dir.appendingPathComponent("note\(i).md"), atomically: false, encoding: .utf8)
        }
      }
      func time(_ f: () throws -> Void) rethrows -> Double { let t = Date(); try f(); return Date().timeIntervalSince(t) * 1000 }
      var c = CitedIn()
      let first = time { c.reconcile(dir) }
      var data = Data()
      let save = try time { data = try JSONEncoder().encode(c) }
      var kept = CitedIn()
      let load = try time { kept = try JSONDecoder().decode(CitedIn.self, from: data) }
      let check = time { kept.reconcile(dir) }
      try "# Note 3\n\nNow [@paper9].".write(to: dir.appendingPathComponent("note3.md"), atomically: true, encoding: .utf8)
      let one = time { kept.reread(["note3.md"], in: dir) }
      let ask = time { _ = kept.citing("paper9") }
      print(String(format: "notecites %d notes: first read %.0f ms; cache %d KB written %.0f ms, read %.0f ms, checked by date %.0f ms; one note read again %.2f ms; one paper's notes %.2f ms (%d)",
                   n, first, data.count / 1024, save, load, check, one, ask, kept.citing("paper9").count))
    }
  }
}
