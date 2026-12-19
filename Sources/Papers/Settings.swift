/* Settings' rows in titled groups, as System Settings has them */
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import PapersCore

enum Prefs {
  /* the app chosen to open PDFs in, nil for the Mac's default */
  static var pdfApp: URL? { app("pdfApp") }
  static var pdfInPapers: Bool { (UserDefaults.standard.string(forKey: "pdfApp") ?? "papers") == "papers" }
  /* for a note and the BibTeX; nil for the Mac's default, which may be Xcode for Markdown */
  static var textApp: URL? { app("textApp") }
  private static func app(_ key: String) -> URL? {
    let p = UserDefaults.standard.string(forKey: key) ?? ""
    return p.isEmpty || !FileManager.default.fileExists(atPath: p) ? nil : URL(fileURLWithPath: p)
  }
  static let cites = ["cite", "citep", "citet", "parencite", "textcite", "autocite"]
  /* under the keys Settings' @AppStorage writes */
  static var cite: String { UserDefaults.standard.string(forKey: "cite") ?? "cite" }
  /* kept under its first name */
  static var pdfOnAdd: Bool { UserDefaults.standard.object(forKey: "arxivPDF") as? Bool ?? true }
  static var unpaywallEmail: String { UserDefaults.standard.string(forKey: "unpaywallEmail") ?? "" }
  /* off: no <name>.orig.pdf made from then on; those kept stay */
  static var keepOriginals: Bool { UserDefaults.standard.object(forKey: "keepOriginals") as? Bool ?? true }
}

enum PapersSettings {
  /* each page given the library, which Libraries keeps as the app's one */
  @MainActor static func tabs() -> [SettingsWindow.Tab] {
    guard let libraries = Libraries.current else { return [] }
    var tabs: [SettingsWindow.Tab] = [
      .init("general", "General", symbol: "gearshape", GeneralSettings().environmentObject(libraries)),
      .init("reading", LocalizedStringResource("settings.reading", defaultValue: "Reading", comment: "Settings' tab for reading papers and citing them"), symbol: "book", ReadingSettings().environmentObject(libraries)),
      .init("notes", "Notes", symbol: "note.text", NotesSettings().environmentObject(libraries)),
    ]
    tabs.append(.init("chat", "Chat", symbol: Frame.chatSymbol, ChatSettings().environmentObject(libraries)))
    tabs.append(.init("library", "Library", symbol: "books.vertical", LibrarySettings().environmentObject(libraries)))
    return tabs
  }
}

struct GeneralSettings: View {
  @AppStorage("searchButton") private var search = true   /* the library's header (Window.swift) and a paper's */
  @AppStorage("zoomButtons") private var zoom = true
  @AppStorage("pdfApp") private var pdfApp = "papers"
  @AppStorage(ReaderTabs.layoutKey) private var tabLayout = "compact"
  @AppStorage("checkForUpdates") private var checkForUpdates = true   /* SparkleUpdates.swift */

  var body: some View {
    SettingsForm {
      GeneralSection()
      Section {
        /* Safari's two, each a picture of the window; only Papers' own reader has tabs, so dimmed while PDFs open in
           another app */
        VStack(alignment: .leading, spacing: 8) {
          Text("Tab layout")
          HStack(spacing: 18) {
            TabLayoutChoice(name: LocalizedStringResource("Separate", comment: "Tab layout: the tabs on a bar of their own across the window, as Safari's"),
                            compact: false, chosen: tabLayout != "compact") { tabLayout = "separate" }
            TabLayoutChoice(name: LocalizedStringResource("Compact", comment: "Tab layout: the tabs in the header, over the page, as Safari's"),
                            compact: true, chosen: tabLayout == "compact") { tabLayout = "compact" }
          }
          .frame(maxWidth: .infinity)
        }
        .disabled(pdfApp != "papers").opacity(pdfApp != "papers" ? 0.4 : 1)
        Toggle("Show search", isOn: $search)
        Toggle("Show zoom controls", isOn: $zoom)
      }
      Section { Toggle("Check for updates automatically", isOn: $checkForUpdates) }
    }
  }
}

struct ReadingSettings: View {
  @AppStorage("pdfApp") private var pdfApp = "papers"
  @AppStorage("cite") private var cite = "cite"
  /* the reader's, Proof's code, under Proof's own keys and words */
  @AppStorage("roundedPages") private var rounded = true   // Corners.swift
  @AppStorage("markMentions") private var markMentions = true   // Cite.swift, Marks.swift's Signs
  @AppStorage("vimKeys") private var vimKeys = true   // Reader.swift's VimKeys

