/* a tag's papers, or every paper, written as a.bib where a LaTeX project reads it, and again whenever one of them
   changes. A copy, never read back. A file is written only if it is missing or starts with the marker line, so one of
   the person's own is never written over */
import Foundation
import CommonRules

public enum Bibliography {
  public static let marker = "% Written by Capsule Papers"

  /* `tag`: nil for every paper */
  public static func text(tag: String?, papers: [Paper]) -> String {
    let what = tag.map { "the papers tagged \($0)" } ?? "every paper in the library"
    return marker + ": \(what), from each paper's own .bib.\n"
      + "% Change a paper in Papers or in its own .bib, never here: this file is written again whenever one changes.\n\n"
      + papers.sorted { $0.key < $1.key }.map(\.shared).joined(separator: "\n")
  }

  public enum Written: Equatable { case written, unchanged, notOurs, failed }

  /* written in place, not atomically: a sandboxed Papers may write the file it was given in the save panel, not a new
     one beside it. Read-only once written, so an editor warns before it is changed */
  public static func write(_ text: String, to url: URL) -> Written {
    let fm = FileManager.default
    let data = Data(text.utf8)
    if let old = try? Data(contentsOf: url) {
      if old == data { return .unchanged }
      guard old.starts(with: Data(marker.utf8)) else { return .notOurs }
      try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
    }
    guard (try? data.write(to: url)) != nil else { return .failed }
    try? fm.setAttributes([.posixPermissions: 0o444], ofItemAtPath: url.path)
    return .written
  }

  /* a tag renamed or removed, with the tags inside it */
  public static func renamed(_ tag: String?, from old: String, to new: String) -> String? { tag.flatMap { TagName.moved($0, from: old, to: new) } }
  public static func removed(_ tag: String?, _ gone: String) -> Bool { tag.map { TagName.within($0, gone) } ?? false }
}

extension Library {
  /* a nested tag's papers included */
  public func papers(for tag: String?) -> [Paper] {
    guard let tag else { return papers }
    return papers.filter { $0.carries(tag) }
  }
}
