/* after vim-core's types.d.ts and the classes at the head of vim.js. Classes where JavaScript has objects, as the
   engine shares them and changes them in place; one Args for every command's arguments, as a JavaScript object takes
   any field. */
import Foundation

/// types.d.ts's MotionArgs, OperatorArgs, ActionArgs, SearchArgs and operatorMotionArgs: undefined is nil, and a Bool's
/// truthiness `== true`.
package final class Args {
  package var `repeat`: Int?
  package var forward: Bool?
  package var selectedCharacter: String?
  package var linewise: Bool?
  package var textObjectInner: Bool?
  package var sameLine: Bool?
  package var repeatOffset: Int?
  package var toJumplist: Bool?
  package var inclusive: Bool?
  package var wordEnd: Bool?
  package var toFirstChar: Bool?
  package var explicitRepeat: Bool?
  package var bigWord: Bool?
  package var repeatIsExplicit: Bool?
  package var noRepeat: Bool?
  package var fullLine: Bool?
  package var registerName: String?
  package var indentRight: Bool?
  package var toLower: Bool?
  package var shouldMoveCursor: Bool?
  package var lastSel: LastSel?
  package var keepCursor: Bool?
  package var head: Pos?
  package var position: String?
  package var backtrack: Bool?
  package var increase: Bool?
  package var after: Bool?
  package var matchIndent: Bool?
  package var isEdit: Bool?
  package var insertAt: String?
  package var blockwise: Bool?
  package var keepSpaces: Bool?
  package var replace: Bool?
  package var wholeWordOnly: Bool?
  package var querySrc: String?
  package var visualLine: Bool?

  package init(`repeat`: Int? = nil, forward: Bool? = nil, selectedCharacter: String? = nil, linewise: Bool? = nil,
              textObjectInner: Bool? = nil, sameLine: Bool? = nil, repeatOffset: Int? = nil, toJumplist: Bool? = nil,
              inclusive: Bool? = nil, wordEnd: Bool? = nil, toFirstChar: Bool? = nil, explicitRepeat: Bool? = nil,
              bigWord: Bool? = nil, repeatIsExplicit: Bool? = nil, noRepeat: Bool? = nil, fullLine: Bool? = nil,
              registerName: String? = nil, indentRight: Bool? = nil, toLower: Bool? = nil, shouldMoveCursor: Bool? = nil,
              lastSel: LastSel? = nil, keepCursor: Bool? = nil, head: Pos? = nil, position: String? = nil,
              backtrack: Bool? = nil, increase: Bool? = nil, after: Bool? = nil, matchIndent: Bool? = nil,
              isEdit: Bool? = nil, insertAt: String? = nil, blockwise: Bool? = nil, keepSpaces: Bool? = nil,
              replace: Bool? = nil, wholeWordOnly: Bool? = nil, querySrc: String? = nil, visualLine: Bool? = nil) {
    self.repeat = `repeat`; self.forward = forward; self.selectedCharacter = selectedCharacter; self.linewise = linewise
    self.textObjectInner = textObjectInner; self.sameLine = sameLine; self.repeatOffset = repeatOffset
    self.toJumplist = toJumplist; self.inclusive = inclusive; self.wordEnd = wordEnd; self.toFirstChar = toFirstChar
    self.explicitRepeat = explicitRepeat; self.bigWord = bigWord; self.repeatIsExplicit = repeatIsExplicit
    self.noRepeat = noRepeat; self.fullLine = fullLine; self.registerName = registerName; self.indentRight = indentRight
    self.toLower = toLower; self.shouldMoveCursor = shouldMoveCursor; self.lastSel = lastSel; self.keepCursor = keepCursor
    self.head = head; self.position = position; self.backtrack = backtrack; self.increase = increase; self.after = after
    self.matchIndent = matchIndent; self.isEdit = isEdit; self.insertAt = insertAt; self.blockwise = blockwise
    self.keepSpaces = keepSpaces; self.replace = replace; self.wholeWordOnly = wholeWordOnly; self.querySrc = querySrc
    self.visualLine = visualLine
  }
  /// Object.assign({}, args), as copyArgs.
  package func copy() -> Args {
    let a = Args()
    a.repeat = self.repeat; a.forward = forward; a.selectedCharacter = selectedCharacter; a.linewise = linewise
    a.textObjectInner = textObjectInner; a.sameLine = sameLine; a.repeatOffset = repeatOffset; a.toJumplist = toJumplist
    a.inclusive = inclusive; a.wordEnd = wordEnd; a.toFirstChar = toFirstChar; a.explicitRepeat = explicitRepeat
    a.bigWord = bigWord; a.repeatIsExplicit = repeatIsExplicit; a.noRepeat = noRepeat; a.fullLine = fullLine
    a.registerName = registerName; a.indentRight = indentRight; a.toLower = toLower; a.shouldMoveCursor = shouldMoveCursor
    a.lastSel = lastSel; a.keepCursor = keepCursor; a.head = head; a.position = position; a.backtrack = backtrack
    a.increase = increase; a.after = after; a.matchIndent = matchIndent; a.isEdit = isEdit; a.insertAt = insertAt
    a.blockwise = blockwise; a.keepSpaces = keepSpaces; a.replace = replace; a.wholeWordOnly = wholeWordOnly
    a.querySrc = querySrc; a.visualLine = visualLine
    return a
  }
}

