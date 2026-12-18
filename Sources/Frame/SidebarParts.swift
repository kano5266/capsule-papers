import SwiftUI

/* chosen as the mouse goes down, as the Finder's, Mail's and Zotero's sidebars choose, where a button acts as it is let
   go; the button stays, for the keyboard and VoiceOver */
package struct SidebarRow: View {
  package let symbol: String
  package let title: String
  package let count: Int
  package let chosen: Bool
  package var depth = 0
  package var mark: Color? = nil
  package var markDims = true
  package var pen: Color? = nil
  package var struck = false
  package let choose: () -> Void
  @AppSetting(\.appColour, "SidebarRow") private var colour
  @Environment(\.sidebarFoldRoom) private var foldRoom
  @Environment(\.controlActiveState) private var state

  package var body: some View {
    let lit = state == .key || state == .active
    Button { if !chosen { choose() } } label: {
      HStack(spacing: Frame.buttonGap) {
        Image(systemName: symbol).imageScale(.large)
          .foregroundStyle(mark.map { AnyShapeStyle($0.opacity(lit || !markDims ? 1 : 0.5)) }
                           ?? (lit ? AnyShapeStyle(pen ?? colour.pen) : AnyShapeStyle(.tertiary)))
          .frame(width: Frame.sidebarSymbol)
        Text(title).fontWeight(chosen ? .semibold : .regular).strikethrough(struck).lineLimit(1)
          .foregroundStyle(lit ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))   /* dimmed behind, as the system's */
        Spacer(minLength: 6)
        if count > 0 {
          Text("\(count)").font(.subheadline).monospacedDigit().foregroundStyle(lit ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tertiary))
        }
      }
      .padding(.leading, Frame.sidebarRowInside + foldRoom + CGFloat(depth) * Frame.sidebarLevel).padding(.trailing, Frame.sidebarRowInside)
      .frame(height: Frame.sidebarRow)
      .background { if chosen { ChosenRowGlass(shape: RoundedRectangle(cornerRadius: Frame.sidebarRowRadius)) } }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged { _ in if !chosen { choose() } })
    .padding(.vertical, Frame.sidebarRowGap / 2)
    .accessibilityAddTraits(chosen ? .isSelected : [])
  }
  package init(symbol: String, title: String, count: Int, chosen: Bool, depth: Int = 0, mark: Color? = nil, markDims: Bool = true, pen: Color? = nil, struck: Bool = false, choose: @escaping () -> Void) {
    self.symbol = symbol
    self.title = title
    self.count = count
    self.chosen = chosen
    self.depth = depth
    self.mark = mark
    self.markDims = markDims
    self.pen = pen
    self.struck = struck
    self.choose = choose
  }
}

