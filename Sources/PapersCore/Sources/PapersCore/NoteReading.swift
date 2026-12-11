/* a paper's note as the desk's language reads it, in shapes the app draws natively: the note as it reads (NoteText) and
   its source told apart (NoteMarkup) */
import Foundation
import JavaScriptCore

public indirect enum NoteBlock: Equatable {
  case heading(Int, NoteLine)
  case para(NoteLine)
  case list(ordered: Bool, start: Int, items: [NoteItem])
  case quote([NoteBlock])
  case code(String, lang: String)
  case math(String)
  case rule
  case table(align: [NoteAlign], head: [NoteLine], rows: [[NoteLine]])
  case picture(alt: String, src: String)
}

/// done: nil for an item that is no task.
public struct NoteItem: Equatable {
  public var line: NoteLine
  public var done: Bool?
  public var blocks: [NoteBlock]
  public init(line: NoteLine, done: Bool? = nil, blocks: [NoteBlock]) {
    self.line = line; self.done = done; self.blocks = blocks
  }
}

public enum NoteAlign: Equatable { case none, leading, center, trailing }

public typealias NoteLine = [NoteRun]

public enum NoteRun: Equatable {
  case words(String, NoteStyle)
  case math(String, display: Bool)
}

/// highlight: a highlight's tone, "" the yellow.
public struct NoteStyle: Equatable {
  public var bold = false, italic = false, code = false, struck = false
  public var link: String? = nil
  public var highlight: String? = nil
  public init(bold: Bool = false, italic: Bool = false, code: Bool = false, struck: Bool = false, link: String? = nil,
              highlight: String? = nil) {
    self.bold = bold; self.italic = italic; self.code = code; self.struck = struck; self.link = link
    self.highlight = highlight
  }
}

public enum NoteMarkup {
  public enum Kind: Equatable { case heading(Int), bold, italic, code, math, link, highlight, mark }
  public struct Span: Equatable { public let range: NSRange; public let kind: Kind }
}

public enum NoteReading {
  /// What note-read.js is loaded after, as LiveRules loads them.
  public static let language = ["escape-html", "contract", "entities", "language"]

  /// nil when the context has no note-read.js.
  public static func blocks(_ text: String, in context: JSContext) -> [NoteBlock]? {
    call("blocks", text, context).flatMap(blocks(json:))
  }
  public static func spans(_ text: String, in context: JSContext) -> [NoteMarkup.Span]? {
    call("spans", text, context).flatMap(spans(json:))
  }
  private static func call(_ method: String, _ text: String, _ context: JSContext) -> String? {
    guard let note = context.objectForKeyedSubscript("__note"), note.isObject,
          let json = note.invokeMethod(method, withArguments: [text]), json.isString else { return nil }
    return json.toString()
  }

  /// The note unread: its paragraphs as written, for when the language could not be loaded.
  public static func plain(_ text: String) -> [NoteBlock] {
    text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n\n")
      .map { $0.trimmingCharacters(in: .newlines) }.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
      .map { .para([.words($0, NoteStyle())]) }
  }

  public static func blocks(json: String) -> [NoteBlock]? {
    guard let list = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: Any]] else { return nil }
    return blocks(list)
  }

  private static func blocks(_ list: [[String: Any]]) -> [NoteBlock] {
    list.compactMap { b -> NoteBlock? in
      switch b["t"] as? String {
      case "h": return .heading(b["level"] as? Int ?? 1, line(b["line"]))
      case "p": return .para(line(b["line"]))
      case "list":
        let items = (b["items"] as? [[String: Any]] ?? []).map { NoteItem(line: line($0["line"]), done: $0["done"] as? Bool, blocks: blocks($0["blocks"] as? [[String: Any]] ?? [])) }
        return .list(ordered: b["ordered"] as? Bool ?? false, start: b["start"] as? Int ?? 1, items: items)
      case "quote": return .quote(blocks(b["blocks"] as? [[String: Any]] ?? []))
      case "code": return .code(b["code"] as? String ?? "", lang: b["lang"] as? String ?? "")
      case "math": return .math(b["tex"] as? String ?? "")
      case "rule": return .rule
      case "img": return .picture(alt: b["alt"] as? String ?? "", src: b["src"] as? String ?? "")
      case "table":
        let align = (b["align"] as? [String] ?? []).map { a -> NoteAlign in a == "left" ? .leading : a == "center" ? .center : a == "right" ? .trailing : .none }
        return .table(align: align, head: (b["head"] as? [Any] ?? []).map(line), rows: (b["rows"] as? [[Any]] ?? []).map { $0.map(line) })
      default: return nil
      }
    }
  }

  private static func line(_ any: Any?) -> NoteLine {
    (any as? [[String: Any]] ?? []).compactMap { r in
      if let tex = r["m"] as? String { return .math(tex, display: (r["D"] as? Int ?? 0) != 0) }
      guard let s = r["s"] as? String else { return nil }
      return .words(s, NoteStyle(bold: r["b"] != nil, italic: r["i"] != nil, code: r["c"] != nil, struck: r["d"] != nil, link: r["u"] as? String, highlight: r["h"] as? String))
    }
  }

  public static func spans(json: String) -> [NoteMarkup.Span]? {
    guard let flat = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [Int], flat.count % 3 == 0 else { return nil }
    return stride(from: 0, to: flat.count, by: 3).compactMap { i in
      let kinds: [NoteMarkup.Kind] = [.mark, .bold, .italic, .code, .math, .link, .highlight]
      let k = flat[i + 2], kind: NoteMarkup.Kind? = k >= 10 ? .heading(k - 10) : k < kinds.count ? kinds[k] : nil
      return kind.map { NoteMarkup.Span(range: NSRange(location: flat[i], length: flat[i + 1] - flat[i]), kind: $0) }
    }
  }
}
