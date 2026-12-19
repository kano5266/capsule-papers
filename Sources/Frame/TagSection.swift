/* a tag pinned is a list of its own in the sidebar, a place and not a filter: it and every tag inside it leave the
   chips */
import SwiftUI
import CommonRules

package struct TagSection<Dress: View>: View {
  let tags: [String]                 /* every tag, a nested one after its parent */
  let open: (tag: String, title: String)?   /* the sidebar's list open, when it is a tag's */
  let rows: Set<String>              /* the tags the sidebar lists as places: each pinned one and those directly inside it */
  let away: (String) -> Bool         /* a tag pinned, or inside one pinned: reached by its row, not by a chip */
  let color: (String) -> String?
  @Binding var filter: Set<String>
  let inView: Set<String>            /* the tags the things shown carry, with their parents */
  var none: LocalizedStringResource = "No papers shown"   /* a tag that would show nothing, for VoiceOver */
  /* New Tag: its chip open after the last, and the name typed in it; nil: no + */
  var naming: (open: Binding<Bool>, give: (String) -> Void)? = nil
  @ViewBuilder let dress: (String, TagChip) -> Dress

  package var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 8) {
        Text("Tags").sidebarHeading()
        Spacer()
        if !filter.isEmpty { Button("Clear") { filter = [] }.buttonStyle(.link).font(.caption) }
        if let naming {
          Button { naming.open.wrappedValue = true } label: { Image(systemName: "plus") }.buttonStyle(.borderless)
            .help(String(localized: "New Tag") + "\n" + String(localized: "Use / to nest a tag, as in DRL paper/related work."))
            .accessibilityLabel(String(localized: "New Tag"))
        }
      }
      .padding(.top, 14).padding(.trailing, 10)
      chips.padding(.top, 5).padding(.leading, 6)
    }
  }

  @ViewBuilder private var chips: some View {
    let top = tags.filter { !$0.contains("/") && shows($0) }
    let here = open.map { children(of: $0.tag) } ?? []
    let opened = tags.filter { filter.contains($0) && !children(of: $0).isEmpty }
    let typing = naming?.open.wrappedValue == true
    if top.isEmpty && here.isEmpty && !typing { Text("No Tags").font(.caption).foregroundStyle(.secondary) }
    VStack(alignment: .leading, spacing: 8) {
      if let open, !here.isEmpty {
        VStack(alignment: .leading, spacing: 4) {
          Label(open.title, systemImage: "arrow.turn.down.right")
            .font(.caption).foregroundStyle(.secondary).labelStyle(.titleAndIcon)
          Flow(spacing: 5) { ForEach(here, id: \.self) { chip($0, small: true) } }
        }
        .padding(.vertical, 4)
      }
      Flow(spacing: 6) {
        ForEach(top, id: \.self) { chip($0) }
        if typing, let naming { NamingChip(open: naming.open, give: naming.give) }
      }
      ForEach(opened, id: \.self) { t in
        VStack(alignment: .leading, spacing: 4) {
          Label(t.replacingOccurrences(of: "/", with: " › "), systemImage: "arrow.turn.down.right")
            .font(.caption).foregroundStyle(.secondary).labelStyle(.titleAndIcon)
          Flow(spacing: 5) { ForEach(children(of: t), id: \.self) { chip($0, small: true) } }
        }
        .padding(.leading, CGFloat(t.split(separator: "/").count - 1) * 10)
      }
    }
    .padding(.vertical, 4)
  }

  private func children(of t: String) -> [String] {
    tags.filter { $0.hasPrefix(t + "/") && !$0.dropFirst(t.count + 1).contains("/") && shows($0) }
  }
  private func shows(_ t: String) -> Bool { TagName.chip(t, open: open?.tag, rows: rows, away: away) }

  private func chip(_ t: String, small: Bool = false) -> some View {
    let on = filter.contains(t), usable = on || inView.contains(t)
    return dress(t, TagChip(name: String(t.split(separator: "/").last ?? ""), color: color(t), on: on, usable: usable,
                            nested: !children(of: t).isEmpty, small: small, none: none) {
      if on { filter = filter.filter { !TagName.within($0, t) } } else if usable { filter.insert(t) }
    })
  }
  init(tags: [String], open: (tag: String, title: String)?, rows: Set<String>, away: @escaping (String) -> Bool, color: @escaping (String) -> String?, filter: Binding<Set<String>>, inView: Set<String>, none: LocalizedStringResource = "No papers shown", naming: (open: Binding<Bool>, give: (String) -> Void)? = nil, @ViewBuilder dress: @escaping (String, TagChip) -> Dress) {
    self.tags = tags
    self.open = open
    self.rows = rows
    self.away = away
    self.color = color
    self._filter = filter
    self.inView = inView
    self.none = none
    self.naming = naming
    self.dress = dress
  }
}

