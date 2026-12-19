import AppKit
import SwiftUI
import CommonRules
import PapersCore

extension Shelf {
  /* each tag's phrases written by Apple's model where they are due, never over phrases written by hand; written as no
     step of the user's, so nothing to undo */
  /* `only`: the tags an edit touched; nil, every tag */
  func writePhrases(only: Set<String>? = nil) {
    guard !writingPhrases, TagWords.available else { return }
    let due = TagWords.due(library.info, papers: library.papers, only: only)
    guard !due.isEmpty else { return }
    writingPhrases = true
    Task {
      for (t, examples) in due {
        let phrases = await TagWords.write(t, examples: examples)
        var i = library.info
        guard var kept = i.tags[t], kept.byHand != true else { continue }   /* renamed, removed or written by hand meanwhile */
        kept.phrases = phrases; kept.from = examples.map(\.key)
        i.tags[t] = kept
        write(i)
      }
      writingPhrases = false
      reload()
    }
  }

  /* what the rules read of a paper: a tagged paper's words and tags; an untagged one is none of it */
  nonisolated static func rulesSignature(_ p: Paper) -> String? {
    p.tags.isEmpty ? nil : [p.entry["title"] ?? "", p.entry["abstract"] ?? "", p.entry["keywords"] ?? "", p.tags.joined(separator: ",")].joined(separator: "\u{1}")
  }
  nonisolated static func rulesSignatures(_ papers: [Paper]) -> [String: String] {
    var s: [String: String] = [:]
    for p in papers { if let r = rulesSignature(p) { s[p.key] = r } }
    return s
  }

  /// The rules made again only when what they read changed: `changed`, the papers read again by name; nil, read whole.
  func makeRules(changed: Set<String>? = nil) {
    /* what the rules read of the tags: which there are and their words, not a tag's colour or place */
    let tags = allTags, words = Dictionary(uniqueKeysWithValues: tags.map { ($0, library.info.tags[$0]?.words ?? Suggest.Words()) })
    if var f = rulesFrom, f.tags == tags, f.words == words {
      if let changed {
        var moved = false
        for k in changed {
          let s = library.paper(k).flatMap(Self.rulesSignature)
          if f.papers[k] != s { f.papers[k] = s; moved = true }
        }
        rulesFrom = f
        guard moved else { return }
      } else {
        let all = Self.rulesSignatures(library.papers)
        guard all != f.papers else { return }
        f.papers = all; rulesFrom = f
      }
    } else {
      rulesFrom = (Self.rulesSignatures(library.papers), tags, words)
    }
    rulesAsked += 1
    guard !makingRules else { rulesAgain = true; return }
    buildRules()
  }
  /* one making at a time: else each change began another making beside the others, several of the whole library at once */
  private func buildRules() {
    makingRules = true; rulesAgain = false
    let asked = rulesAsked, papers = library.papers, all = rulesFrom?.tags ?? allTags, words = rulesFrom?.words ?? [:]
    Task.detached(priority: .utility) {
      let r = FileWork.time("rules.make", papers.count) { Suggest.Rules(papers: papers, tags: all, words: words) }
      await MainActor.run {
        self.makingRules = false
        if self.rulesAsked == asked { self.offeredKept = [:]; self.rules = r }
        if self.rulesAgain { self.buildRules() }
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
    setTag(t, !ps.allSatisfy { $0.tags.contains(t) })
    return true
  }
  /* on the chosen papers */
  func setTag(_ t: String, _ on: Bool) {
    let ps = chosen.compactMap { library.paper($0) }
    guard !ps.isEmpty else { return }
    edit(on ? "Add Tag" : "Remove Tag", ps) { p in p.tags = on ? (p.tags.contains(t) ? p.tags : p.tags + [t]) : p.tags.filter { $0 != t } }
  }
  func pin(_ tag: String, _ on: Bool) { change(on ? "Pin Tag" : "Unpin Tag") { $0.tags[tag, default: .init()].pinned = on ? true : nil } }

  func newTag(_ name: String) {
    let t = TagName.clean(name)
    guard !t.isEmpty, !allTags.contains(t) else { return }
    change { _ = $0.register([t]) }
  }
  /* nil when none was taken: empty, or the same */
  @discardableResult func renameTag(_ old: String, _ new: String) -> String? {
    let new = TagName.clean(new)
    guard !new.isEmpty, new != old else { return nil }
    bibliographies.renamed(from: old, to: new)
    undoableOnWorker("Rename Tag", tagged(old), { library in try library.renameTag(old, to: new) }) { [weak self] error in
      self?.notices.fail(String(localized: "Couldn’t rename the tag"), [String(localized: "The tag could not be renamed: \(error.localizedDescription)")])
    }
    return new
  }
  func removeTag(_ tag: String) {
    bibliographies.removed(tag)
    undoableOnWorker("Remove Tag", tagged(tag), { library in _ = try? library.removeTag(tag) })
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
