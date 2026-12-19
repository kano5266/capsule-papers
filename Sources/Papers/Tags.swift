import AppKit
import SwiftUI
import PapersCore

/* a tag's papers, or every paper's (tag nil), kept as a .bib where a LaTeX project reads it (Bibliographies.swift) */
struct BibliographyMenu: View {
  @Environment(Shelf.self) var shelf
  let tag: String?
  var body: some View {
    if let k = shelf.bibliographies.kept(for: tag) {
      Text("Bibliography kept in \(k.path)")
      Button("Show Bibliography in Finder") { shelf.bibliographies.showInFinder(tag) }
      Button("Keep It Somewhere Else…") { choose() }
      Button("Stop Keeping a Bibliography") { shelf.bibliographies.stop(tag) }
    } else {
      Button("Keep a Bibliography In…") { choose() }
    }
  }
  private func choose() {
    let panel = NSSavePanel()
    panel.title = tag.map { String(localized: "Keep a bibliography of the papers tagged \($0)") } ?? String(localized: "Keep a bibliography of every paper")
    panel.message = String(localized: "Papers keeps this file up to date.")
    panel.nameFieldStringValue = "refs.bib"
    panel.allowedContentTypes = [.init(filenameExtension: "bib") ?? .plainText]
    panel.canCreateDirectories = true
    if panel.runModal() == .OK, let url = panel.url { shelf.bibliographies.keep(tag, at: url) }
  }
}

/* a tag's phrases, from which it is suggested: Apple's model's, or the reader's own once edited, which the model never
   writes over; suggesting is off for a project's or a state's tag, which no text tells */
struct PhrasesSheet: View {
  @Environment(Shelf.self) var shelf
  @Environment(\.dismiss) private var dismiss
  let tag: String
  @State private var text = ""
  @State private var suggest = true
  private var kept: LibraryInfo.Tag { shelf.info.tags[tag] ?? LibraryInfo.Tag() }
  private var lines: [String] { text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Phrases for \(tag)").font(.headline)
      TextEditor(text: $text)
        .font(.body).scrollContentBackground(.hidden).padding(6)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.secondary.opacity(0.3)))
        .frame(height: 140)
      Toggle("Suggest", isOn: $suggest)
      HStack {
        if kept.byHand == true && TagWords.available { Button("Write Again") { shelf.writeAgain(tag); dismiss() } }
        Spacer()
        Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
        Button("Done") { shelf.setPhrases(tag, lines == (kept.phrases ?? []) ? nil : lines, suggest: suggest); dismiss() }
          .keyboardShortcut(.defaultAction)
      }
    }
    .padding(20).frame(width: 340)
    .onAppear { text = (kept.phrases ?? []).joined(separator: "\n"); suggest = kept.suggest != false }
  }
}

/* a tag dragged from the sidebar onto papers in the table; seen by Papers alone */
enum TagDrag {
  static let type = NSPasteboard.PasteboardType("local.capsule.papers.tag")
  static func provider(_ t: String) -> NSItemProvider {
    let p = NSItemProvider()
    p.registerDataRepresentation(forTypeIdentifier: type.rawValue, visibility: .ownProcess) { done in done(Data(t.utf8), nil); return nil }
    return p
  }
  static func carried(_ info: any NSDraggingInfo) -> Bool { info.draggingPasteboard.availableType(from: [type]) != nil }
  static func tag(_ info: any NSDraggingInfo) -> String? { info.draggingPasteboard.data(forType: type).flatMap { String(data: $0, encoding: .utf8) } }
}