  var body: some View {
    SettingsForm {
      Section {
        /* as Safari's download folder is chosen */
        Picker("Open PDFs in", selection: Binding(get: { pdfApp }, set: { $0 == "other" ? AppChoice.choose { pdfApp = $0 } : (pdfApp = $0) })) {
          Text("Papers").tag("papers")
          Text(AppChoice.defaultName(.pdf)).tag("")
          if !pdfApp.isEmpty && pdfApp != "papers" { AppChoice.label(pdfApp).tag(pdfApp) }
          Divider()
          Text("Other…").tag("other")
        }
      }
      /* Papers' own reader's, so dimmed while PDFs open in another app */
      Section("Pages") {
        Toggle("Rounded corners", isOn: $rounded)
        Toggle("Mark links and references", isOn: $markMentions)
      }
      .disabled(pdfApp != "papers")
      Section { Toggle("Vim keys", isOn: $vimKeys) } footer: {
        Text("j and k scroll, gg and G go to the first and last page, / searches, f clicks with the keyboard.").foregroundStyle(.secondary)
      }
      .disabled(pdfApp != "papers")
      Section {
        Picker("Copy citation as", selection: $cite) {
          ForEach(Prefs.cites, id: \.self) { c in Text(verbatim: "\\\(c){key}").tag(c) }
        }
      }
    }
  }
}

struct NotesSettings: View {
  @AppStorage("textApp") private var textApp = ""
  @AppStorage("noteVim") private var noteVim = false
  @AppStorage("noteLive") private var noteLive = true

  var body: some View {
    SettingsForm {
      Section {
        Toggle("Write notes live", isOn: $noteLive)
        Toggle("Vim mode in notes", isOn: $noteVim)
      }
      Section {
        Picker("Open notes and BibTeX in", selection: Binding(get: { textApp }, set: { $0 == "other" ? AppChoice.choose { textApp = $0 } : (textApp = $0) })) {
          Text(AppChoice.defaultName(UTType("net.daringfireball.markdown") ?? .plainText)).tag("")
          if !textApp.isEmpty { AppChoice.label(textApp).tag(textApp) }
          Divider()
          Text("Other…").tag("other")
        }
      }
    }
  }
}

struct ChatSettings: View {
  var body: some View {
    SettingsForm { ChatSwitchRows { Section { ChatTypeSettings() }; ChatAgentSettings() } }
  }
}

/* an app chosen to open a kind of file in */
private enum AppChoice {
  static func defaultName(_ type: UTType) -> String {
    let app = NSWorkspace.shared.urlForApplication(toOpen: type)
    return app.map { String(localized: "Default (\(FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "")))") } ?? String(localized: "Default")
  }

  static func label(_ path: String) -> some View {
    Label {
      Text(FileManager.default.displayName(atPath: path).replacingOccurrences(of: ".app", with: ""))
    } icon: {
      Image(nsImage: NSWorkspace.shared.icon(forFile: path))
    }
  }

  @MainActor static func choose(_ set: (String) -> Void) {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.application]
    panel.directoryURL = URL(fileURLWithPath: "/Applications")
    panel.prompt = String(localized: "Choose")
    if panel.runModal() == .OK, let url = panel.url { set(url.path) }
  }
}

/* a tab layout drawn small, chosen by a click, its name under it, the chosen one ringed in the accent, as System
   Settings' Appearance. Papers' window reading a paper, as the window draws it: the wash in the app's colour, the page
   card with its page and the Note card beside it, and the tabs' glass track (the library's icon, the tab shown raised
   in white) across the window's top in Separate, floating over the page in Compact */
private struct TabLayoutChoice: View {
  let name: LocalizedStringResource
  let compact: Bool
  let chosen: Bool
  let choose: () -> Void
  @Environment(\.colorScheme) private var scheme
  @AppStorage("colour") private var colour = AppColour.blue.rawValue

