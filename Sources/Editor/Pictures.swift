/* a picture pasted or dropped into a note kept beside it, as Typora, MarkText, Zettlr and VS Code keep one, in a folder
   the app names; each part of the link percent-encoded where Markdown would misread it (a space, a bracket) */
import AppKit
import UniformTypeIdentifiers

package enum PictureIn { case data(Data), file(URL) }

package enum Pictures {
  package static func isImage(_ u: URL) -> Bool { u.isFileURL && (UTType(filenameExtension: u.pathExtension)?.conforms(to: .image) ?? false) }

  package static func stamp(_ d: Date = Date()) -> String {
    let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyyMMdd-HHmmss"
    return f.string(from: d)
  }

  package static func free(_ name: String, in dir: URL) -> URL {
    let fm = FileManager.default, ext = (name as NSString).pathExtension, stem = (name as NSString).deletingPathExtension
    var url = dir.appendingPathComponent(name), n = 1
    while fm.fileExists(atPath: url.path) {
      url = dir.appendingPathComponent(ext.isEmpty ? "\(stem)-\(n)" : "\(stem)-\(n).\(ext)"); n += 1
    }
    return url
  }

  /// `pasted`: the name for a picture's data, the note's and the time.
  package static func keep(_ item: PictureIn, in dir: URL, pasted: String) throws -> URL {
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    switch item {
    case .data(let data):
      let png = NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]) ?? data
      let url = free("\(pasted).png", in: dir)
      try png.write(to: url, options: .atomic)
      return url
    case .file(let src):
      if src.deletingLastPathComponent().standardizedFileURL == dir.standardizedFileURL { return src }
      let url = free(src.lastPathComponent, in: dir)
      try FileManager.default.copyItem(at: src, to: url)
      return url
    }
  }

  package static func link(_ file: URL, from noteDir: URL) -> String {
    let base = noteDir.standardizedFileURL.path, path = file.standardizedFileURL.path
    let parts: [String] = path.hasPrefix(base + "/") ? String(path.dropFirst(base.count + 1)).components(separatedBy: "/") : path.components(separatedBy: "/")
    var allowed = CharacterSet.urlPathAllowed; allowed.remove(charactersIn: "()[]<> ")
    let encoded = parts.map { $0.addingPercentEncoding(withAllowedCharacters: allowed) ?? $0 }
    return encoded.joined(separator: "/")
  }

  /// A picture copied from a page often comes with its address, which is not words to paste.
  package static func read(_ pb: NSPasteboard) -> [PictureIn] {
    let urls = (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    let files = urls.filter(isImage)
    if !files.isEmpty { return files.map { .file($0) } }
    if !urls.isEmpty { return [] }
    let words = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let isAddress = !words.contains(" ") && words.contains("://")
    guard words.isEmpty || isAddress else { return [] }
    for t in [NSPasteboard.PasteboardType.png, .tiff] { if let d = pb.data(forType: t) { return [.data(d)] } }
    return []
  }
}

extension LiveTextView {
  /* false: no picture here, and the paste or drop is the text view's own */
  package func insertPictures(from pb: NSPasteboard, at index: Int?) -> Bool {
    guard let keep = keepPicture else { return false }
    let items = Pictures.read(pb)
    guard !items.isEmpty else { return false }
    let links = items.compactMap(keep)
    guard !links.isEmpty else { NSSound.beep(); return true }   /* refused, said by the app */
    if let index { setSelectedRange(NSRange(location: min(index, (string as NSString).length), length: 0)) }
    let at = selectedRange(), ns = string as NSString
    /* a paragraph of its own, which makes it a figure: a picture line straight after words goes on in their paragraph */
    let line = ns.lineRange(for: NSRange(location: at.location, length: 0))
    func words(_ r: NSRange) -> Bool { !ns.substring(with: r).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    let before = words(NSRange(location: line.location, length: at.location - line.location)) ? "\n\n"
      : line.location > 0 && words(ns.lineRange(for: NSRange(location: line.location - 1, length: 0))) ? "\n" : ""
    let after = words(NSRange(location: NSMaxRange(at), length: NSMaxRange(line) - NSMaxRange(at))) ? "\n" : ""
    let text = before + links.map { "![](\($0))" }.joined(separator: "\n") + after
    insertText(text, replacementRange: at)
    return true
  }
}