/* its own view, so that what is typed draws the chip again and not the section */
private struct NamingChip: View {
  @Binding var open: Bool
  let give: (String) -> Void
  @State private var text: String? = ""
  var body: some View {
    NewTagChip(text: $text) { give($0) }
      .onChange(of: text == nil) { if text == nil { open = false } }
  }
}

package struct PinnedTagRows<Dress: View>: View {
  let rows: [(tag: String, inside: [String])]   /* TagName.pinnedRows */
  let open: String?                             /* the sidebar's list open, when it is a tag's */
  let choose: (String) -> Void
  let count: (String) -> Int
  let color: (String) -> String?
  @Binding var folded: Set<String>
  @ViewBuilder let dress: (_ tag: String, _ depth: Int, _ row: PinnedTagRow) -> Dress

  package var body: some View {
    ForEach(rows, id: \.tag) { r in
      dress(r.tag, 0, row(r.tag, depth: 0, fold: r.inside.isEmpty ? nil : r.tag))
      if !folded.contains(r.tag) {
        ForEach(r.inside, id: \.self) { t in dress(t, 1, row(t, depth: 1, fold: nil)).transition(.opacity) }
      }
    }
  }
  private func row(_ t: String, depth: Int, fold: String?) -> PinnedTagRow {
    PinnedTagRow(title: String(t.split(separator: "/").last ?? ""), count: count(t), chosen: open == t, depth: depth,
                 mark: color(t).map { TagTint.of($0).mark }, choose: { choose(t) },
                 fold: fold.map { f in
                   let isOpen = !folded.contains(f)
                   return (isOpen, {
                     withAnimation(.smooth(duration: 0.2)) {
                       if isOpen { folded.insert(f); if let o = open, o != f, TagName.within(o, f) { choose(f) } } else { folded.remove(f) }
                     }
                   })
                 })
  }
  init(rows: [(tag: String, inside: [String])], open: String?, choose: @escaping (String) -> Void, count: @escaping (String) -> Int, color: @escaping (String) -> String?, folded: Binding<Set<String>>, @ViewBuilder dress: @escaping (_ tag: String, _ depth: Int, _ row: PinnedTagRow) -> Dress) {
    self.rows = rows
    self.open = open
    self.choose = choose
    self.count = count
    self.color = color
    self._folded = folded
    self.dress = dress
  }
}

package struct PinnedTagRow: View {
  let title: String
  let count: Int
  let chosen: Bool
  let depth: Int
  let mark: Color?
  let choose: () -> Void
  let fold: (open: Bool, toggle: () -> Void)?
  var struck = false
  package var body: some View {
    SidebarRow(symbol: "tag", title: title, count: count, chosen: chosen, depth: depth, mark: mark, struck: struck, choose: choose)
      .overlay(alignment: .leading) { if let fold { SidebarFold(open: fold.open, toggle: fold.toggle) } }
  }
  package init(title: String, count: Int, chosen: Bool, depth: Int, mark: Color?, choose: @escaping () -> Void, fold: (open: Bool, toggle: () -> Void)?, struck: Bool = false) {
    self.title = title
    self.count = count
    self.chosen = chosen
    self.depth = depth
    self.mark = mark
    self.choose = choose
    self.fold = fold
    self.struck = struck
  }
}
