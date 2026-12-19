import AppKit
import SwiftUI
import CommonRules
import PapersCore

extension Shelf {
  func memoURL(_ p: Person) -> URL { library.memoURL(p) }
  /* empty: its file taken away; written to the file it was opened from if the person is gone meanwhile (their last
     paper removed), so what was typed is not lost. Written on the worker; `expecting` as for a note */
  func saveMemo(_ id: String, _ text: String, at file: URL, expecting: String? = nil, then: @escaping @MainActor (NoteKept) -> Void = { _ in }) {
    let p = person(id)
    onWorker([], { library -> NoteKept in
      if let expecting, let now = NoteKept.changed(file, expecting) { return now }
      if let p { try library.setMemo(text, of: p) } else if !text.isEmpty { try Data(text.utf8).write(to: file, options: .atomic) }
      return .written
    }) { [weak self] result in
      self?.reload()
      switch result {
      case .success(let kept): then(kept)
      case .failure(let error): then(.failed(writeFailure(error, file)))
      }
    }
  }
  func maybeTheirs(_ p: Person, from other: Person) -> [String] { other.papers.filter { !info.isNotTheirs($0, of: p.id) } }
  /* the papers given p's fuller name, so the two are one because the papers say so; the other's star and memo come
     along once none of their papers is left to them */
  func makeTheirs(_ keys: [String], _ p: Person, from other: Person) {
    let whole = Set(other.papers).isSubset(of: keys)
    undoable("Same Person", keys) {
      write(keys.compactMap { library.paper($0) }.map { paper in
        var paper = paper
        for f in ["author", "editor"] { if let v = paper.entry[f] { paper.entry[f] = People.renamed(v, other.id, to: p.written) } }
        return paper
      })
      if whole, other.starred { var i = library.info; i.star(people: [p.id], true); i.star(people: [other.id], false); write(i) }
      reload()
    }
    if whole, other.memo != nil, p.memo == nil {
      let from = memoURL(other), to = memoURL(p)
      onWorker([], { _ in try? FileManager.default.moveItem(at: from, to: to) }) { [weak self] _ in self?.reload() }
    }
  }
  func notTheirs(_ keys: [String], _ p: Person) { change("Not Theirs") { $0.notTheirs(keys, of: p.id) } }
  func withInitials(_ keys: [String]) -> [Paper] {
    keys.compactMap(paper).filter { p in BibTeX.names(p.entry["author"] ?? "").compactMap(People.parse).contains(where: People.initialsOnly) }
  }
  func completeNames(_ keys: [String], quietly: Bool = false) {
    let wanted = withInitials(keys).filter { $0.doi != nil || $0.arXiv != nil }
    guard !wanted.isEmpty else { if !quietly { notices.fail(String(localized: "No names to complete"), [String(localized: "No authors' names here are initials that a DOI or an arXiv id could complete.")]) }; return }
    Task {
      var changed: [(key: String, author: String)] = []
      for p in wanted {
        let other = p.doi != nil ? try? await Lookup.byDOI(p.doi!, added: ZoteroItem.today()) : try? await Lookup.byArXiv(p.arXiv!, added: ZoteroItem.today())
        guard let theirs = other?.entry["author"], let ours = p.entry["author"] else { continue }
        let done = People.completed(ours, from: theirs)
        if done != ours { changed.append((p.key, done)) }
      }
      guard !changed.isEmpty else { if !quietly { notices.fail(String(localized: "No fuller names were found.")) }; return }
      let write = {
        self.write(changed.compactMap { c in self.library.paper(c.key).map { var p = $0; p.entry["author"] = c.author; return p } })
        self.reload()
      }
      if quietly { write() } else { undoable("Complete Author Names", changed.map(\.key), write); notices.say(inflected("Names completed in ^[\(changed.count) paper](inflect: true)")) }
    }
  }
}
