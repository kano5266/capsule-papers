/* one JavaScriptCore context, with no page, holding vim.js and adapter.js; every view shares it, as every editor on a
   page shares one vim */
import AppKit
import JavaScriptCore

final class VimEngine {
  static let shared = VimEngine()

  let context: JSContext
  private(set) var codeMirror: JSValue!
  var lastError: String?
  private var reporting = false
  private var timers: [Int: Timer] = [:]
  private var nextTimer = 1

  /// CAPSULE_VIM_ENGINE=js in the environment: views attaching vim run vim.js.
  static func install() {
    VimTextView.usesSwiftEngine = ProcessInfo.processInfo.environment["CAPSULE_VIM_ENGINE"] != "js"
  }

  private init() {
    context = JSContext()!
    context.name = "Plain vim"
    context.exceptionHandler = { [unowned self] _, exception in
      /* toString runs JavaScript, and a throw there calls this handler again: a recursion seen to overflow the stack */
      guard !self.reporting else { return }
      self.reporting = true
      defer { self.reporting = false }
      let message = exception?.toString() ?? "?"
      let stack = exception?.objectForKeyedSubscript("stack")?.toString() ?? ""
      self.lastError = message
      FileHandle.standardError.write("JavaScript: \(message)\n\(stack)\n".data(using: .utf8)!)
    }
    let native = JSValue(newObjectIn: context)!
    func lend(_ name: String, _ block: Any) { native.setObject(block, forKeyedSubscript: name as NSString) }
    lend("timer", { [unowned self] (fn: JSValue, ms: Double) -> Int in self.setTimer(fn, ms) } as @convention(block) (JSValue, Double) -> Int)
    lend("cancelTimer", { [unowned self] (id: Int) in self.cancelTimer(id) } as @convention(block) (Int) -> Void)
    lend("clipboardWrite", { (text: String) in
      VimTextView.pasteboard.clearContents()
      VimTextView.pasteboard.setString(text, forType: .string)
    } as @convention(block) (String) -> Void)
    lend("clipboardRead", { () -> String in VimTextView.pasteboard.string(forType: .string) ?? "" } as @convention(block) () -> String)
    lend("log", { (text: String) in print(text) } as @convention(block) (String) -> Void)
    context.setObject(native, forKeyedSubscript: "__native" as NSString)
    // vim.js is an ES module, and JavaScriptCore evaluates a script: the export keyword is taken off as it is read
    let vim = VimEngine.resource("vim").replacingOccurrences(of: "\nexport function initVim", with: "\nfunction initVim")
    context.evaluateScript(vim, withSourceURL: URL(fileURLWithPath: "vim.js"))
    context.evaluateScript(VimEngine.resource("adapter"), withSourceURL: URL(fileURLWithPath: "adapter.js"))
    codeMirror = context.objectForKeyedSubscript("CodeMirror")
  }

  /// From the bundle, or, for a binary run outside it, this source's folder.
  static func resource(_ name: String) -> String {
    var urls: [URL] = []
    if let url = Bundle.main.url(forResource: name, withExtension: "js") { urls.append(url) }
    urls.append(URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("\(name).js"))
    for url in urls { if let text = try? String(contentsOf: url, encoding: .utf8) { return text } }
    fatalError("\(name).js is missing from the app's resources")
  }

  func makeEditor(host: JSValue, options: [String: Any]) -> JSValue {
    codeMirror.invokeMethod("$make", withArguments: [host, options])
  }

  private func setTimer(_ fn: JSValue, _ ms: Double) -> Int {
    let id = nextTimer
    nextTimer += 1
    let timer = Timer(timeInterval: max(0, ms) / 1000, repeats: false) { [weak self] _ in
      self?.timers[id] = nil
      fn.call(withArguments: [])
    }
    RunLoop.main.add(timer, forMode: .common)
    timers[id] = timer
    return id
  }

  private func cancelTimer(_ id: Int) {
    timers.removeValue(forKey: id)?.invalidate()
  }
}

/// adapter.js's CodeMirror.
final class JSVimDriver: VimDriver {
  let editor: JSValue
  init(_ editor: JSValue) { self.editor = editor }
  var engineEditor: AnyObject { editor }
  var uncaughtError: String? { VimEngine.shared.lastError }
  func clearError() { VimEngine.shared.lastError = nil }
  var followsVim: Bool { false }
  func ex(_ command: String) {
    VimEngine.shared.codeMirror.forProperty("Vim").invokeMethod("handleEx", withArguments: [editor, command])
  }
  func handleKey(_ event: [String: Any]) -> Bool { editor.invokeMethod("$handleKey", withArguments: [event])?.toBool() ?? false }
  func promptKey(_ type: String, _ event: [String: Any], _ value: String) -> Bool {
    editor.invokeMethod("$promptKey", withArguments: [type, event, value])?.toBool() ?? false
  }
  func applyChange(_ from: Int, _ removed: Int, _ text: String, _ origin: String) {
    editor.invokeMethod("$applyChange", withArguments: [from, removed, text, origin])
  }
  func commit(_ text: String) { editor.invokeMethod("$commit", withArguments: [text]) }
  func nativeSelection(_ flat: [Int]) { editor.invokeMethod("$nativeSelection", withArguments: [flat]) }
  func flush() { _ = editor.invokeMethod("$flush", withArguments: []) }
  func setCursor(_ line: Int, _ ch: Int) { editor.invokeMethod("setCursor", withArguments: [line, ch]) }
  var cursor: (line: Int, ch: Int) {
    let pos = editor.invokeMethod("getCursor", withArguments: [])!
    return (Int(pos.forProperty("line").toInt32()), Int(pos.forProperty("ch").toInt32()))
  }
}

