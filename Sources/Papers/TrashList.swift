import AppKit
import SwiftUI
import PapersCore

struct StrayList: View {
  @EnvironmentObject var shelf: Shelf
  var body: some View {
    List(shelf.strays) { s in
      HStack {
        Image(systemName: "folder").foregroundStyle(.orange)
        VStack(alignment: .leading) {
          Text(s.name)
          Text(s.files.isEmpty ? String(localized: "empty", comment: "a folder with nothing in it") : s.files.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
        }
        Spacer()
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([shelf.root.appendingPathComponent(s.name)]) }
        Button("Move to Trash") { shelf.trashStray(s.name) }
      }
    }
  }
}

/* ---------- the Trash ---------- */

/* the Trash as a tree: a deleted paper with the files deleted from it before it went, every other item alone */
struct TrashRow: Identifiable, Equatable {
  let item: TrashItem
  let children: [TrashRow]?
  var id: String { item.id }
}

/* a paper with files deleted from it earlier asks whether to restore them too: separate deletions were separate
   decisions */
struct TrashList: View {
  @EnvironmentObject var shelf: Shelf
  @Binding var selection: TrashItem.ID?
  var query = ""
  @State private var purging: TrashRow?
  @State private var restoring: TrashRow?

  private var shown: [TrashRow] {
    let words = Search.words(query)
    guard !words.isEmpty else { return shelf.trashRows }
    func hit(_ i: TrashItem) -> Bool {
      let hay = Search.fold([i.title, i.key, i.file ?? ""].joined(separator: " "))
      return words.allSatisfy { Search.has(hay, $0) }
    }
    return shelf.trashRows.compactMap { r in
      if hit(r.item) { return r }
      let kids = (r.children ?? []).filter { hit($0.item) }
      return kids.isEmpty ? nil : TrashRow(item: r.item, children: kids)
    }
  }

  /* Empty is the papers card's header button (Window.swift) */
  @ViewBuilder var body: some View {
    if shelf.trashRows.isEmpty {
      Text("The Trash is empty.").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
    } else if shown.isEmpty {
      Text("No Results").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
    } else {
      Table(shown, children: \.children, selection: $selection) {
        TableColumn("Name") { r in
          Label { Text(r.item.title).lineLimit(1) } icon: { Image(systemName: TrashList.symbol(r.item)) }
        }
        .width(min: 200, ideal: 380)
        TableColumn("What") { r in Text(TrashList.what(r)).foregroundStyle(.secondary) }.width(min: 100, ideal: 220)
        TableColumn("Deleted") { r in Text(r.item.trashed, format: .dateTime.day().month().hour().minute()).monospacedDigit().foregroundStyle(.secondary) }.width(120)
      }
      .tableStyle(.inset(alternatesRowBackgrounds: false))
      .contextMenu(forSelectionType: TrashItem.ID.self) { ids in
        if let r = row(ids.first) {
          Button("Restore") { restore(r) }
          Divider()
          Button("Delete Immediately…") { purging = r }
        }
      } primaryAction: { ids in if let r = row(ids.first) { restore(r) } }
      .onDeleteCommand { if let r = row(selection) { purging = r } }
      .alert("Delete “\(purging?.item.title ?? "")” immediately?", item: $purging) { r in
        Button("Delete", role: .destructive) { selection = nil; shelf.purge(r) }
        Button("Cancel", role: .cancel) {}
      } message: { _ in
        Text("You can’t undo this action.")
      }
      .confirmationDialog("Restore “\(restoring?.item.title ?? "")”?", item: $restoring) { r in
        Button(inflected("Restore with Its ^[\(r.children?.count ?? 0) File](inflect: true)")) { selection = nil; shelf.restore(r, withFiles: true) }
        Button("Restore the Paper Only") { selection = nil; shelf.restore(r, withFiles: false) }
        Button("Cancel", role: .cancel) {}
      } message: { _ in
        Text("Some of its files were deleted separately.")
      }
    }
  }

  private func row(_ id: TrashItem.ID?) -> TrashRow? {
    for r in shelf.trashRows {
      if r.id == id { return r }
      if let c = r.children?.first(where: { $0.id == id }) { return c }
    }
    return nil
  }
  private func restore(_ r: TrashRow) {
    if (r.children?.count ?? 0) > 0 { restoring = r } else { selection = nil; shelf.restore(r.item) }
  }

  static func symbol(_ i: TrashItem) -> String { i.kind == .paper ? "doc.text" : i.kind == .file ? Row.symbol(i.file ?? "") : "folder" }
  static func what(_ r: TrashRow) -> String {
    switch r.item.kind {
    case .paper: (r.children?.isEmpty ?? true) ? String(localized: "Paper") : inflected("Paper and ^[\(r.children!.count) file](inflect: true)")
    case .file: String(localized: "File of \(r.item.key)")
    case .folder: String(localized: "Folder")
    }
  }
}

struct RestoreButton: View {
  @Environment(\.cardGlass) private var glass
  @EnvironmentObject var shelf: Shelf
  let row: TrashRow
  var body: some View {
    let files = row.children ?? []
    Group {
      if files.isEmpty {
        Button { shelf.restore(row.item) } label: { Text("Restore").padding(.horizontal, 14).frame(height: Frame.button).contentShape(Capsule()) }
          .buttonStyle(.plain)
      } else {
        Menu {
          Button("Restore Paper Only") { shelf.restore(row, withFiles: false) }
        } label: {
          Text("Restore")
        } primaryAction: {
          shelf.restore(row, withFiles: true)
        }
        .menuStyle(.button).buttonStyle(.plain).fixedSize()
        .padding(.horizontal, 12).frame(height: Frame.button)
      }
    }
    .glassEffect((glass ?? .regular).interactive(), in: Capsule())
    .help(files.isEmpty ? String(localized: "Restore") : files.count == 1 ? String(localized: "Restore with the file deleted before it") : String(localized: "Restore with the \(files.count) files deleted before it"))
  }
}

struct TrashDetail: View {
  @EnvironmentObject var shelf: Shelf
  let row: TrashRow?
  var body: some View {
    if let row {
      let item = row.item, files = row.children ?? []
      VStack(alignment: .leading, spacing: 8) {
        Text(TrashList.what(row)).font(.caption).foregroundStyle(.secondary).padding(.top, 10)
        Text(item.title).font(.title2.weight(.semibold))
        Text("Deleted \(item.trashed.formatted(date: .long, time: .shortened))").foregroundStyle(.secondary)
        if !files.isEmpty {
          Text(files.count == 1 ? String(localized: "Deleted before it, and restored with it") : String(localized: "Deleted before it, \(files.count) files, and restored with it"))
            .sectionHeading().padding(.top, 14)
          VStack(alignment: .leading, spacing: 4) {
            ForEach(files.compactMap(\.item.file), id: \.self) { f in
              Label { Text(f).font(.system(.callout, design: .monospaced)) } icon: { Image(systemName: Row.symbol(f)) }
            }
          }
        }
        Spacer()
      }
      .padding(20).frame(maxWidth: .infinity, alignment: .leading)
    } else {
      Text("No Selection")
        .foregroundStyle(.secondary).multilineTextAlignment(.center).padding().frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }
}

