/* the bibliographies this Mac keeps for the open library (Bibliography.swift): each a tag's papers, or every paper, at
   a file picked in the save panel and kept as a security-scoped bookmark in Papers' settings, by library: a sandboxed
   Papers may write only the file it was given, and a bookmark is this Mac's */
import AppKit
import CommonRules
import PapersCore

@MainActor @Observable final class Bibliographies {
  struct Kept: Codable, Equatable {
    var tag: String?   /* nil: every paper */
    var bookmark: Data
    var path: String   /* ~ for the home folder: where a bookmark no longer resolves, and as shown */
  }

  private(set) var kept: [Kept] = []

  @ObservationIgnored private let library: Library
  @ObservationIgnored private let notices: Notices
  @ObservationIgnored private var files: [String: URL] = [:]
  /* said once until the file is written again */
  @ObservationIgnored private var refused: Set<String> = []
  @ObservationIgnored private let queue = DispatchQueue(label: "papers.bibliography")
  /* the library's first read written whole: a file may be behind papers changed while Papers was closed */
  @ObservationIgnored private var first = true
  private static let defaultsKey = "bibliographies"

  init(library: Library, notices: Notices) {
    self.library = library
    self.notices = notices
    kept = stored
    for k in kept { files[Self.id(k.tag)] = Self.resolve(k) }
  }

  func close() {
    for u in files.values { u.stopAccessingSecurityScopedResource() }
    files = [:]
  }

  func kept(for tag: String?) -> Kept? { kept.first { $0.tag == tag } }

  /* written first: a bookmark is made only of a file that exists */
  func keep(_ tag: String?, at url: URL) {
    let r = Bibliography.write(Bibliography.text(tag: tag, papers: library.papers(for: tag)), to: url)
    guard r == .written || r == .unchanged, let data = Self.bookmark(url) else {
      say(r == .notOurs ? .notOurs : .failed, url)
      return
    }
    stop(tag)
    kept.append(Kept(tag: tag, bookmark: data, path: Library.abbreviate(url)))
    files[Self.id(tag)] = url
    stored = kept
  }

  func stop(_ tag: String?) {
    files.removeValue(forKey: Self.id(tag))?.stopAccessingSecurityScopedResource()
    refused.remove(Self.id(tag))
    kept.removeAll { $0.tag == tag }
    stored = kept
  }

  func showInFinder(_ tag: String?) {
    guard let u = files[Self.id(tag)] ?? kept(for: tag).map({ Self.expand($0.path) }) else { return }
    NSWorkspace.shared.activateFileViewerSelecting([u])
  }

  /* moved with the tag at once: a bibliography is never written empty, so none is written for the new name until its
     papers carry it */
  func renamed(from old: String, to new: String) {
    var moved = false
    for i in kept.indices {
      guard let t = Bibliography.renamed(kept[i].tag, from: old, to: new) else { continue }
      if let u = files.removeValue(forKey: Self.id(kept[i].tag)) { files[Self.id(t)] = u }
      kept[i].tag = t
      moved = true
    }
    if moved { stored = kept }
  }

  func removed(_ tag: String) {
    for k in kept where Bibliography.removed(k.tag, tag) { stop(k.tag) }
  }

  /* `touching`: the tags of the only papers that changed, as they were and are, with the tags they are inside; nil, any
     may have. Every paper's bibliography is touched by any change */
  func write(touching: Set<String>?) {
    let touching = first ? nil : touching
    first = false
    for k in kept where touching.map({ t in k.tag.map { tag in t.contains { TagName.within($0, tag) } } ?? true }) ?? true {
      let id = Self.id(k.tag)
      let papers = library.papers(for: k.tag), tag = k.tag
      guard !papers.isEmpty else { continue }
      let url = files[id] ?? Self.expand(k.path)
      /* every paper's entry: about 90 ms at 20,000 papers, made off the main thread */
      queue.async {
        let r = Bibliography.write(Bibliography.text(tag: tag, papers: papers), to: url)
        DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in
          guard let self, self.kept(for: tag) != nil else { return }
          if r == .written || r == .unchanged { self.refused.remove(id) } else if self.refused.insert(id).inserted { self.say(r, url) }
        } }
      }
    }
  }

  private func say(_ r: Bibliography.Written, _ url: URL) {
    let place = Library.abbreviate(url.deletingLastPathComponent()), name = url.lastPathComponent
    notices.fail(String(localized: "Couldn’t keep the bibliography"),
                 [r == .notOurs ? String(localized: "\(name) in \(place) was not written by Papers, so it was left alone. Keep the bibliography under another name.")
                                : String(localized: "\(name) in \(place) could not be written. Choose Keep It Somewhere Else… on the tag.")])
  }

   // ---------- kept in the settings ----------

  private static func id(_ tag: String?) -> String { tag ?? "" }

  private var stored: [Kept] {
    get {
      let all = UserDefaults.standard.dictionary(forKey: Self.defaultsKey) as? [String: Data] ?? [:]
      return all[library.root.standardizedFileURL.path].flatMap { try? JSONDecoder().decode([Kept].self, from: $0) } ?? []
    }
    set {
      var all = UserDefaults.standard.dictionary(forKey: Self.defaultsKey) as? [String: Data] ?? [:]
      all[library.root.standardizedFileURL.path] = newValue.isEmpty ? nil : try? JSONEncoder().encode(newValue)
      UserDefaults.standard.set(all, forKey: Self.defaultsKey)
    }
  }

  /* a security-scoped bookmark of a file opens it for writing, which the file written read-only refuses ("Could not
     open() the item"); resolving one does not */
  private static func bookmark(_ url: URL) -> Data? {
    let fm = FileManager.default
    try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
    defer { try? fm.setAttributes([.posixPermissions: 0o444], ofItemAtPath: url.path) }
    return try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
  }

  /* opened for as long as the library is: a sandboxed Papers reaches the file only through it */
  private static func resolve(_ k: Kept) -> URL? {
    var stale = false
    guard let u = try? URL(resolvingBookmarkData: k.bookmark, options: [.withSecurityScope, .withoutUI, .withoutMounting], bookmarkDataIsStale: &stale) else { return nil }
    _ = u.startAccessingSecurityScopedResource()
    return u
  }

  private static func expand(_ path: String) -> URL { URL(fileURLWithPath: (path as NSString).expandingTildeInPath) }
}
