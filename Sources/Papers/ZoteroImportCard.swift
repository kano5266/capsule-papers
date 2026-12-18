/* Import from Zotero, on Welcome's last card and in a sheet over Settings › Library: the libraries in Zotero's data
   folder, each chosen or not, a group's narrowed if asked to the papers this Zotero account added; then the import run
   off the main thread into the library at `root`, and what it brought in. Zotero's own files are only read */
import SwiftUI
import PapersCore

struct ZoteroImportCard: View {
  let root: URL
  let name: String
  let skip: LocalizedStringKey, done: LocalizedStringKey
  var back: (() -> Void)? = nil   /* Welcome's card before, offered until an import starts */
  var skipFirst = false   /* `skip` the default button, as Welcome's way on; Import an action inside the content, recommended by neither */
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
      Image(systemName: "square.and.arrow.down").font(.system(size: 44)).foregroundStyle((AppColour(rawValue: colour) ?? .blue).pen).frame(height: 88)
      Text("Import from Zotero").font(.title2.weight(.semibold)).padding(.top, 10)
      Text("Collections become tags.").foregroundStyle(.secondary).padding(.top, 6)
      content.padding(.top, 18)
      HStack {
        Spacer()
        buttons
      }
      .controlSize(.large).padding(.top, 22)
    }
    .padding(28)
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
        Button("Choose Zotero Folder…") { chooseFolder() }
      }
    case .choosing(let z):
      VStack(alignment: .leading, spacing: 8) {
        VStack(spacing: 0) {
          ForEach(Array(z.sources.enumerated()), id: \.element.id) { i, s in
            if i > 0 { Divider() }
            VStack(alignment: .leading, spacing: 8) {
              HStack {
                Toggle(isOn: member(s.id, of: $chosen)) { Text(s.name) }
                Spacer()
                Text(inflected("^[\(s.papers) paper](inflect: true)")).foregroundStyle(.secondary)
              }
              if s.isGroup, chosen.contains(s.id) {
                Toggle("Only papers I added (\(s.mine))", isOn: member(s.id, of: $onlyMine)).padding(.leading, 20)
              }
            }
            .padding(.vertical, 10)
          }
        }
        .padding(.horizontal, 14)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.04)))
        HStack {
          Text("Brought into “\(name)”. Zotero is left unchanged.").font(.callout).foregroundStyle(.secondary)
          Spacer()
          Button("Import \(count(z))") { start(z) }.disabled(count(z) == 0)
        }
      }
    case .importing(let done, let of):
      ProgressView(value: Double(done), total: Double(max(of, 1))) { Text("Importing \(done) of \(of)…") }
    case .done(let r):
      VStack(spacing: 8) {
        row("Papers added", r.new)
        if r.merged > 0 { row("Merged with papers already here", r.merged) }
        row("PDF files", r.pdfs)
        if r.missing > 0 { row("PDF files not in Zotero's storage", r.missing) }
        if r.notes > 0 { row("Notes", r.notes) }
        if r.annotations > 0 { row("Annotations", r.annotations) }
      }
      .padding(14)
      .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.04)))
    }
  }

  @ViewBuilder private var buttons: some View {
    switch stage {
    case .reading: EmptyView()
    case .importing:
      if let back { Button("Back", action: back).disabled(true) }
      Button(skip) {}.disabled(true)
    case .missing:
      if let back { Button("Back", action: back) }
      Button(done) { leave(false) }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
    case .done: Button(done) { leave(true) }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
    case .choosing(let z):
      if let back { Button("Back", action: back) }
      if skipFirst { Button(skip) { leave(false) }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction) }
      else { Button(skip) { leave(false) }.keyboardShortcut(.cancelAction) }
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
    let root = root, from = chosen, mine = onlyMine
    Task.detached {
      try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
      let r = ZoteroImport.run(z, from: from, onlyMine: mine, into: Library(root: root)) { n, of in
        Task { @MainActor in stage = .importing(done: n, of: of) }
      }
      await MainActor.run { stage = .done(r) }
    }
  }
}
