/* which library is open, kept as a security-scoped bookmark: a folder moved or renamed is still found, and a sandboxed
   Papers reaches a folder chosen by hand again through it. A library is never moved. The app's one inbox for its Safari
   button is handed to whichever library is open, so the button keeps its port */
import AppKit
import SwiftUI
import PapersCore

@MainActor final class Libraries: ObservableObject {
  @Published private(set) var shelf: Shelf?
  @Published private(set) var missing: String?   /* the kept library, not found where it was */
  /* the Capsule folder in iCloud Drive that a sandboxed Papers reaches with no pick: the container its Info.plist shows
     as Capsule (build.sh, STORE_PROFILE), its Documents; nil with iCloud off, unsandboxed, or no container in the
     build. Found off the main thread, as Apple asks of url(forUbiquityContainerIdentifier:) */
  @Published private(set) var capsule: URL?
  private var inbox: Inbox?
  private var reached: URL?   /* the library a security-scoped bookmark opened, let go when another is shown */
  /* for the palette's commands (PaperCommands.swift) */
  static weak var current: Libraries?

  init() {
    defer { Libraries.current = self }
    if Self.sandboxed, let id = Self.cloudContainer {
      Task.detached {
        let u = FileManager.default.url(forUbiquityContainerIdentifier: id)?.appendingPathComponent("Documents", isDirectory: true)
        await MainActor.run { self.capsule = u }
      }
    }
    if let data = UserDefaults.standard.data(forKey: "library") {
      if let (u, opened) = Self.resolve(data) { reached = opened ? u : nil; show(u) } else { missing = UserDefaults.standard.string(forKey: "libraryPath") }
    } else if !Self.sandboxed, let u = Library.found {   /* a sandbox lets a folder be seen, not read, before it is picked */
      open(u)
    }
  }

  func open(_ root: URL) {
    try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    if let data = try? root.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil) {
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
    panel.directoryURL = Library.iCloudDrive ?? Library.home
    panel.prompt = String(localized: "Choose")
    if panel.runModal() == .OK, let url = panel.url { open(Library.place(in: url)) }
  }


  private func show(_ root: URL) {
    guard root.standardizedFileURL != shelf?.root.standardizedFileURL else { return }
    shelf?.close()
    if let r = reached, r.standardizedFileURL != root.standardizedFileURL { r.stopAccessingSecurityScopedResource(); reached = nil }
    let new = Shelf(root: root)
    /* the inbox writes on its own queue, through a library of its own */
    inbox(for: root).use(Library(root: root), onSaved: { [weak new] key in Task { @MainActor in new?.reload(LibraryChange(keys: [key])); new?.markNew([key]) } },
                         onTold: { [weak new] told in DispatchQueue.main.async { MainActor.assumeIsolated { new?.notices.saving(told) } } })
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

  /* security-scoped, so that a sandboxed Papers reaches the folder again at each launch: opened here and kept open
     while the library is shown. A plain bookmark, as Papers kept before, is read once and kept scoped. A bookmark
     follows a folder into the Trash */
  private static func resolve(_ data: Data) -> (URL, opened: Bool)? {
    var stale = false, scoped = true
    var found = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI, .withoutMounting], bookmarkDataIsStale: &stale)
    if found == nil { scoped = false; found = try? URL(resolvingBookmarkData: data, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &stale) }
    guard let u = found else { return nil }
    let opened = scoped && u.startAccessingSecurityScopedResource()
    /* read, not only seen: a sandbox answers whether a folder exists without leave to read it */
    guard (try? FileManager.default.contentsOfDirectory(atPath: u.path)) != nil, !u.path.contains("/.Trash/") else {
      if opened { u.stopAccessingSecurityScopedResource() }
      return nil
    }
    if stale || !scoped, let fresh = try? u.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil) {
      UserDefaults.standard.set(fresh, forKey: "library")
    }
    return (u, opened)
  }

  /* the Mac App Store's sandbox: a folder is reached only once picked in a panel, or through a bookmark of one */
  nonisolated static var sandboxed: Bool { ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil }
  nonisolated static var cloudContainer: String? {
    (Bundle.main.object(forInfoDictionaryKey: "NSUbiquitousContainers") as? [String: Any])?.keys.first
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
    let drive = String(localized: "iCloud Drive", comment: "the Finder's name for it")
    if let id = Libraries.cloudContainer {
      let mark = "/Mobile Documents/" + id.replacingOccurrences(of: ".", with: "~") + "/Documents", path = url.standardizedFileURL.path
      if let r = path.range(of: mark) {
        return ([drive, "Capsule"] + path[r.upperBound...].split(separator: "/").map(String.init)).joined(separator: " › ")
      }
    }
    if let cloud = iCloudDrive?.standardizedFileURL.path, url.standardizedFileURL.path.hasPrefix(cloud) {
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
