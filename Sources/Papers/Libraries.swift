/* which library is open, kept as a bookmark: a folder moved or renamed is still found, and a sandboxed Papers will need
   one to reach a folder chosen by hand. A library is never moved. The app's one inbox for its Safari button is handed
   to whichever library is open, so the button keeps its port */
import AppKit
import SwiftUI
import PapersCore

@MainActor final class Libraries: ObservableObject {
  @Published private(set) var shelf: Shelf?
  @Published private(set) var missing: String?   /* the kept library, not found where it was */
  private var inbox: Inbox?
  /* for the palette's commands (PaperCommands.swift) */
  static weak var current: Libraries?

  init() {
    defer { Libraries.current = self }
    if let data = UserDefaults.standard.data(forKey: "library") {
      if let u = Self.resolve(data) { show(u) } else { missing = UserDefaults.standard.string(forKey: "libraryPath") }
    } else if let u = Library.found {
      open(u)
    }
  }

  func open(_ root: URL) {
    try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    if let data = try? root.bookmarkData() {
      UserDefaults.standard.set(data, forKey: "library")
      UserDefaults.standard.set(Library.abbreviate(root), forKey: "libraryPath")
    }
    show(root)
  }

  func choose() {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.canCreateDirectories = true
    panel.directoryURL = Library.iCloudDrive ?? FileManager.default.homeDirectoryForCurrentUser
    panel.prompt = String(localized: "Choose")
    if panel.runModal() == .OK, let url = panel.url { open(Library.place(in: url)) }
  }


  private func show(_ root: URL) {
    guard root.standardizedFileURL != shelf?.root.standardizedFileURL else { return }
    shelf?.close()
    let new = Shelf(root: root)
    /* the inbox writes on its own queue, through a library of its own */
    inbox(for: root).use(Library(root: root), onSaved: { [weak new] key in Task { @MainActor in new?.reload(LibraryChange(keys: [key])); new?.markNew([key]) } })
    shelf = new
    PapersBadge.follow(new)
    missing = nil
  }

  private func inbox(for root: URL) -> Inbox {
    if let inbox { return inbox }
    let i = Inbox(library: Library(root: root))
    i.start()
    inbox = i
    return i
  }

  /* a bookmark follows a folder into the Trash */
  private static func resolve(_ data: Data) -> URL? {
    var stale = false
    guard let u = try? URL(resolvingBookmarkData: data, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &stale),
          FileManager.default.fileExists(atPath: u.path), !u.path.contains("/.Trash/") else { return nil }
    if stale, let fresh = try? u.bookmarkData() { UserDefaults.standard.set(fresh, forKey: "library") }
    return u
  }
}

/* the Mac's own, not Core's: Core is the iPad's too; where a library is found is LibraryPlaces.swift */
extension Library {
  /* a library, the folder every Capsule app keeps its own folder in, is a Capsule folder by default: iCloud Drive's,
     else this Mac's, as Notes and Slides find theirs. Papers' papers are always in its papers folder */
  static var homeFolder: URL { iCloudDrive ?? home }
  static var libraryFound: URL? {
    [iCloudDrive, home].compactMap { $0?.appendingPathComponent("Capsule") }.first {
      var dir: ObjCBool = false
      return FileManager.default.fileExists(atPath: $0.path, isDirectory: &dir) && dir.boolValue
    }
  }
  /* a place as the Finder's sidebar names it: iCloud Drive › Capsule, ~/Capsule */
  static func shown(_ url: URL) -> String {
    if let cloud = iCloudDrive?.standardizedFileURL.path, url.standardizedFileURL.path.hasPrefix(cloud) {
      let drive = String(localized: "iCloud Drive", comment: "the Finder's name for it")
      return ([drive] + url.standardizedFileURL.path.dropFirst(cloud.count).split(separator: "/").map(String.init)).joined(separator: " › ")
    }
    return abbreviate(url)
  }

  enum Choice { case iCloud, mac
    var url: URL? { self == .iCloud ? Library.inICloud : Library.onThisMac }
    var title: String { self == .iCloud ? "iCloud Drive" : String(localized: "On This Mac") }
    var symbol: String { self == .iCloud ? "icloud" : "laptopcomputer" }
  }
}