/// OperatorArgs.lastSel, for an operator's repeat.
package final class LastSel {
  package var head: Pos, anchor: Pos
  package var visualLine: Bool, visualBlock: Bool
  package init(head: Pos, anchor: Pos, visualLine: Bool, visualBlock: Bool) {
    self.head = head; self.anchor = anchor; self.visualLine = visualLine; self.visualBlock = visualBlock
  }
}

/// vimKey; type is motion, operator, operatorMotion, action, search, ex, keyToKey, keyToEx or idle.
package final class KeyCommand {
  package var keys: String
  package var type: String
  package var context: String?
  package var motion: String?
  package var motionArgs: Args?
  package var `operator`: String?
  package var operatorArgs: Args?
  package var operatorMotionArgs: Args?
  package var action: String?
  package var actionArgs: Args?
  package var searchArgs: Args?
  package var toKeys: String?
  package var exArgs: ExParams?
  package var isEdit: Bool?
  package var interlaceInsertRepeat: Bool?
  package var exitVisualBlock: Bool?
  package var repeatOverride: Int?
  package var noremap: Bool?
  package var user: Bool?

  package init(keys: String, type: String, context: String? = nil, motion: String? = nil, motionArgs: Args? = nil,
              operator op: String? = nil, operatorArgs: Args? = nil, operatorMotionArgs: Args? = nil, action: String? = nil,
              actionArgs: Args? = nil, searchArgs: Args? = nil, toKeys: String? = nil, exArgs: ExParams? = nil,
              isEdit: Bool? = nil, interlaceInsertRepeat: Bool? = nil, exitVisualBlock: Bool? = nil,
              repeatOverride: Int? = nil, noremap: Bool? = nil, user: Bool? = nil) {
    self.keys = keys; self.type = type; self.context = context; self.motion = motion; self.motionArgs = motionArgs
    self.operator = op; self.operatorArgs = operatorArgs; self.operatorMotionArgs = operatorMotionArgs
    self.action = action; self.actionArgs = actionArgs; self.searchArgs = searchArgs; self.toKeys = toKeys
    self.exArgs = exArgs; self.isEdit = isEdit; self.interlaceInsertRepeat = interlaceInsertRepeat
    self.exitVisualBlock = exitVisualBlock; self.repeatOverride = repeatOverride; self.noremap = noremap; self.user = user
  }
  /// Object.assign({}, mapping).
  package func copy() -> KeyCommand {
    KeyCommand(keys: keys, type: type, context: context, motion: motion, motionArgs: motionArgs, operator: self.operator,
               operatorArgs: operatorArgs, operatorMotionArgs: operatorMotionArgs, action: action, actionArgs: actionArgs,
               searchArgs: searchArgs, toKeys: toKeys, exArgs: exArgs, isEdit: isEdit,
               interlaceInsertRepeat: interlaceInsertRepeat, exitVisualBlock: exitVisualBlock,
               repeatOverride: repeatOverride, noremap: noremap, user: user)
  }
}

