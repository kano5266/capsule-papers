/* a port of CodeMirror's vim mode (vim.js, @replit/codemirror-vim-core, MIT, its notice kept with this code's licence),
   line by line, so that its test suite (vim_test.js) is the engine's specification. initVim's local variables are this
   class's properties, its functions methods of the same name, each file a section of vim.js. A table's entry is a
   method prefixed with its table: motion_moveToEol is motions.moveToEol, where moveToEol is the helper of that name. */
import Foundation

package final class Vim {
  /// As every editor on a page shares one vim: the registers, the histories, a macro recorded in one and played in another.
  package static let shared = Vim()

  /* the keymap: the user's mappings first, then the defaults (defaultKeymapLength of them) */
  package var defaultKeymap: [KeyCommand] = []
  package var defaultKeymapLength = 0
  package var defaultExCommandMap: [ExCommandDefinition] = []
  /// How many mappings use each key: a key no mapping uses is read by its place on the keyboard when it is not ASCII.
  package var usedKeys: [String: Int] = [:]
  package var langmap = Langmap(string: "", keymap: [:], remapCtrl: nil)
  package var options: [String: VimOption] = [:]
  package var vimGlobalState: VimGlobalState!
  package var validRegisters = ["-", "\"", ".", ":", "_", "/", "+"]
  package var suppressErrorLogging = false
  package var lastInsertModeKeyTimer: Int?
  package var keyToKeyStack: [AnyObject] = []
  package var noremap = false
  package var virtualPrompt: PromptOptions?
  package var highlightTimeout = 0
  package var keyDepth = 0, unwindingKeys = false
  package static var maxKeyDepth = 1000
  /// True keeps vim.js's way where the port does as Vim (DEVIATIONS.md), for comparing the two engines key by key.
  package static var likeVimJS = false

  package var motions: [String: MotionFn] = [:]
  package var operators: [String: OperatorFn] = [:]
  package var actions: [String: ActionFn] = [:]
  package var exCommands: [String: ExFn] = [:]
  package lazy var exCommandDispatcher = ExCommandDispatcher(self)

  /* one object each, as vim.js passes one function to on and off */
  package lazy var onCursorActivityListener = Listener { [unowned self] args in self.onCursorActivity(args[0] as! Editor) }
  package lazy var onChangeListener = Listener { [unowned self] args in self.onChange(args[0] as! Editor, args[1] as! Change) }
  package lazy var onKeyEventTargetKeyDownListener = Listener { [unowned self] args in self.onKeyEventTargetKeyDown(args[0] as! KeyEvent) }

  package init() {
    setUpKeymap()
    setUpOptions()
    setUpMotions()
    setUpOperators()
    setUpActions()
    setUpSearch()
    setUpExCommands()
    setUpInsertMode()
    resetVimGlobalState()
  }
}
