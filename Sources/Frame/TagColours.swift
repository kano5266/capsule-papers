/* a tag's colours and its look, compiled into Papers and Notes */
import AppKit
import SwiftUI

/* computed in OKLCH at one lightness and chroma so they read as one family: by day L 0.925, chosen 0.875; at night L
   0.385, chosen 0.455; brown at half the chroma; the mark L 0.70. The text on every one is the system's */
package struct TagTint {
  /* the colours in the order a menu offers them */
  package static let names = ["red", "orange", "yellow", "green", "mint", "teal", "cyan", "blue", "indigo", "purple", "pink", "brown"]
  package static func title(_ c: String) -> String {
    switch c {
    case "none": String(localized: "None", comment: "a tag's colour")
    case "red": String(localized: "Red"); case "orange": String(localized: "Orange"); case "yellow": String(localized: "Yellow")
    case "green": String(localized: "Green"); case "mint": String(localized: "Mint"); case "teal": String(localized: "Teal")
    case "cyan": String(localized: "Cyan"); case "blue": String(localized: "Blue"); case "indigo": String(localized: "Indigo")
    case "purple": String(localized: "Purple"); case "pink": String(localized: "Pink"); case "brown": String(localized: "Brown")
    default: c.capitalized
    }
  }
  package let plain: Color, chosen: Color, mark: Color
  private static let table: [String: (String, String, String, String, String)] = [
    "red": ("ffd9d4", "ffc1ba", "66322f", "843f3b", "ed756e"), "orange": ("ffddc4", "ffc8a0", "623818", "7e461b", "e48233"),
    "yellow": ("f1e7bd", "e7d695", "504307", "675500", "bc9c00"), "green": ("d0f1d0", "b3e5b4", "284e29", "316434", "5bb661"),
    "mint": ("c3f3e1", "9ce9cd", "03503d", "00674e", "00bb90"), "teal": ("bcf2f2", "90e8e7", "005050", "006667", "00babb"),
    "cyan": ("bef0ff", "94e4fd", "004c5f", "00627b", "00b2de"), "blue": ("d0e8ff", "b3d8ff", "29446b", "33578b", "609efa"),
    "indigo": ("dee3ff", "cad0ff", "3c3e6b", "4d4f8a", "8d92f9"), "purple": ("f2ddff", "e7c7ff", "503861", "67467e", "bb82e3"),
    "pink": ("ffd8eb", "ffbfde", "613249", "7d3f5e", "e274ab"), "brown": ("f6e2d3", "edd0b9", "543f2e", "6c503a", "bf9572"),
  ]
  package static func of(_ name: String) -> TagTint {
    let t = table[name] ?? ("e5e5e5", "d4d4d4", "3a3a3c", "48484a", "8e8e93")
    return TagTint(plain: dynamic(t.0, t.2), chosen: dynamic(t.1, t.3), mark: hex(t.4))
  }
  /* #rrggbb, for a dot a web page draws */
  package static func hex(of name: String) -> String { "#" + (table[name]?.4 ?? "8e8e93") }
  /* a menu draws every symbol in its text's colour, so the dot is a picture, as Mail's flags are in its Flag menu; 13,
     the menu text's size */
  package static func menuDot(_ name: String?) -> NSImage {
    let mark = table[name ?? ""].map { ns($0.4) }
    let image = NSImage(size: NSSize(width: 13, height: 13), flipped: false) { r in
      let dot = r.insetBy(dx: 2, dy: 2)
      if let mark {
        mark.setFill(); NSBezierPath(ovalIn: dot).fill()
      } else {
        let ring = NSBezierPath(ovalIn: dot.insetBy(dx: 0.6, dy: 0.6))
        ring.lineWidth = 1.2; NSColor.secondaryLabelColor.setStroke(); ring.stroke()
      }
      return true
    }
    image.isTemplate = false
    return image
  }
  private static func hex(_ h: String) -> Color { Color(nsColor: ns(h)) }
  private static func ns(_ h: String) -> NSColor {
    let v = UInt32(h, radix: 16) ?? 0
    return NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
  }
  private static func dynamic(_ light: String, _ dark: String) -> Color {
    Color(nsColor: NSColor(name: nil) { a in a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? ns(dark) : ns(light) })
  }
}