package final class ExParams {
  package var commandName: String?
  package var argString: String?
  package var input: String?
  package var args: [String]?
  package var line: Int?
  package var lineEnd: Int?
  package var selectionLine: Int?
  package var selectionLineEnd: Int?
  package var setCfg: OptionScope?
  package var callback: (() -> Void)?
  package init(commandName: String? = nil, argString: String? = nil, input: String? = nil, args: [String]? = nil,
              line: Int? = nil, lineEnd: Int? = nil, selectionLine: Int? = nil, selectionLineEnd: Int? = nil,
              setCfg: OptionScope? = nil, callback: (() -> Void)? = nil) {
    self.commandName = commandName; self.argString = argString; self.input = input; self.args = args
    self.line = line; self.lineEnd = lineEnd; self.selectionLine = selectionLine; self.selectionLineEnd = selectionLineEnd
    self.setCfg = setCfg; self.callback = callback
  }
}

package final class ExCommandDefinition {
  package var name: String
  package var shortName: String?
  package var possiblyAsync: Bool?
  package var excludeFromCommandHistory: Bool?
  package var argDelimiter: String?
  package var type: String?
  package var toKeys: String?
  package var toInput: String?
  package var user: Bool?
  package var noremap: Bool?
  package init(name: String, shortName: String? = nil, possiblyAsync: Bool? = nil, excludeFromCommandHistory: Bool? = nil,
              argDelimiter: String? = nil, type: String? = nil, toKeys: String? = nil, toInput: String? = nil,
              user: Bool? = nil, noremap: Bool? = nil) {
    self.name = name; self.shortName = shortName; self.possiblyAsync = possiblyAsync
    self.excludeFromCommandHistory = excludeFromCommandHistory; self.argDelimiter = argDelimiter; self.type = type
    self.toKeys = toKeys; self.toInput = toInput; self.user = user; self.noremap = noremap
  }
}

/// :set's scope: local or global.
package struct OptionScope { package var scope: String?; package init(scope: String? = nil) { self.scope = scope } }

/// type: boolean, number or string. callback stands for the option: called with a value it sets it, without one it
/// reads it; with no editor, the global value.
package final class VimOption {
  package var type: String
  package var defaultValue: OptionValue?
  package var callback: ((OptionValue?, Editor?) -> OptionValue?)?
  package var value: OptionValue?
  package init(type: String, defaultValue: OptionValue?, callback: ((OptionValue?, Editor?) -> OptionValue?)?) {
    self.type = type; self.defaultValue = defaultValue; self.callback = callback
  }
}
/// A buffer-local option's value ({value}).
package final class OptionBox { package var value: OptionValue?; package init(_ value: OptionValue?) { self.value = value } }

/// The vim-mode-change event's {mode, subMode}.
package struct ModeChange { package let mode: String; package let subMode: String?
  package init(mode: String, subMode: String? = nil) { self.mode = mode; self.subMode = subMode } }

/// vim's selection in visual mode.
package final class Sel {
  package var anchor: Pos, head: Pos
  package init(anchor: Pos, head: Pos) { self.anchor = anchor; self.head = head }
}

/// For gv and '< '>.
package final class LastSelection {
  package var anchorMark: Marker, headMark: Marker
  package var visualLine: Bool, visualBlock: Bool, visualMode: Bool
  package var anchor: Pos, head: Pos
  package init(anchorMark: Marker, headMark: Marker, visualLine: Bool, visualBlock: Bool, visualMode: Bool, anchor: Pos, head: Pos) {
    self.anchorMark = anchorMark; self.headMark = headMark; self.visualLine = visualLine; self.visualBlock = visualBlock
    self.visualMode = visualMode; self.anchor = anchor; self.head = head
  }
}

/// A range for a text object, gn, or o in visual mode.
package enum MotionResult {
  case pos(Pos)
  case range(Pos, Pos)
}

