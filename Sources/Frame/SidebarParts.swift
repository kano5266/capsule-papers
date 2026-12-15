import SwiftUI

/* chosen as the mouse goes down, as the Finder's, Mail's and Zotero's sidebars choose, where a button acts as it is let
   go; the button stays, for the keyboard and VoiceOver */
struct SidebarRow: View {
  let symbol: String
  let title: String
  let count: Int
  let chosen: Bool
  var depth = 0
  var mark: Color? = nil
  var markDims = true
  var pen: Color? = nil
  var struck = false
  let choose: () -> Void
  @AppSetting(\.appColour, "SidebarRow") private var colour
  @Environment(\.sidebarFoldRoom) private var foldRoom
  @Environment(\.controlActiveState) private var state

  var body: some View {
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
}

/* in the card's margin, so the icons stay in one column */
struct SidebarFold: View {
  let open: Bool
  let toggle: () -> Void
  var body: some View {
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
}

/* not AppKit's search field, which draws a bezel of its own that reads as a box beside the glass buttons. `find` is
   handed what puts the keys in it, for an app's Find (⌘F) */
struct SearchField: View {
  @Binding var text: String
  let prompt: LocalizedStringResource
  var find: ((@escaping () -> Void) -> Void)? = nil
  var exit: (() -> Void)? = nil   /* after Esc has cleared it */
  var joined = false   /* to a glass button that closes and clears it, as Proof's FindField: its inset, no clear mark of its own */
  @AppSetting(\.cardGlass, "SearchField") private var appGlass
  @FocusState private var focused: Bool

  var body: some View {
    HStack(spacing: joined ? 4 : 6) {
      Image(systemName: "magnifyingglass").foregroundStyle(.secondary).padding(.leading, joined ? 4 : 0)
      TextField(String(localized: prompt), text: $text).textFieldStyle(.plain).focused($focused)
        .onExitCommand { text = ""; exit?() }
      if !text.isEmpty, !joined {
        Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.accessibilityLabel("Clear Search")
          .buttonStyle(.plain).help("Clear the search")
      }
    }
    .padding(.leading, joined ? 10 : 11).padding(.trailing, 11)
    .frame(height: Frame.button)
    .contentShape(Capsule())
    .onTapGesture { focused = true }
    .rimmedGlass(joined ? (appGlass ?? .regular).interactive() : appGlass ?? .regular, in: Capsule())
    .onAppear { find?({ focused = true }) }
    .titleBarContent()
  }
}

/* a search that folds into a round button and opens into the field joined to it, the button then Done or Clear; Esc
   clears and folds it. Unfolded (`folds` false) it is the plain field. Its glass is joined in the caller's
   GlassEffectContainer. The app keeps `SearchFold` to open it from its Find (⌘F) and to know whether it is open */
@MainActor @Observable final class SearchFold {
  var open = false
  fileprivate var keys: (() -> Void)?
  fileprivate var keysOnShow = false
  var motion = Animation.smooth(duration: 0.25)
  /* the app's Find: the keys into the field, opening it first if it is folded */
  func find() {
    if let keys { keys() } else { keysOnShow = true; withAnimation(motion) { open = true } }
  }
}

struct FoldingSearch: View {
  @Binding var text: String
  let fold: SearchFold
  let prompt: LocalizedStringResource
  var folds = true
  var keepsButton = true   /* folded, the button shown; without it the search opens only by Find */
  var width: CGFloat = 240
  var folded: () -> Void = {}   /* after it folds: the app's keys back where they were */
  @Namespace private var glass

  private var shown: Bool { !folds || fold.open || !text.isEmpty }

  var body: some View {
    HStack(spacing: 0) {
      if shown {
        SearchField(text: $text, prompt: prompt, find: { f in
          fold.keys = f
          if fold.keysOnShow { fold.keysOnShow = false; DispatchQueue.main.async { f() } }
        }, exit: { if folds { close() } }, joined: folds)
        .frame(width: folds ? width - Frame.button : width)   /* open, one length with its button */
        .onDisappear { fold.keys = nil }
        .glassID("field", in: glass).glassUnion(id: "search", namespace: glass)
      }
      /* the button stays and changes: glass joined to the field and taken away while open stayed over its place, taking
         the clicks (GlassDrop) */
      if folds && (keepsButton || shown) {
        let clears = !text.isEmpty
        CardButton(symbol: clears ? "xmark.circle.fill" : shown ? "xmark" : "magnifyingglass",
                   help: clears ? "Clear the search" : shown ? "Done (Esc)" : "Search (⌘F)",
                   name: clears ? "Clear Search" : shown ? "Done" : "Search", tint: clears ? .secondary : nil, inField: shown, mark: clears) {
          if clears { text = ""; fold.keys?() } else if shown { close() } else { fold.find() }
        }
        .glassID("button", in: glass).glassUnion(id: "search", namespace: glass)
      }
    }
    .glassGroupRim()
  }

  private func close() {
    text = ""
    withAnimation(fold.motion) { fold.open = false }
    folded()
  }
}

extension EnvironmentValues {
  /* what a sidebar's rows move in by to leave its folds' arrows room: none while no row folds */
  @Entry var sidebarFoldRoom: CGFloat = 0
}

extension View {
  /* a sidebar's rows, given its pinned tags' rows (TagName.pinnedRows): room for the arrow on every row while one has tags inside */
  func sidebarFolds(_ rows: [(tag: String, inside: [String])]) -> some View {
    environment(\.sidebarFoldRoom, rows.contains { !$0.inside.isEmpty } ? Frame.sidebarFoldRoom : 0)
  }
}

/* as the system's grouped lists set their section headings */
extension View {
  func sectionHeading() -> some View { font(.subheadline.weight(.semibold)).foregroundStyle(.tertiary) }
  /// a sidebar's section heading, its words on the rows' own inset
  func sidebarHeading() -> some View { sectionHeading().padding(.leading, 4.5).frame(height: 17) }
}