  var body: some View {
    Button(action: choose) {
      VStack(spacing: 6) {
        picture.frame(width: 128, height: 78)
          .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
          .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
          .overlay { if chosen { RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.accentColor, lineWidth: 3).padding(-3) } }
        Text(name).font(.caption).foregroundStyle(chosen ? .primary : .secondary)
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(Text(name)).accessibilityAddTraits(chosen ? .isSelected : [])
  }

  private var night: Bool { scheme == .dark }

  private var picture: some View {
    ZStack(alignment: .topLeading) {
      LinearGradient(stops: (AppColour(rawValue: colour) ?? .blue).wash(night: night), startPoint: .topLeading, endPoint: .bottomTrailing)
      if compact {
        page.frame(width: 82, height: 72).offset(x: 3, y: 3)
        note.frame(width: 37, height: 72).offset(x: 88, y: 3)
        lights.offset(x: 8, y: 8.5)
        track.offset(x: 24, y: 6)
      } else {
        lights.offset(x: 6, y: 4.5)
        track.offset(x: 21, y: 2)
        page.frame(width: 82, height: 62).offset(x: 3, y: 13)
        note.frame(width: 37, height: 62).offset(x: 88, y: 13)
      }
    }
  }

  /* a card as Frame's Card draws it: the ground, a fine light edge; the reader's card on the grey under its pages */
  private func card(reader: Bool = false) -> some View {
    let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
    let ground = reader ? (night ? Color(white: 0.11) : Color(red: 0.914, green: 0.918, blue: 0.94)) : (night ? Color(white: 0.11).opacity(0.8) : Color.white.opacity(0.8))
    return shape.fill(ground)
      .overlay(shape.strokeBorder(Color.white.opacity(night ? 0.14 : 0.7), lineWidth: 0.5))
      .shadow(color: .black.opacity(night ? 0.3 : 0.1), radius: 2, y: 1)
  }
  /* lines of text, as a page or a note sets them */
  private func lines(_ widths: [CGFloat], ink: Color, spacing: CGFloat = 2.6) -> some View {
    VStack(alignment: .leading, spacing: spacing) {
      ForEach(Array(widths.enumerated()), id: \.offset) { _, w in Capsule().fill(ink).frame(width: w, height: 1.1) }
    }
  }
  /* the page card: a white page with its title and lines, and the tools' column at the right edge; in Compact the page
     runs up under the window's buttons and the tabs, which float over it */
  private var page: some View {
    ZStack(alignment: .top) {
      card(reader: true)
      VStack(alignment: .center, spacing: 4) {
        Capsule().fill(Color.black.opacity(0.55)).frame(width: 26, height: 1.8)
        lines([40, 40, 38, 40, 34, 40, 40, 36, 40, 30, 40, 39], ink: .black.opacity(0.22), spacing: 2.4)
      }
      .padding(.top, compact ? 13 : 7).frame(width: 48).frame(maxHeight: .infinity, alignment: .top)
      .background(Color.white.opacity(night ? 0.92 : 1), in: Rectangle())
      .padding(.top, compact ? 0 : 6)
      Capsule().fill(night ? Color.white.opacity(0.14) : Color.white.opacity(0.8)).frame(width: 4, height: 16)
        .frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, 3).padding(.top, compact ? 14 : 7)
    }
    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
  }
  /* the Note card: its pages' switch, then the note's lines */
  private var note: some View {
    let ink = night ? Color.white.opacity(0.28) : Color.black.opacity(0.2)
    return ZStack(alignment: .topLeading) {
      card()
      VStack(alignment: .leading, spacing: 5) {
        Capsule().fill(night ? Color.white.opacity(0.1) : Color.black.opacity(0.06)).frame(width: 22, height: 4)
          .overlay(Capsule().fill(night ? Color.white.opacity(0.22) : .white).frame(width: 8, height: 3).shadow(color: .black.opacity(0.12), radius: 0.5), alignment: .center)
          .frame(maxWidth: .infinity)
        Capsule().fill(ink.opacity(1.6)).frame(width: 20, height: 1.6)
        lines([26, 24, 27, 18, 25, 22], ink: ink)
      }
      .padding(5)
    }
  }
  /* the window's three buttons */
  private var lights: some View {
    HStack(spacing: 2) {
      ForEach([Color(red: 1, green: 0.37, blue: 0.34), Color(red: 1, green: 0.74, blue: 0.18), Color(red: 0.16, green: 0.78, blue: 0.25)], id: \.self) {
        Circle().fill($0).frame(width: 3, height: 3)
      }
    }
  }
  /* the tabs' track, what the picture is about, so it carries the eye: the library's icon, the tab shown in the accent,
     two more as their titles, on a solid track with an edge that holds on the wash and on the page */
  private var track: some View {
    let quiet = night ? Color.white.opacity(0.6) : Color.black.opacity(0.45)
    return HStack(spacing: 3) {
      Image(systemName: "books.vertical.fill").font(.system(size: 4)).foregroundStyle(quiet).frame(width: 6)
      Capsule().fill(Color.accentColor).frame(width: 17, height: 6)
        .overlay(Capsule().fill(.white).frame(width: 10, height: 1.2))
        .shadow(color: .black.opacity(0.2), radius: 0.8, y: 0.4)
      Capsule().fill(quiet).frame(width: 10, height: 1.2)
      Capsule().fill(quiet).frame(width: 9, height: 1.2)
    }
    .padding(.horizontal, 3).frame(height: 8)
    .background(Capsule().fill(night ? Color(white: 0.24) : Color.white.opacity(0.92)))
    .overlay(Capsule().strokeBorder(night ? Color.white.opacity(0.22) : Color.black.opacity(0.14), lineWidth: 0.5))
    .shadow(color: .black.opacity(night ? 0.35 : 0.12), radius: 1, y: 0.5)
  }
}

