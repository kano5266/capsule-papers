import AppKit
import SwiftUI
import PapersCore

struct AddSheet: View {
  @Environment(Shelf.self) var shelf
  @State var tags: [String]
  @State var files: [URL]
  let done: () -> Void
  @State private var text = ""
  @AppStorage("arxivPDF") private var pdfOnAdd = true
  @State private var working = false
  @State private var lookup: Task<Void, Never>?
  @State private var step: (done: Int, total: Int) = (0, 0)
  @State private var results: [Shelf.AddResult] = []

  init(tags: [String], files: [URL], text: String = "", done: @escaping () -> Void) {
    _tags = State(initialValue: tags); _files = State(initialValue: files); _text = State(initialValue: text); self.done = done
  }

  /* a plain floating card (FloatingCard.swift): its words 18 in, its buttons 8 from the edges, the field in a card's white */
  var body: some View {
   VStack(alignment: .leading, spacing: 0) {
    VStack(alignment: .leading, spacing: 12) {
      Text("Add Papers").font(.title3.weight(.semibold))
      Text("DOIs, arXiv IDs, titles or BibTeX, one per line. You can also drop PDFs or .bib files here.")
        .font(.callout).foregroundStyle(.secondary)
      TextEditor(text: $text)
        .font(.callout.monospaced()).frame(height: 110).scrollContentBackground(.hidden)
        .keysOnceSettled()
        .padding(6).cardField(lines: true)
        .overlay(alignment: .topLeading) {
          if text.isEmpty {
            Text(verbatim: "10.24963/ijcai.2020/395\n2309.16598\nActionable Recourse in Linear Classification")   /* examples, never translated */
              .font(.callout.monospaced()).foregroundStyle(.tertiary).padding(.horizontal, 11).padding(.vertical, 6).allowsHitTesting(false)
          }
        }
      if !files.isEmpty {
        VStack(alignment: .leading, spacing: 3) {
          ForEach(files, id: \.self) { u in
            HStack(spacing: 6) {
              Image(systemName: u.pathExtension.lowercased() == "bib" ? "books.vertical" : "doc").foregroundStyle(.secondary)
              Text(u.lastPathComponent).font(.callout).lineLimit(1).truncationMode(.middle)
              Spacer()
              if !working && results.isEmpty { Button { files.removeAll { $0 == u } } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).accessibilityLabel("Remove \(u.lastPathComponent)") }
            }
          }
        }
      }
      HStack(spacing: 6) {
        Text("Tags").font(.callout).foregroundStyle(.secondary)
        if tags.isEmpty { Text("None").font(.callout).foregroundStyle(.tertiary) }
        ForEach(tags, id: \.self) { t in
          HStack(spacing: 4) {
            Text(t)
            Button { tags.removeAll { $0 == t } } label: { Image(systemName: "xmark").imageScale(.small) }.buttonStyle(.plain).foregroundStyle(.secondary)
              .accessibilityLabel("Remove \(t)")
          }
          .font(.callout).padding(.horizontal, 8).padding(.vertical, 3)
          .modifier(TagFill(color: shelf.info.color(of: t), on: false))
        }
      }
      Toggle("Find the PDF", isOn: $pdfOnAdd).font(.callout)
      if !results.isEmpty {
        VStack(alignment: .leading, spacing: 4) {
          ForEach(results) { r in
            Label(r.text, systemImage: r.ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
              .font(.callout).foregroundStyle(r.ok ? AnyShapeStyle(.primary) : AnyShapeStyle(.orange))
          }
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
      }
    }
      HStack(spacing: Frame.buttonGap) {
        if working {
          ProgressView().controlSize(.small)
          Text(step.total > 1 ? "Looking up… \(min(step.done + 1, step.total)) of \(step.total)" : "Looking up…").font(.callout).foregroundStyle(.secondary)
        }
        Spacer()
        if results.isEmpty {
          CardButton(title: "Cancel", help: "Cancel") { if working { lookup?.cancel() } else { done() } }.keyboardShortcut(.cancelAction)
          CardButton(title: "Add", help: "Add", lit: true) { run() }.keyboardShortcut(.defaultAction)
            .disabled(working || (text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && files.isEmpty))
        } else {
          CardButton(title: "Add More", help: "Add More") { results = []; text = ""; files = [] }
          CardButton(title: "Done", help: "Done", lit: true) { done() }.keyboardShortcut(.defaultAction)
        }
      }
      .floatingButtons()
   }
    .frame(width: 460 - 2 * Frame.floatingTextInset)
    .dropDestination(for: URL.self) { urls, _ in
      let usable = urls.filter { ["pdf", "bib"].contains($0.pathExtension.lowercased()) && !files.contains($0) }
      files += usable
      return !usable.isEmpty
    }
    .onAppear { if !files.isEmpty || !text.isEmpty { run() } }   /* pasted on the list: added at once */
  }

  private func run() {
    working = true
    lookup = Task {
      let out = await shelf.add(text: text, files: files, tags: tags, pdfOnAdd: pdfOnAdd) { d, t in step = (d, t) }
      results = out.isEmpty && Task.isCancelled ? [Shelf.AddResult(text: String(localized: "Stopped before anything was added"), ok: false)] : out
      working = false
      lookup = nil
    }
  }
}

