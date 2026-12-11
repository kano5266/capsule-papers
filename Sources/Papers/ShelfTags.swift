import AppKit
import SwiftUI
import CommonRules
import PapersCore

extension Shelf {
  /* each tag's phrases written by Apple's model where they are due, never over phrases written by hand; written as no
     step of the user's, so nothing to undo */
  func writePhrases() {
    guard !writingPhrases, TagWords.available else { return }
    let due = TagWords.due(library.info, papers: library.papers)
    guard !due.isEmpty else { return }
    writingPhrases = true
    Task {
      for (t, examples) in due {
        let phrases = await TagWords.write(t, examples: examples)
        var i = library.info
        guard var kept = i.tags[t], kept.byHand != true else { continue }   /* renamed, removed or written by hand meanwhile */
        kept.phrases = phrases; kept.from = examples.map(\.key)
        i.tags[t] = kept
        try? library.save(i)   /* read back by the folder's watcher, as any change to the library */
      }
      writingPhrases = false
    }
  }

  /* one making at a time: else each change began another making beside the others, several of the whole library at once */
  func makeRules() {
    let papers = library.papers, tags = library.info.tags
    if let f = rulesFrom, f.papers == papers, f.tags == tags { return }
    guard !makingRules else { rulesAgain = true; return }
    rulesFrom = (papers, tags)
    makingRules = true; rulesAgain = false
    let all = allTags, words = Dictionary(uniqueKeysWithValues: all.map { ($0, tags[$0]?.words ?? Suggest.Words()) })
    Task.detached(priority: .utility) {
      let r = Suggest.Rules(papers: papers, tags: all, words: words)
      await MainActor.run {
        self.makingRules = false
        if self.rulesFrom?.papers == papers, self.rulesFrom?.tags == tags { self.rules = r; self.offeredKept = [:]; self.objectWillChange.send() }
        if self.rulesAgain { self.makeRules() }
      }
    }
  }
  func offered(_ p: Paper) -> [Suggest.Suggestion] {
    guard let rules else { return [] }
    let declined = info.declined(for: p.key)
    if let k = offeredKept[p.key], k.paper == p, k.declined == declined { return k.offered }
    let o = rules.suggestions(for: p, declined: declined)
    offeredKept[p.key] = (p, declined, o)
    return o
  }
  /* never offered to it again */
  func decline(_ tag: String, for key: String) { change("Decline Tag") { $0.decline(tag, for: key) } }

  /* phrases nil: as they were */
  func setPhrases(_ tag: String, _ phrases: [String]?, suggest: Bool) {
    change("Edit Phrases") { i in
      var t = i.tags[tag] ?? LibraryInfo.Tag()
      if let phrases { t.phrases = phrases; t.byHand = true; t.from = nil }
      t.suggest = suggest ? nil : false
      i.tags[tag] = t
    }
  }
  func writeAgain(_ tag: String) {
    change("Write Phrases Again") { i in i.tags[tag]?.phrases = nil; i.tags[tag]?.byHand = nil; i.tags[tag]?.from = nil }
  }

  func setColor(_ tag: String, _ color: String?) { change { $0.tags[tag, default: .init()].color = color } }
  /* the Paper menu's check */
  func chosenAllHave(_ t: String) -> Bool {
    let ps = chosen.compactMap(paper)
    return !ps.isEmpty && ps.allSatisfy { $0.tags.contains(t) }
  }
  @discardableResult func toggleTag(_ t: String) -> Bool {
    let ps = chosen.compactMap { library.paper($0) }
    guard !ps.isEmpty else { return false }
    let off = ps.allSatisfy { $0.tags.contains(t) }
    edit(off ? "Remove Tag" : "Add Tag", ps) { p in p.tags = off ? p.tags.filter { $0 != t } : (p.tags.contains(t) ? p.tags : p.tags + [t]) }
    return true
  }
  func keepBibliography(_ tag: String?, at url: URL) {
    change { i in i.exports.removeAll { $0.tag == tag }; i.exports.append(.init(tag: tag, path: Library.abbreviate(url))) }
  }
  func stopKeeping(_ tag: String?) { change { $0.exports.removeAll { $0.tag == tag } } }
  func pin(_ tag: String, _ on: Bool) { change(on ? "Pin Tag" : "Unpin Tag") { $0.tags[tag, default: .init()].pinned = on ? true : nil } }

  func newTag(_ name: String) {
    let t = TagName.clean(name)
    guard !t.isEmpty else { return }
    change { _ = $0.register([t]) }
  }
  /* nil when none was taken: empty, or the same */
  @discardableResult func renameTag(_ old: String, _ new: String) -> String? {
    let new = TagName.clean(new)
    guard !new.isEmpty, new != old else { return nil }
    undoable("Rename Tag", tagged(old)) {
      do { try library.renameTag(old, to: new) } catch { notice = String(localized: "The tag could not be renamed: \(error.localizedDescription)") }
      reload()
    }
    return new
  }
  func removeTag(_ tag: String) {
    undoable("Remove Tag", tagged(tag)) { try? library.removeTag(tag); reload() }
  }
  func tagged(_ tag: String) -> [String] { papers.filter { $0.carries(tag) }.map(\.key) }
  func count(_ tag: String) -> Int { catalog.tagCounts[tag] ?? 0 }   /* a nested tag's papers included */

  func setTags(_ key: String, _ tags: [String]) {
    guard let p = library.paper(key) else { return }
    edit(tags.count < p.tags.count ? "Remove Tag" : "Add Tag", [p]) { $0.tags = tags }
  }

  /* sorted as the sidebar lists them, nested ones after their parent */
  var allTags: [String] { catalog.tagsKnown }
  /* the keys in a \cite, and a file's path in a paper's folder, as a file row is dragged (Shelf.pasteboardItem) */
  func droppedKeys(_ texts: [String]) -> [String] {
    var keys: [String] = []
    let folder = root.path + "/"
    for t in texts {
      if t.hasPrefix(folder), let k = t.dropFirst(folder.count).split(separator: "/").first.map(String.init), paper(k) != nil, !keys.contains(k) {
        keys.append(k)
        continue
      }
      let r = try? NSRegularExpression(pattern: #"\\[A-Za-z]+\{([^}]*)\}"#)
      for m in r?.matches(in: t, range: NSRange(t.startIndex..., in: t)) ?? [] {
        guard let g = Range(m.range(at: 1), in: t) else { continue }
        keys += t[g].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { paper($0) != nil && !keys.contains($0) }
      }
    }
    return keys
  }
  func addTag(_ t: String, to keys: [String]) {
    let ps = keys.compactMap { library.paper($0) }.filter { !$0.tags.contains(t) }
    guard !ps.isEmpty else { return }
    edit("Add Tag", ps) { $0.tags += [t] }
  }
}