struct LibrarySettings: View {
  @EnvironmentObject var libraries: Libraries
  @State private var importing = false
  @AppStorage("arxivPDF") private var pdfOnAdd = true   /* the Add sheet's own switch, the same setting */
  @AppStorage("unpaywallEmail") private var email = ""   /* Unpaywall's lookups ask for one, Crossref's polite pool takes one */
  @AppStorage("keepOriginals") private var keepOriginals = true

  var body: some View {
    SettingsForm {
      if let shelf = libraries.shelf {
        Section {
          LibraryPlace(shelf: shelf).id(shelf.root)
        } footer: {
          Text(Library.abbreviate(shelf.root)).lineLimit(1).truncationMode(.middle)
            .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
        }
      }

      Section("Adding papers") {
        Toggle("Find the PDF when adding a paper", isOn: $pdfOnAdd)
        TextField(text: $email, prompt: Text("Optional")) {
          Text("Email for Unpaywall and Crossref")
          Text("Used to find open-access PDFs.")
        }
        Toggle(isOn: $keepOriginals) {
          Text("Keep original PDFs")
          Text("A copy of each PDF as it came, before any marks.")
        }
      }

      CommandLineSection()

      if libraries.shelf != nil {
        Section {
          LabeledContent("Zotero library") {
            Button("Import…") { importing = true }   /* as Settings' other buttons (Show in Finder); an import is made once, so it has no menu item */
          }
        }
      }
    }
    .sheet(isPresented: $importing) {
      if let shelf = libraries.shelf {
        ZoteroImportCard(root: shelf.root, name: shelf.info.shownName, skip: "Cancel", done: "Done") { brought in
          importing = false
          if brought { shelf.reloadAll() }
        }
      }
    }
  }
}

/* the name written only if typed in, so a name changed on another device meanwhile is not put back */
struct LibraryPlace: View {
  @EnvironmentObject var libraries: Libraries
  var shelf: Shelf
  @State private var name = ""
  @State private var typed = false

  var body: some View {
    TextField("Name", text: Binding(get: { name }, set: { name = $0; typed = true }), prompt: Text(LibraryInfo.defaultName))
      .background(Unchosen())
      .onAppear { name = shelf.info.shownName }
      .onSubmit(rename)
      .onDisappear(perform: rename)
    LabeledContent {
      HStack {
        Picker("Location", selection: Binding(get: { place }, set: choose)) {
          if Library.inICloud != nil { Label(Library.Choice.iCloud.title, systemImage: Library.Choice.iCloud.symbol).tag("icloud") }
          Label(Library.Choice.mac.title, systemImage: Library.Choice.mac.symbol).tag("mac")
          if place == "here" { Label(shelf.root.lastPathComponent, systemImage: "folder").tag("here") }
          Divider()
          Text("Other…").tag("other")
        }
        .labelsHidden().fixedSize()
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([shelf.root]) }
      }
    } label: {
      Text("Location")
    }
  }

  private func rename() {
    guard typed else { return }
    typed = false
    if name != shelf.info.shownName { shelf.rename(name) }
  }

  private var place: String {
    let r = shelf.root.standardizedFileURL
    return r == Library.inICloud?.standardizedFileURL ? "icloud" : r == Library.onThisMac.standardizedFileURL ? "mac" : "here"
  }

  private func choose(_ tag: String) {
    switch tag {
    case "icloud": if let u = Library.inICloud { libraries.open(u) }
    case "mac": libraries.open(Library.onThisMac)
    case "other": libraries.choose()
    default: break
    }
  }
}

/* the window's first field let go as the tab is shown, so it opens with nothing chosen: SwiftUI's focus state does not
   reach the field AppKit chooses first */
private struct Unchosen: NSViewRepresentable {
  func makeNSView(context: Context) -> NSView {
    let v = NSView()
    DispatchQueue.main.async { v.window?.makeFirstResponder(nil) }
    return v
  }
  func updateNSView(_ v: NSView, context: Context) {}
}
