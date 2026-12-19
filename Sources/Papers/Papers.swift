/* Capsule Papers, a library of papers in place of Zotero. The app keeps running with its window closed, as Zotero does,
   so the browser's button keeps saving */
import AppKit
import SwiftUI
import PapersCore

@main struct PapersApp: App {
  @StateObject private var libraries = Libraries()
  @NSApplicationDelegateAdaptor private var delegate: Delegate
  /* the commands registered before SwiftUI makes the menus from them, which it does before the delegate hears of the launch */
  init() {
    AppColour.offeringClear()
    PaperCommands.register(); VimEngine.install()
    PaperTools.server.start()   /* the papers command asks the window through it (PaperActions) */
    NSWindow.allowsAutomaticWindowTabbing = false   /* macOS's default, tabs in full screen, puts a second window's tab bar over the header */
  }

  var body: some Scene {
    Window(Text(verbatim: "Papers"), id: "papers") {   /* the app's name, never translated */
      Group {
        if let shelf = libraries.shelf { LibraryWindow(tabs: shelf.tabs).dropLayer().overlay { PaneDragLayer().ignoresSafeArea() }.environment(shelf).id(ObjectIdentifier(shelf)).onAppear { PaperLinks.shown() } } else { Welcome() }
      }
        .background(PaperLinksOpener())
        /* above the window's views, not on their bodies: a view reads the environment set over it, not on itself */
        .modifier(TintedGlassRoot())   /* every button on the app colour's glass, the reader's as the library's */
        .environmentObject(libraries)
        .frame(minWidth: 980, minHeight: 560)
        .modifier(FrameTitleBar())
    }
    .defaultSize(width: 1360, height: 820)
    .windowStyle(.hiddenTitleBar)
    .commands {
      SettingsCommands()
      CommandGroup(after: .appInfo) { AppCommands.shared.button("app.updates") }   /* after About, where Apple puts it */
      if let shelf = libraries.shelf { LibraryCommands(shelf: shelf, tabs: shelf.tabs) }
    }
  }
}

struct LibraryCommands: Commands {
  var shelf: Shelf
  @ObservedObject var tabs: ReaderTabs   /* the reader's commands dimmed while the library is shown */
  @FocusedObject private var window: WindowActions?   /* nil unless the library window is in front */
  @ObservedObject private var chat = ChatSwitch.shared

  var body: some Commands {
    let c = AppCommands.shared, front = window != nil
    /* the panel's command is Papers' own, as the system's belongs to its inspector; every command the window's buttons
       give is here too, as the HIG's toolbars ask */
    CommandGroup(replacing: .sidebar) {
      c.button("view.palette")
      c.button("view.hints")
      Divider()
      c.button("view.sidebar")
      c.button("view.inspector")
      Divider()
      c.button("view.info", enabled: front)
      c.button("view.note", enabled: front)
      if chat.on { c.button("view.chat", enabled: front) }
      Divider()
      c.button("view.thumbnails"); c.button("view.contents"); c.button("view.marks"); c.button("view.markup")
      Divider()
      c.button("view.zoomIn"); c.button("view.zoomOut"); c.button("view.fitWidth"); c.button("view.wholePage")
      Divider()
      c.button("view.darkPage")
      Divider()
      c.button("view.vimKeys"); c.button("view.markMentions")
    }
    CommandGroup(replacing: .newItem) { c.button("file.addPapers", enabled: front) }
    CommandGroup(after: .newItem) {
      c.button("file.newTag", enabled: front)
      Divider()
      c.button("file.reopenTab", enabled: front)
      Divider()
      c.button("file.quickLook")
      Divider()
      c.button("file.print")
      Divider()
      c.button("file.emptyTrash", enabled: front)
    }
    CommandGroup(after: .pasteboard) {
      Divider()
      c.button("edit.copyCitation"); c.button("edit.copyReference"); c.button("edit.copyBibTeX"); c.button("edit.copyPandoc")
      c.button("edit.copyPath")
    }
    /* the table's right-click menu in the menu bar, as the HIG's context menus ask */
    CommandMenu("Paper") {
      let ks = shelf.chosen
      c.button("paper.open"); c.button("paper.openOriginal"); c.button("paper.reveal")
      /* ⇧⌘L, Mail's for a flag */
      c.button("paper.star")
      Menu("Reading Status") { c.button("paper.toRead"); c.button("paper.read"); c.button("paper.noReading") }.disabled(ks.isEmpty)
      /* the menu's alone, not the palette's */
      ShareLink(items: ks.compactMap { shelf.opened($0) }) { Text("Share…") }.disabled(ks.compactMap { shelf.opened($0) }.isEmpty)
      c.button("paper.completeNames"); c.button("paper.findPDF")
      Divider()
      /* a Toggle, whose checkmark VoiceOver says as on */
      Menu("Tags") {
        ForEach(shelf.allTags, id: \.self) { t in
          Toggle(t, isOn: Binding(get: { shelf.chosenAllHave(t) }, set: { _ in shelf.toggleTag(t) }))
        }
      }
      .disabled(ks.isEmpty)
      c.button("paper.merge")
      Divider()
      c.button("paper.trash")
    }
    /* Proof's menus, Preview's items and keys */
    CommandMenu("Go") {
      c.button("go.back"); c.button("go.forward")
      Divider()
      c.button("go.retracted", enabled: front)
      Divider()
      c.button("go.previousPage"); c.button("go.nextPage"); c.button("go.firstPage"); c.button("go.lastPage"); c.button("go.page")
    }
    CommandMenu("Tools") {
      Menu("Annotate") {
        c.button("annotate.highlight"); c.button("annotate.underline"); Divider(); c.button("annotate.note")
        Divider()
        ForEach(Tool.allCases) { t in c.button("tool.\(t.rawValue)") }
      }
      Divider()
      c.button("tools.rotateLeft"); c.button("tools.rotateRight")
    }
    CommandGroup(replacing: .help) {}   /* no help pages */
    CommandGroup(after: .textEditing) {
      c.button("edit.find", enabled: front); c.button("edit.findNext"); c.button("edit.findPrevious")
      Divider()
      c.button("edit.deleteMark")
    }
  }
}