extension VimTextView {
  /// false: views attaching vim from now on run vim.js.
  static var usesSwiftEngine: Bool {
    get { makeDriver == nil }
    set {
      makeDriver = newValue ? nil : { view, options in
        JSVimDriver(VimEngine.shared.makeEditor(host: view.makeHost(), options: options))
      }
      setDriverOption = newValue ? nil : { name, value in
        VimEngine.shared.context.evaluateScript("CodeMirror.Vim.setOption('\(name)', \(value))")
      }
    }
  }

  fileprivate func makeHost() -> JSValue {
    let host = JSValue(newObjectIn: VimEngine.shared.context)!
    func lend(_ name: String, _ block: Any) { host.setObject(block, forKeyedSubscript: name as NSString) }
    lend("text", { [weak self] () -> String in self?.string ?? "" } as @convention(block) () -> String)
    lend("replace", { [weak self] (from: Int, to: Int, text: String) in self?.engineReplace(from, to, text) }
         as @convention(block) (Int, Int, String) -> Void)
    lend("setSelections", { [weak self] (flat: [Any], primary: Int) in self?.engineSelect(flat, primary) }
         as @convention(block) ([Any], Int) -> Void)
    lend("coords", { [weak self] (offset: Int) -> [Double] in
      guard let r = self?.caretRect(offset) else { return [0, 0, 0] }
      return [r.minX, r.minY, r.maxY]
    } as @convention(block) (Int) -> [Double])
    lend("offsetAt", { [weak self] (x: Double, y: Double) -> Int in self?.offset(at: NSPoint(x: x, y: y)) ?? 0 }
         as @convention(block) (Double, Double) -> Int)
    lend("lineHeight", { [weak self] () -> Double in Double(self?.textLineHeight ?? 16) } as @convention(block) () -> Double)
    lend("scrollInfo", { [weak self] () -> [Double] in self?.scrollInfo() ?? [0, 0, 0, 0, 0, 0] } as @convention(block) () -> [Double])
    lend("scrollTo", { [weak self] (x: Double, y: Double) in self?.engineScroll(x, y) } as @convention(block) (Double, Double) -> Void)
    lend("scrollToOffset", { [weak self] (offset: Int, margin: Double) in
      guard let self else { return }
      self.engine { self.reveal(range: NSRange(location: offset, length: 0), margin: CGFloat(margin)) }
    } as @convention(block) (Int, Double) -> Void)
    lend("undo", { [weak self] in self?.engine { self?.vimUndo.undo() } } as @convention(block) () -> Void)
    lend("redo", { [weak self] in self?.engine { self?.vimUndo.redo() } } as @convention(block) () -> Void)
    lend("highlight", { [weak self] (flat: [Any]) in self?.highlightMatches(flat) } as @convention(block) ([Any]) -> Void)
    lend("openPrompt", { [weak self] (prefix: String, value: String, description: String) in
      self?.chrome?.vimOpenPrompt(prefix: prefix, value: value, description: description)
    } as @convention(block) (String, String, String) -> Void)
    lend("setPromptValue", { [weak self] (value: String) in self?.chrome?.vimSetPromptValue(value) } as @convention(block) (String) -> Void)
    lend("closePrompt", { [weak self] in self?.chrome?.vimClosePrompt() } as @convention(block) () -> Void)
    lend("message", { [weak self] (text: String, duration: Double) in self?.chrome?.vimMessage(text, duration: duration) }
         as @convention(block) (String, Double) -> Void)
    lend("status", { [weak self] (mode: String, keys: String, cursor: Int, style: String) in
      self?.engineStatus(mode: mode, keys: keys, cursor: cursor, style: style)
    } as @convention(block) (String, String, Int, String) -> Void)
    lend("setSize", { [weak self] (width: Double, height: Double) in self?.engineSetSize(width, height) }
         as @convention(block) (Double, Double) -> Void)
    lend("save", { [weak self] in self?.chrome?.vimSave() } as @convention(block) () -> Void)
    lend("focus", { [weak self] in self?.engineFocus() } as @convention(block) () -> Void)
    return host
  }
}
