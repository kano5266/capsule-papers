/* a picture pasted or dropped into a note kept beside it, as Typora, MarkText, Zettlr and VS Code keep one, in a folder
   the app names; each part of the link percent-encoded where Markdown would misread it (a space, a bracket) */
import AppKit
import UniformTypeIdentifiers

enum PictureIn { case data(Data), file(URL) }

enum Pictures {
  static func isImage(_ u: URL) -> Bool { u.isFileURL && (UTType(filenameExtension: u.pathExtension)?.conforms(to: .image) ?? false) }

  static func stamp(_ d: Date = Date()) -> String {
    let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyyMMdd-HHmmss"
    return f.string(from: d)
  }

  static func free(_ name: String, in dir: URL) -> URL {
    let fm = FileManager.default, ext = (name as NSString).pathExtension, stem = (name as NSString).deletingPathExtension
    var url = dir.appendingPathComponent(name), n = 1
    while fm.fileExists(atPath: url.path) {
      url = dir.appendingPathComponent(ext.isEmpty ? "\(stem)-\(n)" : "\(stem)-\(n).\(ext)"); n += 1
    }
    return url
  }

  /// `pasted`: the name for a picture's data, the note's and the time.
  static func keep(_ item: PictureIn, in dir: URL, pasted: String) throws -> URL {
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

  static func link(_ file: URL, from noteDir: URL) -> String {
    let base = noteDir.standardizedFileURL.path, path = file.standardizedFileURL.path
    let parts: [String] = path.hasPrefix(base + "/") ? String(path.dropFirst(base.count + 1)).components(separatedBy: "/") : path.components(separatedBy: "/")
    var allowed = CharacterSet.urlPathAllowed; allowed.remove(charactersIn: "()[]<> ")
    let encoded = parts.map { $0.addingPercentEncoding(withAllowedCharacters: allowed) ?? $0 }
    return encoded.joined(separator: "/")
  }

  /// A picture copied from a page often comes with its address, which is not words to paste.
  static func read(_ pb: NSPasteboard) -> [PictureIn] {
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
  func insertPictures(from pb: NSPasteboard, at index: Int?) -> Bool {
    guard let keep = keepPicture else { return false }
    let items = Pictures.read(pb)
    guard !items.isEmpty else { return false }
    let links = items.compactMap(keep)
    guard !links.isEmpty else { NSSound.beep(); return true }   /* refused, said by the app */
    if let index { setSelectedRange(NSRange(location: min(index, (string as NSString).length), length: 0)) }
    let at = selectedRange(), ns = string as NSString
    let before = at.location > 0 && ns.character(at: at.location - 1) != 10 ? "\n" : ""   /* a picture on a line of its own */
    let text = before + links.map { "![](\($0))" }.joined(separator: "\n")
    insertText(text, replacementRange: at)
    return true
  }
}