package typealias MotionFn = (_ cm: Editor, _ head: Pos, _ motionArgs: Args, _ vim: VimState, _ inputState: InputState?) -> MotionResult?
package typealias OperatorFn = (_ cm: Editor, _ args: Args, _ ranges: [CMRange], _ oldAnchor: Pos, _ newHead: Pos?) -> Pos?
package typealias ActionFn = (_ cm: Editor, _ actionArgs: Args, _ vim: VimState) -> Void
package typealias ExFn = (_ cm: Editor, _ params: ExParams) -> Void

package final class InsertModeKey {
  package let keyName: String
  package let key: String
  package let ctrlKey: Bool, altKey: Bool, metaKey: Bool, shiftKey: Bool
  package init(_ keyName: String, _ e: KeyEvent) {
    self.keyName = keyName; key = e.key
    ctrlKey = e.ctrlKey; altKey = e.altKey; metaKey = e.metaKey; shiftKey = e.shiftKey
  }
}

/// textAt: a text and how far before the cursor it begins, vim.js's [string, number?].
package enum InsertChange {
  case key(InsertModeKey)
  case text(String)
  case textAt(String, Int?)
}

/// A reference, as a JavaScript array is: a record copied (createInsertModeChanges) shares its list, as in vim.js (the
/// x of `:normal Ax` recorded in a macro lands after the macro has taken its copy).
package final class InsertChanges {
  package var items: [InsertChange]
  package init(_ items: [InsertChange] = []) { self.items = items }
  package var count: Int { items.count }
  package func append(_ change: InsertChange) { items.append(change) }
  @discardableResult package func popLast() -> InsertChange? { items.popLast() }
}

package final class InsertModeChanges {
  package var changes: InsertChanges
  package var expectCursorActivityForChange: Bool
  package var visualBlock: Int?
  package var maybeReset: Bool?
  package var ignoreCount: Int?
  package var repeatOverride: Int?
  /// createInsertModeChanges(c): the same list as `c`'s.
  package init(_ c: InsertModeChanges? = nil) {
    changes = c?.changes ?? InsertChanges()
    expectCursorActivityForChange = c?.expectCursorActivityForChange ?? false
  }
}

/// For restoring what insert-mode key bindings typed over (ChangeQueue).
package final class ChangeQueue {
  package var removed: [String] = []
  package var inserted = ""
  package init() {}
}

package final class InputState {
  package var prefixRepeat: [String] = []
  package var motionRepeat: [String] = []
  package var `operator`: String?
  package var operatorArgs: Args?
  package var motion: String?
  package var motionArgs: Args?
  package var keyBuffer: [String] = []
  package var registerName: String?
  package var changeQueue: ChangeQueue?
  package var operatorShortcut: String?
  package var selectedCharacter: String?
  package var repeatOverride: Int?
  package var changeQueueList: [ChangeQueue?]?
  package init() {}
  package func pushRepeatDigit(_ n: String) {
    if self.operator == nil { prefixRepeat = prefixRepeat + [n] } else { motionRepeat = motionRepeat + [n] }
  }
  package func getRepeat() -> Int {
    var count = 0
    if !prefixRepeat.isEmpty || !motionRepeat.isEmpty {
      count = 1
      if !prefixRepeat.isEmpty { count *= parseInt(prefixRepeat.joined()) ?? 0 }
      if !motionRepeat.isEmpty {
        let (product, overflow) = count.multipliedReportingOverflow(by: parseInt(motionRepeat.joined()) ?? 0)
        count = overflow ? jsMaxInteger : min(product, jsMaxInteger)
      }
    }
    return count
  }
}

package class Register {
  package var keyBuffer: [String] = []
  package var insertModeChanges: [InsertModeChanges] = []
  package var searchQueries: [String] = []
  package var linewise = false
  package var blockwise = false
  package init(_ text: String? = nil, _ linewise: Bool? = nil, _ blockwise: Bool? = nil) {
    clear()
    keyBuffer = [text ?? ""]
    self.linewise = linewise ?? false
    self.blockwise = blockwise ?? false
  }
  package func setText(_ text: String? = nil, _ linewise: Bool? = nil, _ blockwise: Bool? = nil) {
    keyBuffer = [text ?? ""]
    self.linewise = linewise ?? false
    self.blockwise = blockwise ?? false
  }
  package func pushText(_ text: String, _ linewise: Bool? = nil) {
    if linewise == true {
      if !self.linewise { keyBuffer.append("\n") }
      self.linewise = true
    }
    keyBuffer.append(text)
  }
  package func pushInsertModeChanges(_ changes: InsertModeChanges) { insertModeChanges.append(InsertModeChanges(changes)) }
  package func pushSearchQuery(_ query: String) { searchQueries.append(query) }
  package func clear() {
    keyBuffer = []
    insertModeChanges = []
    searchQueries = []
    linewise = false
  }
  package func toString() -> String { keyBuffer.joined() }
}

