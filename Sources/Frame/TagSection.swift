/* a tag pinned is a list of its own in the sidebar, a place and not a filter: it and every tag inside it leave the
   chips */
import SwiftUI
import CommonRules

package struct TagSection<Dress: View>: View {
  package let tags: [String]                 /* every tag, a nested one after its parent */
  package let open: (tag: String, title: String)?   /* the sidebar's list open, when it is a tag's */
  package let rows: Set<String>              /* the tags the sidebar lists as places: each pinned one and those directly inside it */
  package let away: (String) -> Bool         /* a tag pinned, or inside one pinned: reached by its row, not by a chip */
  package let color: (String) -> String?
  @Binding package var filter: Set<String>
  package let inView: Set<String>            /* the tags the things shown carry, with their parents */
  package var none: LocalizedStringResource = "No papers shown"   /* a tag that would show nothing, for VoiceOver */
  package var add: (help: String, enabled: Bool, run: () -> Void)? = nil   /* nil: no + */
  @ViewBuilder package let dress: (String, TagChip) -> Dress

  package var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 8) {
        Text("Tags").sidebarHeading()
        Spacer()
        if !filter.isEmpty { Button("Clear") { filter = [] }.buttonStyle(.link).font(.caption) }
        if let add {
          Button(action: add.run) { Image(systemName: "plus") }.buttonStyle(.borderless)
            .help(add.help).accessibilityLabel(add.help).disabled(!add.enabled)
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
    if top.isEmpty && here.isEmpty { Text("No Tags").font(.caption).foregroundStyle(.secondary) }
    VStack(alignment: .leading, spacing: 8) {
      if let open, !here.isEmpty {
        VStack(alignment: .leading, spacing: 4) {
          Label(open.title, systemImage: "arrow.turn.down.right")
            .font(.caption).foregroundStyle(.secondary).labelStyle(.titleAndIcon)
          Flow(spacing: 5) { ForEach(here, id: \.self) { chip($0, small: true) } }
        }
        .padding(.vertical, 4)
      }
      Flow(spacing: 6) { ForEach(top, id: \.self) { chip($0) } }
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
  package init(tags: [String], open: (tag: String, title: String)?, rows: Set<String>, away: @escaping (String) -> Bool, color: @escaping (String) -> String?, filter: Binding<Set<String>>, inView: Set<String>, none: LocalizedStringResource = "No papers shown", add: (help: String, enabled: Bool, run: () -> Void)? = nil, @ViewBuilder dress: @escaping (String, TagChip) -> Dress) {
    self.tags = tags
    self.open = open
    self.rows = rows
    self.away = away
    self.color = color
    self._filter = filter
    self.inView = inView
    self.none = none
    self.add = add
    self.dress = dress
  }
}

package struct PinnedTagRows<Dress: View>: View {
  package let rows: [(tag: String, inside: [String])]   /* TagName.pinnedRows */
  package let open: String?                             /* the sidebar's list open, when it is a tag's */
  package let choose: (String) -> Void
  package let count: (String) -> Int
  package let color: (String) -> String?
  @Binding package var folded: Set<String>
  @ViewBuilder package let dress: (_ tag: String, _ depth: Int, _ row: PinnedTagRow) -> Dress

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
  package init(rows: [(tag: String, inside: [String])], open: String?, choose: @escaping (String) -> Void, count: @escaping (String) -> Int, color: @escaping (String) -> String?, folded: Binding<Set<String>>, @ViewBuilder dress: @escaping (_ tag: String, _ depth: Int, _ row: PinnedTagRow) -> Dress) {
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
  package let title: String
  package let count: Int
  package let chosen: Bool
  package let depth: Int
  package let mark: Color?
  package let choose: () -> Void
  package let fold: (open: Bool, toggle: () -> Void)?
  package var struck = false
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