/* in the card's margin, so the icons stay in one column */
package struct SidebarFold: View {
  package let open: Bool
  package let toggle: () -> Void
  package var body: some View {
    Button(action: toggle) {
      /* one arrow turned, so an animated fold turns it as the rows come */
      Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(.tertiary)
        .rotationEffect(.degrees(open ? 90 : 0))
        .frame(width: Frame.sidebarFold, height: 30).contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .padding(.leading, Frame.sidebarFoldInset)
    .accessibilityLabel(open ? String(localized: "Collapse") : String(localized: "Expand"))
  }
  package init(open: Bool, toggle: @escaping () -> Void) { self.open = open; self.toggle = toggle }
}

/* not AppKit's search field, which draws a bezel of its own that reads as a box beside the glass buttons. `find` is
   handed what puts the keys in it, for an app's Find (⌘F) */
package struct SearchField: View {
  @Binding package var text: String
  package let prompt: LocalizedStringResource
  package var find: ((@escaping () -> Void) -> Void)? = nil
  package var exit: (() -> Void)? = nil   /* after Esc has cleared it */
  package var joined = false   /* to a glass button that closes and clears it (FoldingSearch): its inset, no clear mark of its own */
  package var steps: FindSteps? = nil
  /* held by FoldingSearch, outside the glass's morph: asked from the field's own appearing, made inside the morph, the
     ask is sometimes dropped */
  package var focus: FocusState<Bool>.Binding? = nil
  @AppSetting(\.cardGlass, "SearchField") private var appGlass
  @Environment(\.buttonSize) private var buttonSize
  @FocusState private var focused: Bool

  private var keys: FocusState<Bool>.Binding { focus ?? $focused }

  package var body: some View {
    HStack(spacing: joined ? 4 : 6) {
      Image(systemName: "magnifyingglass").foregroundStyle(.secondary).padding(.leading, joined ? 4 : 0)
      TextField(String(localized: prompt), text: $text).textFieldStyle(.plain).focused(keys)
        .onSubmit { steps?.step(1) }
        .onKeyPress(.return, phases: .down) { press in
          guard let steps, press.modifiers.contains(.shift) else { return .ignored }
          steps.step(-1); return .handled
        }
        .onExitCommand { text = ""; exit?() }
      if !text.isEmpty, let steps, steps.count > 0 || !steps.seeking {
        (steps.count == 0 ? Text("No Results") : Text("\(steps.at + 1) of \(steps.count)", comment: "Search: the match shown of all found"))
          .font(.subheadline).monospacedDigit().foregroundStyle(.secondary).lineLimit(1).fixedSize()
        FindStep(symbol: "chevron.up", help: steps.previousHelp) { steps.step(-1) }.disabled(steps.count == 0)
        FindStep(symbol: "chevron.down", help: steps.nextHelp) { steps.step(1) }.disabled(steps.count == 0)
      }
      if !text.isEmpty, !joined {
        Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.accessibilityLabel("Clear Search")
          .buttonStyle(.plain).help("Clear the search")
      }
    }
    .padding(.leading, joined ? 10 : 11).padding(.trailing, steps != nil ? 2 : 11)
    .frame(height: buttonSize.size)
    .contentShape(Capsule())
    .onTapGesture { keys.wrappedValue = true }
    .rimmedGlass(joined ? (appGlass ?? .regular).interactive() : appGlass ?? .regular, in: Capsule())
    .onAppear { find?({ keys.wrappedValue = true }) }
    .titleBarContent()
  }
  package init(text: Binding<String>, prompt: LocalizedStringResource, find: ((@escaping () -> Void) -> Void)? = nil, exit: (() -> Void)? = nil, joined: Bool = false, steps: FindSteps? = nil, focus: FocusState<Bool>.Binding? = nil) {
    self._text = text
    self.prompt = prompt
    self.find = find
    self.exit = exit
    self.joined = joined
    self.steps = steps
    self.focus = focus
  }
}

/* a search that finds in a document rather than filtering a list: the count, the steps to the previous and next match,
   Return and ⇧Return stepping. `seeking`: still finding, so the count says nothing yet rather than "No Results" */
package struct FindSteps {
  package var count: Int
  package var at: Int
  package var seeking: Bool
  package var previousHelp: LocalizedStringResource
  package var nextHelp: LocalizedStringResource
  package var step: (Int) -> Void
  package init(count: Int, at: Int, seeking: Bool = false, previousHelp: LocalizedStringResource = "Previous (⇧Return)", nextHelp: LocalizedStringResource = "Next (Return)", step: @escaping (Int) -> Void) {
    self.count = count
    self.at = at
    self.seeking = seeking
    self.previousHelp = previousHelp
    self.nextHelp = nextHelp
    self.step = step
  }
}

/* inside the field's glass, so no glass of its own: lit on hover, not darkened when pressed */
private struct FindStep: View {
  let symbol: String, help: LocalizedStringResource
  let action: () -> Void
  @State private var over = false
  @Environment(\.isEnabled) private var enabled
  var body: some View {
    Button(action: action) {
      Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).frame(width: 22, height: 22)
        .foregroundStyle(enabled ? .primary : .tertiary)
        .background(Circle().fill(Color.primary.opacity(over && enabled ? 0.09 : 0)))
        .contentShape(Circle())
    }
    .buttonStyle(.plain).help(Text(help)).onHover { over = $0 }
  }
}

/* a search that folds into a round button and opens into the field joined to it, the button then Done or Clear; Esc
   clears and folds it. Unfolded (`folds` false) it is the plain field. Its glass is joined in the caller's
   GlassEffectContainer. The app keeps `SearchFold` to open it from its Find (⌘F) and to know whether it is open */