/// The unnamed register always holds what the last used register holds.
package final class RegisterController {
  package var registers: JSObject<Register>
  package var unnamedRegister: Register
  package unowned let vim: Vim
  package init(_ registers: JSObject<Register>, _ vim: Vim) {
    self.vim = vim
    var r = registers
    unnamedRegister = Register()
    r["\""] = unnamedRegister
    r["."] = Register()
    r[":"] = Register()
    r["/"] = Register()
    r["+"] = Register()
    self.registers = r
  }
  package func pushText(_ registerName: String?, _ op: String, _ textIn: String, _ linewise: Bool? = nil, _ blockwise: Bool? = nil) {
    /* the black hole register */
    if registerName == "_" { return }
    var text = textIn
    if linewise == true && text.charAt(text.length - 1) != "\n" { text += "\n" }
    /* an uppercase name is its lowercase register, appended to */
    let register = isValidRegister(registerName) ? getRegister(registerName) : nil
    guard let register, let registerName, !registerName.isEmpty else {
      switch op {
      case "yank":
        registers["0"] = Register(text, linewise, blockwise)
      case "delete", "change":
        if text.indexOf("\n") == -1 {
          registers["-"] = Register(text, linewise)
        } else {
          shiftNumericRegisters_()
          registers["1"] = Register(text, linewise)
        }
      default: break
      }
      unnamedRegister.setText(text, linewise, blockwise)
      return
    }
    if vim.isUpperCase(registerName) { register.pushText(text, linewise) } else { register.setText(text, linewise, blockwise) }
    if registerName == "+" { VimClipboard.write(text) }
    unnamedRegister.setText(register.toString(), linewise)
  }
  /// Made if new; the unnamed register for a name not valid.
  package func getRegister(_ name: String? = nil) -> Register {
    guard isValidRegister(name), let lower = name?.lowercased() else { return unnamedRegister }
    if registers[lower] == nil { registers[lower] = Register() }
    return registers[lower]!
  }
  package func isValidRegister(_ name: String?) -> Bool {
    guard let name, !name.isEmpty else { return false }
    return vim.validRegisters.contains(name) || RegExp(lit: "^\\w$").test(name)
  }
  package func shiftNumericRegisters_() {
    for i in stride(from: 9, through: 2, by: -1) { registers[String(i)] = getRegister(String(i - 1)) }
  }
}

package final class HistoryController {
  package var historyBuffer: [String] = []
  package var iterator = 0
  package var initialPrefix: String?
  package init() {}
  /// The input acts as the prefix typed until completion starts, then as what was completed.
  package func nextMatch(_ input: String, _ up: Bool) -> String? {
    let dir = up ? -1 : 1
    if initialPrefix == nil { initialPrefix = input }
    var i = iterator + dir
    while up ? i >= 0 : i < historyBuffer.count {
      let element = historyBuffer[i]
      for j in 0...element.length where initialPrefix == element.substring(0, j) {
        iterator = i
        return element
      }
      i += dir
    }
    if i >= historyBuffer.count {
      iterator = historyBuffer.count
      return initialPrefix
    }
    if i < 0 { return input }
    return nil
  }
  package func pushInput(_ input: String) {
    if let index = historyBuffer.firstIndex(of: input) { historyBuffer.remove(at: index) }
    if !input.isEmpty { historyBuffer.append(input) }
  }
  package func reset() {
    initialPrefix = nil
    iterator = historyBuffer.count
  }
}

