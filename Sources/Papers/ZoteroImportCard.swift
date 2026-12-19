/* Import from Zotero, on Welcome's last card and in a sheet over Settings › Library: the libraries in Zotero's data
   folder, each chosen or not, a group's narrowed if asked to the papers this Zotero account added; then the import run
   off the main thread into the library at `root`, and what it brought in. Zotero's own files are only read */
import SwiftUI
import PapersCore

struct ZoteroImportCard: View {
  let root: URL
  let name: String
  let skip: LocalizedStringResource, done: LocalizedStringResource
  var back: (() -> Void)? = nil   /* Welcome's card before, offered until an import starts */
  var skipLit = false   /* Welcome's: `skip` the way on, lit, Import beside it unlit */
  /* true once something was brought in */
  let leave: (Bool) -> Void
  @AppStorage("colour") private var colour = AppColour.blue.rawValue
  @State private var stage = Stage.reading
  @State private var chosen: Set<Int> = []
  @State private var onlyMine: Set<Int> = []

  enum Stage {
    case reading, missing
    case choosing(ZoteroLibrary)
    case importing(done: Int, of: Int)
    case done(ZoteroImport.Result)
  }

  var body: some View {
    VStack(spacing: 0) {
      Image(systemName: "square.and.arrow.down").font(.system(size: 40)).foregroundStyle((AppColour(rawValue: colour) ?? .blue).pen).frame(height: 64)
      Text("Import from Zotero").font(.title2.weight(.semibold)).padding(.top, 10)
      Text("Collections become pinned tags.").foregroundStyle(.secondary).padding(.top, 6)
      content.padding(.top, 18)
      HStack(spacing: Frame.buttonGap) {
        Spacer()
        buttons
      }
      .floatingButtons()
    }
    .padding(Frame.titleInset)
    .frame(width: 460)
    .task { await read() }
  }

  @ViewBuilder private var content: some View {
    switch stage {
    case .reading:
      ProgressView().controlSize(.small)
    case .missing:
      VStack(spacing: 10) {
        Text("No Zotero library was found in ~/Zotero.").foregroundStyle(.secondary)
        CardButton(title: "Choose Zotero Folder…", help: "Choose Zotero Folder…") { chooseFolder() }
      }
    case .choosing(let z):
      VStack(alignment: .leading, spacing: 8) {
        VStack(spacing: 0) {
          ForEach(Array(z.sources.enumerated()), id: \.element.id) { i, s in
            if i > 0 { Divider() }
            VStack(alignment: .leading, spacing: 8) {
              /* switches at the rows' ends, as a form's */
              HStack {
                Text(s.name)
                Spacer()
                Text(inflected("^[\(s.papers) paper](inflect: true)")).foregroundStyle(.secondary)
                Toggle(isOn: member(s.id, of: $chosen)) { Text(s.name) }.labelsHidden().toggleStyle(.switch).controlSize(.small)
              }
              if s.isGroup, chosen.contains(s.id) {
                HStack {
                  Text("Only papers I added (\(s.mine))")
                  Spacer()
                  Toggle(isOn: member(s.id, of: $onlyMine)) { Text("Only papers I added (\(s.mine))") }.labelsHidden().toggleStyle(.switch).controlSize(.small)
                }
                .padding(.leading, 20)
              }
            }
            .padding(.vertical, 10)
          }
        }
        .cardGroup()
        Text("Brought into “\(name)”. Zotero is left unchanged.").font(.callout).foregroundStyle(.secondary)
      }
    case .importing(let done, let of):
      Opening(what: String(localized: "Importing from Zotero…"), done: done, total: of, tint: (AppColour(rawValue: colour) ?? .blue).pen)
    case .done(let r):
      VStack(spacing: 8) {
        row("Papers added", r.new)
        if r.merged > 0 { row("Merged with papers already here", r.merged) }
        row("PDF files", r.pdfs)
        if r.missing > 0 { row("PDF files not in Zotero's storage", r.missing) }
        if r.notes > 0 { row("Notes", r.notes) }
        if r.annotations > 0 { row("Annotations", r.annotations) }
      }
      .padding(.vertical, 12).cardGroup()
    }
  }

  @ViewBuilder private var buttons: some View {
    switch stage {
    case .reading: EmptyView()
    case .importing:
      if let back { CardButton(title: "Back", help: "Back", action: back).disabled(true) }
      CardButton(title: skip, help: skip) {}.disabled(true)
    case .missing:
      if let back { CardButton(title: "Back", help: "Back", action: back) }
      CardButton(title: done, help: done, lit: true) { leave(false) }.keyboardShortcut(.defaultAction)
    case .done: CardButton(title: done, help: done, lit: true) { leave(true) }.keyboardShortcut(.defaultAction)
    case .choosing(let z):
      if let back { CardButton(title: "Back", help: "Back", action: back) }
      if skipLit {
        CardButton(title: "Import \(count(z))", help: "Import \(count(z))") { start(z) }.disabled(count(z) == 0)
        CardButton(title: skip, help: skip, lit: true) { leave(false) }.keyboardShortcut(.defaultAction)
      } else {
        CardButton(title: skip, help: skip) { leave(false) }.keyboardShortcut(.cancelAction)
        CardButton(title: "Import \(count(z))", help: "Import \(count(z))", lit: true) { start(z) }.keyboardShortcut(.defaultAction).disabled(count(z) == 0)
      }
    }
  }

  private func row(_ label: LocalizedStringKey, _ n: Int) -> some View {
    HStack { Text(label); Spacer(); Text(n, format: .number).foregroundStyle(.secondary).monospacedDigit() }
  }

  /* Zotero's data folder elsewhere, or reached only once picked, as in a sandboxed Papers */
  private func chooseFolder() {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.directoryURL = ZoteroLibrary.standard.deletingLastPathComponent()
    panel.prompt = String(localized: "Choose")
    guard panel.runModal() == .OK, let url = panel.url else { return }
    stage = .reading
    Task { await read(url) }
  }

  private func read(_ picked: URL? = nil) async {
    guard case .reading = stage else { return }
    let folder = picked ?? ZoteroLibrary.standard
    if let z = await Task.detached(operation: { try? ZoteroLibrary.read(folder) }).value {
      chosen = Set(z.sources.filter { $0.papers > 0 }.map(\.id))
      stage = .choosing(z)
    } else {
      stage = .missing
    }
  }

  private func count(_ z: ZoteroLibrary) -> Int {
    z.sources.filter { chosen.contains($0.id) }.reduce(0) { $0 + (onlyMine.contains($1.id) ? $1.mine : $1.papers) }
  }

  private func member(_ id: Int, of set: Binding<Set<Int>>) -> Binding<Bool> {
    Binding(get: { set.wrappedValue.contains(id) }, set: { if $0 { set.wrappedValue.insert(id) } else { set.wrappedValue.remove(id) } })
  }

  private func start(_ z: ZoteroLibrary) {
    stage = .importing(done: 0, of: count(z))
    let root = root, from = chosen, mine = onlyMine, keep = Prefs.keepOriginals
    Task.detached {
      try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
      let r = ZoteroImport.run(z, from: from, onlyMine: mine, into: Library(root: root), keepOriginals: keep) { n, of in
        Task { @MainActor in stage = .importing(done: n, of: of) }
      }
      await MainActor.run { stage = .done(r) }
    }
  }
}
