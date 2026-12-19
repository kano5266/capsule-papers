import SwiftUI
import CommonRules

/// What a library sidebar needs of the app's tags.
package struct SidebarTags {
  let rows: [(tag: String, inside: [String])]   /* TagName.pinnedRows */
  let all: [String]                             /* every tag, a nested one after its parent */
  let count: (String) -> Int
  let color: (String) -> String?               /* as shown, a parent's colour given to the tags inside it */
  let kept: (String) -> String?                /* the tag's own, for the menu's tick */
  let pinned: (String) -> Bool
  let pin: (String, Bool) -> Void
  let setColor: (String, String) -> Void
  let rename: (String, String) -> Void         /* the old name, the name typed */
  let remove: (String) -> Void
  let removing: (String) -> String             /* the Remove Tag alert's sentence */
  let none: LocalizedStringResource            /* a chip that would show nothing, for VoiceOver */
  let newTag: (String) -> Void                 /* the name typed in New Tag's chip */
  let naming: Binding<Bool>                    /* New Tag's chip open after the last tag: by the +, or by File ▸ New Tag… */
  package init(rows: [(tag: String, inside: [String])], all: [String], count: @escaping (String) -> Int, color: @escaping (String) -> String?, kept: @escaping (String) -> String?, pinned: @escaping (String) -> Bool, pin: @escaping (String, Bool) -> Void, setColor: @escaping (String, String) -> Void, rename: @escaping (String, String) -> Void, remove: @escaping (String) -> Void, removing: @escaping (String) -> String, none: LocalizedStringResource, newTag: @escaping (String) -> Void, naming: Binding<Bool>) {
    self.rows = rows
    self.all = all
    self.count = count
    self.color = color
    self.kept = kept
    self.pinned = pinned
    self.pin = pin
    self.setColor = setColor
    self.rename = rename
    self.remove = remove
    self.removing = removing
    self.none = none
    self.newTag = newTag
    self.naming = naming
  }
}

/// An app's own item in a tag's menu, between Color and Rename Tag.
package struct TagMenuItem {
  let title: LocalizedStringResource
  var onRows = true
  var onChips = true
  var enabled: () -> Bool = { true }
  let run: (String) -> Void
  package init(_ title: LocalizedStringResource, onRows: Bool = true, onChips: Bool = true, enabled: @escaping () -> Bool = { true }, run: @escaping (String) -> Void) {
    self.title = title
    self.onRows = onRows
    self.onChips = onChips
    self.enabled = enabled
    self.run = run
  }
}

/* a scroll view, not the system's sidebar list, where the tags are one row that a right-click outlines whole; measured
   on that list: rows 32 apart, the chosen one inset 10, icons centred 28 in, names at 46, counts ending 21 from the
   right */
