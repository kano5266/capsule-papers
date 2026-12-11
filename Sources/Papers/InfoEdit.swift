import SwiftUI
import PapersCore

@MainActor final class InfoDraft: ObservableObject {
  @Published private(set) var key: String?      /* the paper edited; none while Info is read */
  @Published var entry = BibEntry(type: "misc", key: "", fields: [])
  @Published var short = ""   /* the library's, for every paper of the venue */
  @Published var names: [String: String] = [:]  /* the authors and the editors as typed, a name a line */
  @Published var added: [String] = []           /* fields given by Add Field, shown while still empty */
  @Published var text = ""
  @Published var textProblem: String?           /* why the text typed is not read: the form stays as it last read */
  @Published var problem: String?               /* why Done did not write */
  private var shortWas = ""
  private var kept: [String: (entry: BibEntry, short: String)] = [:]

  func editing(_ key: String) -> Bool { self.key == key }
  func hasKept(_ key: String) -> Bool { kept[key] != nil }

  func begin(_ p: Paper, short: String?) {
    shortWas = short ?? ""
    if let k = kept.removeValue(forKey: p.key) { entry = k.entry; self.short = k.short } else { entry = p.entry; self.short = shortWas }
    names = Dictionary(uniqueKeysWithValues: ["author", "editor"].map { ($0, BibTeX.names(entry[$0] ?? "").joined(separator: "\n")) })
    added = []; problem = nil; textProblem = nil
    text = entry.text
    key = p.key
  }

  func cancel() { key = nil; problem = nil }

  func setNames(_ field: String, _ typed: String) {
    names[field] = typed
    entry[field] = typed.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " and ")
  }

  /* the key stays the folder's */
  func setText(_ typed: String) {
    text = typed
    guard var e = BibTeX.parse(typed).first else { textProblem = String(localized: "This is not a BibTeX entry: it needs @type{key, field = {value}, …}."); return }
    e.key = entry.key
    textProblem = nil
    entry = e
    names = Dictionary(uniqueKeysWithValues: ["author", "editor"].map { ($0, BibTeX.names(e[$0] ?? "").joined(separator: "\n")) })
  }

  @discardableResult func done(_ shelf: Shelf) -> Bool {
    guard let k = key, let p = shelf.paper(k) else { key = nil; return true }
    if textProblem != nil { problem = String(localized: "The BibTeX below does not read. Correct it, or Esc to cancel."); return false }
    if let bad = entry.fields.first(where: { !InfoFields.pairs($0.value) }) {
      problem = String(localized: "The braces { } in \(bad.name) don't pair. Esc to cancel."); return false
    }
    if entry != p.entry, let why = shelf.saveEntry(k, entry.text) { problem = why; return false }
    let venue = Paper(entry: entry, files: []).venue
    if short != shortWas, !venue.isEmpty { shelf.setVenueName(venue, short) }
    key = nil; problem = nil
    return true
  }

  func leave(_ shelf: Shelf) {
    guard let k = key else { return }
    if !done(shelf) { kept[k] = (entry, short); key = nil; problem = nil }
  }
}

struct InfoEditor: View {
  @EnvironmentObject var shelf: Shelf
  @ObservedObject var draft: InfoDraft
  @Environment(\.undoManager) private var undo
  @State private var showBib = false
  @State private var naming = false
  @State private var otherName = ""
  @FocusState private var focus: String?
  @State private var tabs: Any?                /* the key monitor that moves Tab through that order */