/// createCircularJumpList.
package final class CircularJumpList {
  package let size = 100
  package var pointer = -1, head = 0, tail = 0
  package var buffer: [Marker?]
  /// Used for # and * jumps.
  package var cachedCursor: Pos?
  package init() { buffer = Array(repeating: nil, count: size) }

  package func add(_ cm: Editor, _ oldCur: Pos, _ newCur: Pos) {
    let current = ((pointer % size) + size) % size
    let curMark = buffer[current]
    func useNextSlot(_ cursor: Pos) {
      pointer += 1
      let next = ((pointer % size) + size) % size
      buffer[next]?.clear()
      buffer[next] = cm.setBookmark(cursor)
    }
    if let curMark {
      if let markPos = curMark.find(), !(markPos.line == oldCur.line && markPos.ch == oldCur.ch) { useNextSlot(oldCur) }
    } else {
      useNextSlot(oldCur)
    }
    useNextSlot(newCur)
    head = pointer
    tail = pointer - size + 1
    if tail < 0 { tail = 0 }
  }
  package func move(_ cm: Editor, _ offset: Int) -> Marker? {
    pointer += offset
    if pointer > head { pointer = head } else if pointer < tail { pointer = tail }
    var mark = buffer[((size + pointer) % size + size) % size]
    if let m = mark, m.find() == nil {
      let inc = offset > 0 ? 1 : -1
      let oldCur = cm.getCursor()
      repeat {
        pointer += inc
        mark = buffer[((size + pointer) % size + size) % size]
        if let m = mark, let newCur = m.find(), !(oldCur.line == newCur.line && oldCur.ch == newCur.ch) { break }
      } while pointer < head && pointer > tail
    }
    return mark
  }
  package func find(_ cm: Editor, _ offset: Int) -> Pos? {
    let oldPointer = pointer
    let mark = move(cm, offset)
    pointer = oldPointer
    return mark?.find()
  }
}

package final class MacroModeState {
  package var latestRegister: String?
  package var isPlaying = false
  package var isRecording = false
  package var replaySearchQueries: [String] = []
  package var onRecordingDone: ((String?) -> Void)?
  package var lastInsertModeChanges = InsertModeChanges()
  /// The last edit a macro played, which recordLastEdit does not record while one plays.
  package var playedEdit: (InputState, KeyCommand?)?
  package unowned let vim: Vim
  package init(_ vim: Vim) { self.vim = vim }
  package func exitMacroRecordMode() {
    let state = vim.vimGlobalState.macroModeState
    state.onRecordingDone?(nil)
    state.onRecordingDone = nil
    state.isRecording = false
  }
  package func enterMacroRecordMode(_ cm: Editor, _ registerName: String) {
    let register = vim.vimGlobalState.registerController.getRegister(registerName)
    register.clear()
    latestRegister = registerName
    let template = dom("span", .attrs(["class": "cm-vim-message"]), .text("recording @" + registerName))
    onRecordingDone = cm.openDialog(template, { _ in }, DialogOptions(bottom: true))
    isRecording = true
  }
}

package final class SearchOverlay {
  package let query: RegExp
  package init(_ query: RegExp) { self.query = query }
}

/// The query and its direction are the engine's, shared by every editor.
package final class SearchState {
  package var highlightTimeout: Int?
  package var searchOverlay: SearchOverlay?
  package var annotate: AnyObject?
  package unowned let vim: Vim
  package init(_ vim: Vim) { self.vim = vim }
  package func getQuery() -> RegExp? { vim.vimGlobalState.query }
  package func setQuery(_ query: RegExp?) { vim.vimGlobalState.query = query }
  package func getOverlay() -> SearchOverlay? { searchOverlay }
  package func setOverlay(_ overlay: SearchOverlay?) { searchOverlay = overlay }
  package func isReversed() -> Bool? { vim.vimGlobalState.isReversed }
  package func setReversed(_ reversed: Bool) { vim.vimGlobalState.isReversed = reversed }
}