package struct LibrarySidebar<Place: Hashable, Heading: View, Before: View, After: View>: View {
  let chosen: Place
  let choose: (Place) -> Void
  let before: [Place]
  let after: [Place]
  let place: (String) -> Place                   /* a pinned tag's */
  let open: (tag: String, title: String)?        /* the list open, when it is a tag's: its chips shown */
  let tags: SidebarTags
  @Binding var folded: Set<String>
  @Binding var filter: Set<String>
  let inView: Set<String>
  var items: [TagMenuItem] = []
  /* the app's own section of a tag's menu, after Color, for items that change with the tag */
  var section: ((_ tag: String) -> AnyView)? = nil
  /* the app's drop target over a tag, told whether something it takes is over it; nil: nothing is dropped on a tag */
  var drop: ((_ tag: String, _ over: @escaping (Bool) -> Void) -> AnyView)? = nil
  var chip: (_ tag: String, _ chip: AnyView) -> AnyView = { $1 }
  /* what a tag's row or chip carries when dragged; nil: a tag is not dragged */
  var drag: ((_ tag: String) -> NSItemProvider)? = nil
  @ViewBuilder let heading: () -> Heading
  @ViewBuilder let rowsBefore: () -> Before
  @ViewBuilder let rowsAfter: () -> After
  @Environment(\.appColour) private var colour
  @State private var dropOn: String?
  @State private var renaming: String?
  @State private var removing: String?
  @State private var newName = ""

  private var places: [Place] { before + TagName.shownRows(tags.rows, folded: folded).map(place) + after }
  private var openTag: String? { tags.rows.lazy.flatMap { [$0.tag] + $0.inside }.first { place($0) == chosen } }

  package var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        heading()
        rowsBefore()
        PinnedTagRows(rows: tags.rows, open: openTag, choose: { choose(place($0)) }, count: tags.count, color: tags.color,
                      folded: $folded) { t, _, row in
          dragged(dropped(row, t), t).contextMenu { menu(t, chip: false) }
        }
        rowsAfter()
        TagSection(tags: tags.all, open: open, rows: Set(tags.rows.flatMap { [$0.tag] + $0.inside }),
                   away: { [rows = tags.rows] t in TagName.pinnedAway(t, rows.map(\.tag)) }, color: tags.color,
                   filter: $filter, inView: inView, none: tags.none, naming: (tags.naming, tags.newTag)) { t, chip in
          self.chip(t, AnyView(dragged(dropped(chip, t, chip: true), t).contextMenu { menu(t, chip: true) }))
        }
      }
      .sidebarFolds(tags.rows)
      .padding(.horizontal, Frame.sidebarRowsInset).padding(.bottom, 12)
    }
    .scrollIndicators(.automatic)
    .focusable().focusEffectDisabled()
    .onMoveCommand { d in   /* as the system's sidebar */
      let ps = places, at = ps.firstIndex(of: chosen) ?? 0
      if d == .up, at > 0 { choose(ps[at - 1]) } else if d == .down, at < ps.count - 1 { choose(ps[at + 1]) }
    }
    .alert("Rename Tag", item: $renaming) { old in
      TextField("Name", text: $newName)
      Button("Rename") { tags.rename(old, newName) }
      Button("Cancel", role: .cancel) {}
    } message: { _ in
      Text("Use / to nest a tag.")
    }
    .alert("Remove the tag \(removing ?? "")?", item: $removing) { t in
      Button("Remove", role: .destructive) { tags.remove(t) }
      Button("Cancel", role: .cancel) {}
    } message: { t in
      Text(tags.removing(t))
    }
  }

  @ViewBuilder private func dropped(_ v: some View, _ t: String, chip: Bool = false) -> some View {
    if let drop {
      v.overlay { drop(t) { dropOn = $0 ? t : (dropOn == t ? nil : dropOn) } }
        .sidebarDropRing(dropOn == t, chip: chip)
    } else {
      v
    }
  }

  @ViewBuilder private func dragged(_ v: some View, _ t: String) -> some View {
    if let drag { v.onDrag { drag(t) } } else { v }
  }

  @ViewBuilder private func menu(_ t: String, chip: Bool) -> some View {
    if chip { Button("Pin to Sidebar") { tags.pin(t, true) }; Divider() }
    else if tags.pinned(t) { Button("Unpin from Sidebar") { tags.pin(t, false) }; Divider() }
    TagColorMenu(kept: tags.kept(t)) { tags.setColor(t, $0) }
    Divider()
    if let section { section(t); Divider() }
    let own = items.filter { chip ? $0.onChips : $0.onRows }
    if !own.isEmpty {
      ForEach(own.indices, id: \.self) { i in Button(String(localized: own[i].title)) { own[i].run(t) }.disabled(!own[i].enabled()) }
      Divider()
    }
    Button("Rename Tag…") { newName = t; renaming = t }
    Button("Remove Tag…", role: .destructive) { removing = t }
  }

  package init(chosen: Place, choose: @escaping (Place) -> Void, before: [Place], after: [Place], place: @escaping (String) -> Place, open: (tag: String, title: String)?, tags: SidebarTags, folded: Binding<Set<String>>, filter: Binding<Set<String>>, inView: Set<String>, items: [TagMenuItem] = [], section: ((_ tag: String) -> AnyView)? = nil, drop: ((_ tag: String, _ over: @escaping (Bool) -> Void) -> AnyView)? = nil, chip: @escaping (_ tag: String, _ chip: AnyView) -> AnyView = { $1 }, drag: ((_ tag: String) -> NSItemProvider)? = nil, @ViewBuilder heading: @escaping () -> Heading, @ViewBuilder before rowsBefore: @escaping () -> Before, @ViewBuilder after rowsAfter: @escaping () -> After) {
    self.chosen = chosen
    self.choose = choose
    self.before = before
    self.after = after
    self.place = place
    self.open = open
    self.tags = tags
    self._folded = folded
    self._filter = filter
    self.inView = inView
    self.items = items
    self.section = section
    self.drop = drop
    self.chip = chip
    self.drag = drag
    self.heading = heading
    self.rowsBefore = rowsBefore
    self.rowsAfter = rowsAfter
  }
}

extension View {
  /// The ring round a sidebar row, or a tag's chip, while something it takes is dragged over it.
  package func sidebarDropRing(_ on: Bool, chip: Bool = false) -> some View { modifier(SidebarDropRing(on: on, chip: chip)) }

  /// A library sidebar's folded pins kept in `defaults` by `scope` (a library, a notebook), "foldedPins". A scope this
  /// Mac has kept none for shows its pins with tags inside them folded, once those are known.
  package func keepsFolds(_ folded: Binding<Set<String>>, rows: [(tag: String, inside: [String])], scope: String, in defaults: UserDefaults = .standard) -> some View {
    modifier(KeptFolds(folded: folded, rows: rows, scope: scope, defaults: defaults))
  }
}

private struct SidebarDropRing: ViewModifier {
  let on: Bool
  let chip: Bool
  @Environment(\.appColour) private var colour
  func body(content: Content) -> some View {
    content.overlay {
      if on {
        if chip { Capsule().strokeBorder(colour.pen, lineWidth: 2).allowsHitTesting(false) }
        else { RoundedRectangle(cornerRadius: Frame.sidebarRowRadius).strokeBorder(colour.pen, lineWidth: 2).allowsHitTesting(false) }
      }
    }
  }
}

private struct KeptFolds: ViewModifier {
  @Binding var folded: Set<String>
  let rows: [(tag: String, inside: [String])]
  let scope: String
  let defaults: UserDefaults
  private static let key = "foldedPins"

  func body(content: Content) -> some View {
    content
      .onChange(of: scope, initial: true) { folded = Set(kept()[scope] ?? []); foldAtFirst() }
      /* a library's pinned tags are known only once it is read */
      .onChange(of: rows.flatMap { [$0.tag] + $0.inside }) { foldAtFirst() }
      .onChange(of: folded) {
        var all = kept(); all[scope] = folded.sorted()   /* kept even when empty: none folded is a choice */
        defaults.set(all, forKey: Self.key)
      }
  }
  private func kept() -> [String: [String]] { defaults.dictionary(forKey: Self.key) as? [String: [String]] ?? [:] }
  private func foldAtFirst() {
    guard kept()[scope] == nil else { return }
    let all = Set(rows.filter { !$0.inside.isEmpty }.map(\.tag))
    if !all.isEmpty { folded = all }
  }
}