extension TintedGlass {
  /// Clear only: a part that stands for something tagged on its tag's colour; nil, the app's glass
  package static let tagged = 0.2
  package static func tagGlass(_ c: AppColour, tag colour: String?) -> FrameGlass? {
    guard c == .clear, let colour else { return nil }
    return .regular.tint(TagTint.of(colour).mark.opacity(tagged))
  }
}

/* sized where it is used */
package struct TagDot: View {
  let color: String?
  package var body: some View {
    if let color { Circle().fill(TagTint.of(color).mark) } else { Circle().strokeBorder(.secondary, lineWidth: 1.2) }
  }
  package init(color: String?) { self.color = color }
}

/* a tag none of the things shown carries is dimmed, not disabled, so its right-click menu still works */
package struct TagChip: View {
  let name: String
  let color: String?
  let on: Bool
  let usable: Bool
  let nested: Bool
  var small = false
  var none: LocalizedStringResource = "No papers shown"   /* said to VoiceOver when the tag would show nothing */
  let toggle: () -> Void
  package var body: some View {
    Button(action: toggle) {
      HStack(spacing: 4) {
        Text(name).lineLimit(1)
        if nested { Image(systemName: on ? "chevron.down" : "chevron.right").font(.caption2.weight(.semibold)).opacity(0.7) }
      }
      .font(small ? .caption : .callout)
      .padding(.horizontal, small ? 7 : 9).padding(.vertical, small ? 3 : 4)
      .modifier(TagFill(color: color, on: on))
      .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .opacity(usable ? 1 : 0.35)
    .accessibilityAddTraits(on ? .isSelected : [])
    .accessibilityValue([usable ? "" : String(localized: none), nested ? (on ? String(localized: "Nested tags shown") : String(localized: "Has nested tags")) : ""]
      .filter { !$0.isEmpty }.joined(separator: ", "))
  }
  package init(name: String, color: String?, on: Bool, usable: Bool, nested: Bool, small: Bool = false, none: LocalizedStringResource = "No papers shown", toggle: @escaping () -> Void) {
    self.name = name
    self.color = color
    self.on = on
    self.usable = usable
    self.nested = nested
    self.small = small
    self.none = none
    self.toggle = toggle
  }
}

/// The next tag, empty: a field in a chip's grey to type a tag's name in, and before it is opened a + at a chip's
/// height when `plus` names one. Return or a click elsewhere gives what was typed, Esc drops it; either way it closes.
package struct NewTagChip: View {
  @Binding package var text: String?        /* nil: closed */
  package var plus: String? = nil           /* the +'s name and tooltip; nil: no +, the chip opened from elsewhere */
  package var tab: (() -> Bool)? = nil      /* Tab while typing: true when it was taken */
  package let give: (String) -> Void
  @FocusState private var typing: Bool
  @State private var lit = false
  @State private var away: Any?             /* the click monitor while the field is open */

  package var body: some View {
    if let typed = text {
      TextField("Tag", text: Binding(get: { typed }, set: { text = $0 }))
        .textFieldStyle(.plain).font(.callout).frame(width: 110).focused($typing)
        .padding(.horizontal, 9).padding(.vertical, 4)
        .background(.quaternary.opacity(0.5), in: Capsule())
        .onSubmit { done() }
        .onExitCommand { text = nil }
        .onKeyPress(.tab) { tab?() == true ? .handled : .ignored }
        /* a moment later, so that a click taking the focus first (Info's suggestion) wins */
        .onChange(of: typing) { if !typing { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { if text != nil { done() } } } }
        /* after SwiftUI's pass that makes the chip: on a real click it runs this request inside that pass, before the
           field's AppKit view is in the window, and gives the keys to another focusable view */
        .onAppear { DispatchQueue.main.async { typing = true }; watchAway() }
        .onDisappear { if let m = away { NSEvent.removeMonitor(m); away = nil } }
    } else if let plus {
      /* the + set as text so it is a chip's height (the callout's line and 4 above and below, 23); no glass, which is
         for the controls over the content */
      Button { text = "" } label: {
        Text(Image(systemName: "plus")).font(.callout).foregroundStyle(.secondary)
          .padding(.vertical, 4).frame(width: 23)
          .background(.quaternary.opacity(lit ? 1 : 0.5), in: Circle())
          .contentShape(Circle())
      }
      .accessibilityLabel(plus)
      .buttonStyle(.plain).help(plus)
      .onHover { lit = $0 }
    }
  }
  private func done() { let t = text ?? ""; text = nil; give(t) }
  /* a click anywhere but in the field ends the typing: a place that takes no keys (Info's empty space) left them with
     the field, so the chip stayed open */
  private func watchAway() {
    away = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { e in
      MainActor.assumeIsolated {
        guard typing, let w = e.window, let editor = w.firstResponder as? NSText, let field = editor.delegate as? NSView,
              let hit = w.contentView?.superview?.hitTest(e.locationInWindow), !hit.isDescendant(of: field) else { return }
        typing = false
      }
      return e
    }
  }
  package init(text: Binding<String?>, plus: String? = nil, tab: (() -> Bool)? = nil, give: @escaping (String) -> Void) {
    self._text = text
    self.plus = plus
    self.tab = tab
    self.give = give
  }
}

/* the mark at its front is the dot a list's tags show, so a dot there is read from the chips */
package struct TagFill: ViewModifier {
  let color: String?
  let on: Bool
  @AppSetting(\.appColour, "TagFill") private var colour
  /* a ✕ in the mark's place, as Safari's tab puts its close where the site's icon is; given only while the pointer is
     over the chip */
  var remove: (() -> Void)? = nil
  var removeName: LocalizedStringResource = "Remove"
  /* a tag offered, not the paper's */
  package enum Offered { case grey, lit }
  var offered: Offered? = nil
  package func body(content: Content) -> some View {
    let tint: AnyShapeStyle = offered.map { AnyShapeStyle(.quaternary.opacity($0 == .lit ? 1 : 0.5)) } ?? color.map { on ? AnyShapeStyle(TagTint.of($0).chosen) : AnyShapeStyle(TagTint.of($0).plain) }
      ?? AnyShapeStyle(on ? .tertiary : .quaternary)
    HStack(spacing: 0) {
      Group {
        if let remove {
          Button(action: remove) {
            Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(.secondary)
              .frame(width: 7, height: 7).contentShape(Rectangle().inset(by: -5))
          }
          .buttonStyle(.plain).help(Text(removeName)).accessibilityLabel(Text(removeName))
        } else if offered == nil { TagDot(color: color) }
      }
      .frame(width: 7, height: 7).padding(.leading, 8)
      content.padding(.leading, -3)
    }
      .foregroundStyle(offered == nil ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
      .background(tint, in: Capsule())
      .overlay(Capsule().strokeBorder(colour.pen, lineWidth: on ? 2 : 0))
  }
  package init(color: String?, on: Bool, remove: (() -> Void)? = nil, removeName: LocalizedStringResource = "Remove", offered: Offered? = nil) {
    self.color = color
    self.on = on
    self.remove = remove
    self.removeName = removeName
    self.offered = offered
  }
}

/* `kept`: "none" for a colour taken off, nil for none given (a nested tag then shows its parent's); `set` is handed a
   colour's name or "none". Title and icon, as macOS 27 hides a menu item's image unless asked to show it */
struct TagColorMenu: View {
  let kept: String?
  let set: (String) -> Void
  var body: some View {
    Menu("Color") {
      item("none")
      Divider()
      ForEach(TagTint.names, id: \.self) { item($0) }
    }
  }
  private func item(_ c: String) -> some View {
    Toggle(isOn: Binding(get: { kept == c }, set: { _ in set(c) })) {
      Label { Text(TagTint.title(c)) } icon: { Image(nsImage: TagTint.menuDot(c == "none" ? nil : c)) }.labelStyle(.titleAndIcon)
    }
  }
  init(kept: String?, set: @escaping (String) -> Void) { self.kept = kept; self.set = set }
}