/* "1 paper", "3 papers" by Foundation's grammar agreement, the noun inside the sentence so it is translated whole:
   inflected("Added ^[\(n) paper](inflect: true)"). It knows English nouns but not "PDF": say "PDF file" */
func inflected(_ s: LocalizedStringResource) -> String { String(AttributedString(localized: s).characters) }

/* handed to the menus while the library window is in front (focusedSceneObject); one object, not a value an action, as
   a closure is new at every drawing and the menus would be made again with each click */
final class WindowActions: ObservableObject {
  /* for the palette's commands (PaperCommands.swift), which no focused value reaches */
  nonisolated(unsafe) static weak var current: WindowActions?
  var showPage: (CardPage) -> Void = { _ in }
  var openPage: (CardPage) -> Void = { _ in }   /* as showPage, but never puts the card away */
  var addPapers: () -> Void = {}
  var addGiven: (String) -> Void = { _ in }    /* an arXiv id or a DOI, as a paste */
  var newTag: () -> Void = {}
  var openList: (Place) -> Void = { _ in }
  var emptyTrash: () -> Void = {}
  var find: () -> Void = {}
  var state: () -> [String: Any] = { [:] }   /* what the window shows, for agents (PaperActions) */
}

/* AppKit calls a local monitor on the main thread; the handler returns true when it took the event */
enum EventMonitor {
  static func local(_ mask: NSEvent.EventTypeMask, _ handler: @escaping @MainActor (NSEvent) -> Bool) -> Any? {
    NSEvent.addLocalMonitorForEvents(matching: mask) { event in
      nonisolated(unsafe) let e = event
      return MainActor.assumeIsolated { handler(e) } ? nil : event
    }
  }
}

@MainActor final class Delegate: NSObject, NSApplicationDelegate {
  func applicationWillFinishLaunching(_ n: Notification) {
    Appearance.apply(); Fetch.browser = Browser.live; Lookup.email = { Prefs.unpaywallEmail.nonEmpty }
    SettingsWindow.tabs = PapersSettings.tabs
    Frame.setUpKeys()
    AppCommands.shared.answerCheck()   /* --commands: the registry printed and checked, then exit */
  }
  func applicationDidFinishLaunching(_ n: Notification) {
    SparkleUpdates.start(name: "Papers") {
      guard let shelf = Libraries.current?.shelf, NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeMain }) else { return false }
      if !shelf.sidebar { shelf.toggleSidebar() }
      return true
    }
  }
  func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { false }
  func application(_ app: NSApplication, open urls: [URL]) { PaperLinks.handle(urls) }
}