  /* group boxes in a scroll of their own, not a grouped Form: a Form scrolls by itself, ends in a group, and sets a
     value at the right (GroupedFormStyle) */
  var body: some View {
    let e = draft.entry
    ScrollViewReader { scroll in
      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          Color.clear.frame(height: 0).id("head")
          if let problem = draft.problem {
            Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).padding(.bottom, 12)
          }
          group {
            row(String(localized: "Type", comment: "a paper's BibTeX type")) {
              Picker(String(localized: "Type", comment: "a paper's BibTeX type"), selection: Binding(get: { e.type }, set: { draft.entry = InfoFields.retyped(draft.entry, to: $0) })) {
                ForEach(types(e), id: \.type) { t in Text(t.name).tag(t.type) }
              }
              .labelsHidden().fixedSize()
            }
            Divider()
            row(String(localized: "Key", comment: "a paper's citation key")) { Text(e.key).font(.callout.monospaced()).foregroundStyle(.secondary).textSelection(.enabled) }
          }
          group {
            row(String(localized: "Title")) { entry("title") }
            Divider()
            lines(e["author"] == nil && e["editor"] != nil ? "editor" : "author", label: String(localized: "Authors"))
          }
          .padding(.top, 14)

          heading("Published")
          group {
            ForEach(Array(InfoFields.published(e.type).enumerated()), id: \.element.field) { i, f in
              if i > 0 { Divider() }
              if f.field == InfoFields.shortName {
                row(f.label) {
                  TextField(f.label, text: $draft.short, prompt: Text("None")).labelsHidden().textFieldStyle(.plain)
                    .focused($focus, equals: InfoFields.shortName).id(InfoFields.shortName)
                }
              } else if f.field == "editor" {
                lines("editor", label: f.label)
              } else {
                row(f.label) { entry(f.field) }
              }
            }
          }
          if InfoFields.published(e.type).contains(where: { $0.field == InfoFields.shortName }) {
            Text("The short name is shown for every paper of this venue.").font(.caption).foregroundStyle(.secondary).padding(.top, 6).padding(.leading, 4)
          }

          heading("Links")
          group {
            ForEach(Array(InfoFields.links.enumerated()), id: \.element.field) { i, f in
              if i > 0 { Divider() }
              row(f.label) { entry(f.field) }
            }
          }

          heading("Abstract")
          group {
            TextEditor(text: field("abstract")).font(.body).frame(minHeight: 110).scrollContentBackground(.hidden).padding(.vertical, 6)
              .focused($focus, equals: "abstract").id("abstract")
              .overlay(alignment: .topLeading) {
                if (e["abstract"] ?? "").isEmpty { Text("None").foregroundStyle(.tertiary).padding(.leading, 5).padding(.top, 6).allowsHitTesting(false) }
              }
          }

          heading("Other Fields")
          group {
            ForEach(InfoFields.others(e, all: true) + draft.added.filter { e[$0] == nil }, id: \.self) { name in
              HStack {
                row(name, mono: true) { entry(name) }
                Button { remove(name) } label: { Image(systemName: "minus.circle") }
                  .buttonStyle(.borderless).foregroundStyle(.secondary).help("Remove \(name)").accessibilityLabel("Remove \(name)")
              }
              Divider()
            }
            Menu("Add Field") {
              ForEach(InfoFields.addable(e).filter { !draft.added.contains($0) }, id: \.self) { name in Button(name) { draft.added.append(name) } }
              Divider()
              Button("Other…") { otherName = ""; naming = true }
            }
            .menuStyle(.borderlessButton).fixedSize().padding(.vertical, 7)
          }

          Divider().padding(.top, 24)
          DisclosureGroup(isExpanded: $showBib) {
            TextEditor(text: Binding(get: { draft.text }, set: { draft.setText($0) }))
              .font(.callout.monospaced()).frame(minHeight: 220).scrollContentBackground(.hidden).focused($focus, equals: "bibtex")
              .padding(6).background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
              .padding(.top, 8)
            if let why = draft.textProblem { Text(why).font(.caption).foregroundStyle(.orange).padding(.top, 4) }
          } label: {
            Text("BibTeX").sectionHeading()
          }
          .padding(.top, 20)
          .id("bibtex")
        }
        .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(StripHandle())
      }
      .onChange(of: focus) { if let f = focus { withAnimation { scroll.scrollTo(f) } } }
    }
    .onExitCommand { cancel() }
    /* the caret put at the title's end: a field given the keys selects all it holds. Tab and ⇧Tab move through the
       form's own order, by a key monitor: AppKit's key view loop does not hold SwiftUI's text boxes */
    .onAppear {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
        focus = "title"
        DispatchQueue.main.async {
          guard let editor = NSApp.windows.lazy.compactMap({ $0.firstResponder as? NSTextView }).first(where: \.isFieldEditor) else { return }
          editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
        }
      }
      /* a Tab typed in Settings or an alert meanwhile is theirs */
      let window = NSApp.keyWindow
      tabs = EventMonitor.local(.keyDown) { e in
        guard e.keyCode == 48, e.modifierFlags.intersection([.command, .option, .control]).isEmpty,
              e.window === window, let now = focus else { return false }
        let keys = order()
        guard let i = keys.firstIndex(of: now) else { return false }
        focus = keys[(i + (e.modifierFlags.contains(.shift) ? keys.count - 1 : 1)) % keys.count]
        return true
      }
    }
    /* not while the text is typed: then it is the one writing */
    .onChange(of: draft.entry) { if focus != "bibtex" { draft.text = draft.entry.text } }
    .onDisappear {
      undo?.removeAllActions(withTarget: draft)   /* a removal's undo means nothing once the draft is gone */
      if let tabs { NSEvent.removeMonitor(tabs) }
    }
    .alert("Add Field", isPresented: $naming) {
      TextField("Field name", text: $otherName)
      Button("Add") {
        let n = otherName.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        if !n.isEmpty, draft.entry[n] == nil, !draft.added.contains(n) { draft.added.append(n) }
      }
      Button("Cancel", role: .cancel) {}
    }
  }

  private func cancel() { undo?.removeAllActions(withTarget: draft); draft.cancel() }

  private func order() -> [String] {
    let e = draft.entry
    var keys = ["title", "names:" + (e["author"] == nil && e["editor"] != nil ? "editor" : "author")]
    keys += InfoFields.published(e.type).map { $0.field == "editor" ? "names:editor" : $0.field }
    keys += InfoFields.links.map(\.field) + ["abstract"] + InfoFields.others(e, all: true) + draft.added.filter { e[$0] == nil }
    if showBib { keys.append("bibtex") }
    var seen = Set<String>()
    return keys.filter { seen.insert($0).inserted }
  }

  private func remove(_ name: String) {
    let old = draft.entry[name], wasAdded = draft.added.contains(name)
    draft.entry[name] = nil; draft.added.removeAll { $0 == name }
    undo?.registerUndo(withTarget: draft) { d in
      d.entry[name] = old
      if wasAdded || old == nil { d.added.append(name) }
    }
    undo?.setActionName(String(localized: "Remove \(name)"))
  }

  private func group<C: View>(@ViewBuilder _ content: () -> C) -> some View {
    GroupBox { VStack(alignment: .leading, spacing: 0) { content() }.padding(.horizontal, 4).frame(maxWidth: .infinity, alignment: .leading) }
  }

  private func heading(_ name: LocalizedStringKey) -> some View {
    Text(name).font(.subheadline.weight(.semibold)).padding(.top, 20).padding(.bottom, 6).padding(.leading, 4)
  }

  private func row<V: View>(_ label: String, mono: Bool = false, top: Bool = false, @ViewBuilder _ value: () -> V) -> some View {
    HStack(alignment: top ? .top : .firstTextBaseline, spacing: 12) {
      Text(label).font(mono ? .callout.monospaced() : nil).foregroundStyle(mono ? .secondary : .primary).frame(width: 92, alignment: .leading)
      value().frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(.vertical, 7)
  }

  private func entry(_ name: String) -> some View {
    TextField(name, text: field(name), prompt: Text("None"), axis: .vertical).labelsHidden().textFieldStyle(.plain)
      .focused($focus, equals: name).id(name)
  }

  /* emptied, the field is gone from the entry */
  private func field(_ name: String) -> Binding<String> {
    Binding(get: { draft.entry[name] ?? "" }, set: { draft.entry[name] = $0 })
  }

  /* the text box's own margin (its line's padding, 5) given back, so the names start where the other values do */
  private func lines(_ name: String, label: String) -> some View {
    let typed = draft.names[name] ?? ""
    let count = max(1, typed.split(separator: "\n", omittingEmptySubsequences: false).count)
    return row(label, top: true) {
      TextEditor(text: Binding(get: { typed }, set: { draft.setNames(name, $0) }))
        .font(.body).scrollContentBackground(.hidden).scrollDisabled(true)
        .focused($focus, equals: "names:" + name).id("names:" + name)
        .frame(height: CGFloat(count) * 16 + 2).padding(.leading, -5)
        .overlay(alignment: .topLeading) {
          if typed.isEmpty { Text("None").foregroundStyle(.tertiary).allowsHitTesting(false) }
        }
    }
  }

  private func types(_ e: BibEntry) -> [(type: String, name: String)] {
    let preprint = e.type == "misc" && Paper(entry: e, files: []).arXiv != nil
    let known: [(type: String, name: String)] = InfoPage.types.map { (type: $0.type, name: preprint && $0.type == "misc" ? String(localized: "Preprint") : $0.name) }
    return known.contains { $0.type == e.type } ? known : known + [(e.type, e.type)]
  }
}