@MainActor @Observable package final class SearchFold {
  package var open = false
  fileprivate var keys: (() -> Void)?   /* while the field is shown */
  package var motion = Animation.smooth(duration: 0.25)
  package init() {}
  /* the app's Find: the keys into the field, opening it first if it is folded; opened, FoldingSearch gives the field
     the keys a turn later */
  package func find() {
    if let keys { keys() } else { withAnimation(motion) { open = true } }
  }
}

package struct FoldingSearch: View {
  @Binding package var text: String
  package let fold: SearchFold
  package let prompt: LocalizedStringResource
  package var folds = true
  package var keepsButton = true   /* folded, the button shown; without it the search opens only by Find */
  package var width: CGFloat = 240
  package var steps: FindSteps? = nil
  package var folded: () -> Void = {}   /* after it folds: the app's keys back where they were */
  @Namespace private var glass
  @FocusState private var fieldKeys: Bool
  @Environment(\.buttonSize) private var buttonSize

  private var shown: Bool { !folds || fold.open || !text.isEmpty }

  package var body: some View {
    HStack(spacing: 0) {
      if shown {
        SearchField(text: $text, prompt: prompt, exit: { if folds { close() } }, joined: folds, steps: steps, focus: $fieldKeys)
        .frame(width: folds ? width - buttonSize.size : width)   /* open, one length with its button */
        .glassID("field", in: glass).glassUnion(id: "search", namespace: glass)
      }
      /* the button stays and changes: glass joined to the field and taken away while open stayed over its place, taking
         the clicks (GlassDrop) */
      if folds && (keepsButton || shown) {
        let clears = !text.isEmpty
        CardButton(symbol: clears ? "xmark.circle.fill" : shown ? "xmark" : "magnifyingglass",
                   help: clears ? "Clear the search" : shown ? "Done (Esc)" : "Search (⌘F)",
                   name: clears ? "Clear Search" : shown ? "Done" : "Search", tint: clears ? .secondary : nil, inField: shown, mark: clears) {
          if clears { text = ""; fieldKeys = true } else if shown { close() } else { fold.find() }
        }
        .glassID("button", in: glass).glassUnion(id: "search", namespace: glass)
      }
    }
    .glassGroupRim()
    .onChange(of: fold.open) { _, on in if on { DispatchQueue.main.async { fieldKeys = true } } }
    .onChange(of: shown) { _, on in fold.keys = on ? { fieldKeys = true } : nil }
    .onAppear { if shown { fold.keys = { fieldKeys = true } } }
    .onDisappear { fold.keys = nil }
  }

  private func close() {
    text = ""
    withAnimation(fold.motion) { fold.open = false }
    folded()
  }
  package init(text: Binding<String>, fold: SearchFold, prompt: LocalizedStringResource, folds: Bool = true, keepsButton: Bool = true, width: CGFloat = 240, steps: FindSteps? = nil, folded: @escaping () -> Void = {}) {
    self._text = text
    self.fold = fold
    self.prompt = prompt
    self.folds = folds
    self.keepsButton = keepsButton
    self.width = width
    self.steps = steps
    self.folded = folded
  }
}

extension EnvironmentValues {
  /* what a sidebar's rows move in by to leave its folds' arrows room: none while no row folds */
  @Entry package var sidebarFoldRoom: CGFloat = 0
}

extension View {
  /* a sidebar's rows, given its pinned tags' rows (TagName.pinnedRows): room for the arrow on every row while one has tags inside */
  package func sidebarFolds(_ rows: [(tag: String, inside: [String])]) -> some View {
    environment(\.sidebarFoldRoom, rows.contains { !$0.inside.isEmpty } ? Frame.sidebarFoldRoom : 0)
  }
}

/* as the system's grouped lists set their section headings */
extension View {
  package func sectionHeading() -> some View { font(.subheadline.weight(.semibold)).foregroundStyle(.tertiary) }
  /// a sidebar's section heading, its words on the rows' own inset
  package func sidebarHeading() -> some View { sectionHeading().padding(.leading, 4.5).frame(height: 17) }
}
