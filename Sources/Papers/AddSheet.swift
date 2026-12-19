import AppKit
import SwiftUI
import PapersCore

struct AddSheet: View {
  @Environment(Shelf.self) var shelf
  @State var tags: [String]
  @State private var files: [URL] = []
  let done: () -> Void
  /* the window's own text, never a copy: the card is made in the window's drop layer, outside the window's body, so a
     value handed in as it is made is the one of the window's last body, not the one just set (a failure's Edit) */
  @Binding var text: String
  @AppStorage("arxivPDF") private var pdfOnAdd = true

  init(tags: [String], text: Binding<String>, done: @escaping () -> Void) {
    _tags = State(initialValue: tags); _text = text; self.done = done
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
            Text(verbatim: "10.24963/ijcai.2020/395\n2309.16598\nActionable Recourse in Linear Classification")   /* examples, never translated; no "For example:" line, the user's choice */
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
              Button { files.removeAll { $0 == u } } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).accessibilityLabel("Remove \(u.lastPathComponent)")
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
    }
      /* closed at once on Add: the window's capsule says how the adding goes and what came of it */
      HStack(spacing: Frame.buttonGap) {
        Spacer()
        CardButton(title: "Cancel", help: "Cancel") { done() }.keyboardShortcut(.cancelAction)
        CardButton(title: "Add", help: "Add", lit: true) {
          shelf.add(Shelf.Adding(text: text, files: files, tags: tags, pdfOnAdd: pdfOnAdd))
          done()
        }
          .keyboardShortcut(.defaultAction)
          .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && files.isEmpty)
      }
      .floatingButtons()
   }
    .frame(width: 460 - 2 * Frame.floatingTextInset)
    .dropDestination(for: URL.self) { urls, _ in
      let usable = urls.filter { ["pdf", "bib"].contains($0.pathExtension.lowercased()) && !files.contains($0) }
      files += usable
      return !usable.isEmpty
    }
  }
}