/// A class: a prompt typed into by a mapping (the virtual prompt) gathers its value here.
package final class PromptOptions {
  package var onClose: ((String) -> Void)?
  package var prefix: DomPart
  package var desc: DomPart?
  package var onKeyUp: ((KeyEvent, String, @escaping (String?) -> Void) -> Void)?
  package var onKeyDown: ((KeyEvent, String, @escaping (String?) -> Void) -> Bool)?
  package var value: String?
  package var selectValueOnOpen: Bool?
  package init(onClose: ((String) -> Void)? = nil, prefix: DomPart, desc: DomPart? = nil,
              onKeyUp: ((KeyEvent, String, @escaping (String?) -> Void) -> Void)? = nil,
              onKeyDown: ((KeyEvent, String, @escaping (String?) -> Void) -> Bool)? = nil,
              value: String? = nil, selectValueOnOpen: Bool? = nil) {
    self.onClose = onClose; self.prefix = prefix; self.desc = desc; self.onKeyUp = onKeyUp; self.onKeyDown = onKeyDown
    self.value = value; self.selectValueOnOpen = selectValueOnOpen
  }
}

/// A JavaScript object's key order: integer names first, in order, then the rest as first set (one deleted and set
/// again goes last), which `:marks`, `:registers`, ]` and [` follow.
package struct JSObject<Value> {
  private var table: [String: Value] = [:]
  private var order: [String] = []
  package init() {}
  package subscript(name: String) -> Value? {
    get { table[name] }
    set {
      if let newValue {
        if table.updateValue(newValue, forKey: name) == nil { order.append(name) }
      } else if table.removeValue(forKey: name) != nil {
        order.removeAll { $0 == name }
      }
    }
  }
  package var keys: [String] {
    func index(_ k: String) -> Int? { Int(k).flatMap { $0 >= 0 && String($0) == k ? $0 : nil } }
    return order.filter { index($0) != nil }.sorted { index($0)! < index($1)! } + order.filter { index($0) == nil }
  }
}

package final class VimState {
  package var onPasteFn: Listener?
  package var sel = Sel(anchor: Pos(0, 0), head: Pos(0, 0))
  package var insertModeReturn = false
  package var visualBlock = false
  package var marks = JSObject<Marker>()
  package var visualMode = false
  package var insertMode = false
  package var lastSelection: LastSelection?
  package var searchState_: SearchState?
  package var lastEditActionCommand: KeyCommand?
  package var lastPastedText: String?
  /// Cleared when a command that is not a motion runs.
  package var lastMotion: MotionFn?
  /// Its name in the table: vim.js asks which motion it was by comparing functions (moveByLines, moveByDisplayLines),
  /// which Swift cannot.
  package var lastMotionName: String?
  package var options: [String: OptionBox] = [:]
  package var lastEditInputState: InputState?
  package var inputState = InputState()
  package var visualLine = false
  /// The count of an insert (3i), only while in insert mode.
  package var insertModeRepeat: Int?
  /// The column j and k keep to across shorter lines, and gj and gk's on screen.
  package var lastHSPos: Double = -1
  package var lastHPos: Int = -1
  package var wasInVisualBlock: Bool?
  package var insertEnd: Marker?
  package var status = ""
  package var exMode: Bool?
  package var mode: String?
  /// Whether the next character is to be read literally (f<character>, r<character>, under a langmap).
  package var expectLiteralNext = false
  package init() {}
}

package final class VimGlobalState {
  package var searchQuery: String?
  package var searchIsReversed = false
  package var lastSubstituteReplacePart: String?
  package var jumpList = CircularJumpList()
  package var macroModeState: MacroModeState
  /// The latest f, t, F or T.
  package var lastCharacterSearch = (increment: 0, forward: true, selectedCharacter: "")
  package var registerController: RegisterController
  package var searchHistoryController = HistoryController()
  package var exCommandHistoryController = HistoryController()
  package var query: RegExp?
  package var isReversed: Bool?
  package init(_ vim: Vim) {
    macroModeState = MacroModeState(vim)
    registerController = RegisterController(JSObject(), vim)
  }
}

package struct CommandMatch {
  package var type: String   // "none", "partial", "full", "clear"
  package var command: KeyCommand?
  package var expectLiteralNext = false
  package init(type: String, command: KeyCommand? = nil, expectLiteralNext: Bool = false) {
    self.type = type; self.command = command; self.expectLiteralNext = expectLiteralNext
  }
}

package struct Langmap {
  package var string: String
  package var keymap: [String: String]
  package var remapCtrl: Bool?
}
