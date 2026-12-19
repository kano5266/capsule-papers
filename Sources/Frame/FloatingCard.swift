import SwiftUI

/* ---------- a card floating over the content ---------- Any card that floats over a window's content in a Capsule app:
   Proof's citation card, Papers' tab peek, Papers' Welcome cards. Its content lies Frame.floatingInset in from the
   glass's edge, the content's own corners `inner`, the glass's less the inset, so the two are concentric. */
/// `chip`: the content a card of its own, a picture or a panel, inset Frame.floatingInset with corners `inner`;
/// `plain`: words and controls on the glass itself, inset Frame.floatingTextInset.
package enum FloatingKind { case chip, plain }
extension View {
  /// The floating card's glass round this content, the content inset in it.
  package func floatingGlass(_ kind: FloatingKind = .chip) -> some View { modifier(FloatingGlass(kind: kind)) }
  /// A plain card's row of buttons, its last, right after its words with no spacing: the words keep floatingTextInset
  /// from it as from the card's edges, and it lies a button's inset from the card's bottom and trailing edges.
  package func floatingButtons() -> some View {
    padding(.top, Frame.floatingTextInset)
      .padding(.trailing, Frame.buttonInset - Frame.floatingTextInset).padding(.bottom, Frame.buttonInset - Frame.floatingTextInset)
  }
  /// A plain card of one line, its words and its button side by side, as a header's row: the line floatingTextInset in,
  /// the button, a small one, a button's inset from the other edges.
  package func floatingLine() -> some View {
    padding(.trailing, Frame.buttonInset - Frame.floatingTextInset).padding(.vertical, Frame.buttonInset - Frame.floatingTextInset)
  }
  /// Rows grouped on a card, as a form groups them: a faint ground, the rows Frame.rowInset in at its sides; `lit`
  /// outlines it in the app colour, as a drop's target.
  package func cardGroup(lit: Bool = false) -> some View { modifier(CardGroup(lit: lit)) }
}
struct CardGroup: ViewModifier {
  let lit: Bool
  @AppSetting(\.appColour, "cardGroup") private var colour
  func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: Frame.radius - Frame.floatingInset, style: .continuous)
    content.padding(.horizontal, Frame.rowInset)
      .background(shape.fill(Color.primary.opacity(0.04)))
      .overlay { if lit { shape.strokeBorder(colour.pen, lineWidth: 2) } }
  }
}
package struct FloatingGlass: ViewModifier {
  var kind: FloatingKind = .chip
  package func body(content: Content) -> some View {
    content.padding(kind == .chip ? Frame.floatingInset : Frame.floatingTextInset)
      .appGlass(in: RoundedRectangle(cornerRadius: Frame.radius, style: .continuous), floating: true)
  }
}
/* shown and taken away with.materialize in its own container; laid in a host the card's size with a margin round it
   (CitePopup, TabPeek) */
package struct FloatingCard<Content: View>: View {
  package static var inner: RoundedRectangle { RoundedRectangle(cornerRadius: Frame.radius - Frame.floatingInset, style: .continuous) }
  var shown = true
  var kind: FloatingKind = .chip
  var caption: Text? = nil
  var captionPlace: CaptionPlace = .below
  @ViewBuilder let content: () -> Content
  package var body: some View {
    GlassGroup(spacing: 0) {
      ZStack {
        Color.clear
        if shown { FloatingCardBody(kind: kind, caption: caption, captionPlace: captionPlace, content: content) }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .ignoresSafeArea()
  }

  /// Where a card of `size` goes by what it shows (`anchor`), inside `room`, both in a view's points with y up: under
  /// it, or over it where it does not fit under, centred on it and kept inside the room's sides. A card that `shrinks`
  /// (a column that scrolls) goes to the side with more room when it fits neither, cut to that room.
  package static func place(_ size: CGSize, by anchor: NSRect, in room: NSRect, gap: CGFloat = 6, shrinks: Bool = false) -> (frame: NSRect, over: Bool) {
    let below = anchor.minY - gap - room.minY, above = room.maxY - (anchor.maxY + gap)
    let under = size.height <= below || (shrinks && below >= above)
    let height = shrinks ? min(size.height, max(8, under ? below : above)) : size.height
    let y = under ? anchor.minY - gap - height : min(anchor.maxY + gap, room.maxY - height)
    let x = min(max(room.minX, anchor.midX - size.width / 2), room.maxX - size.width)
    return (NSRect(x: x, y: y, width: size.width, height: height), !under)
  }
  package init(shown: Bool = true, kind: FloatingKind = .chip, caption: Text? = nil, captionPlace: CaptionPlace = .below, @ViewBuilder content: @escaping () -> Content) {
    self.shown = shown
    self.kind = kind
    self.caption = caption
    self.captionPlace = captionPlace
    self.content = content
  }
}

/// A floating card's caption under the card or over it, at its right edge; or beside it at its right, as in a column of
/// cards (Proof's citations of a reference).
package enum CaptionPlace { case below, above, trailing }

/* a floating card and its caption, without the host's container: FloatingCard lays one in its host, a column lays many,
   each in a container of its own */
package struct FloatingCardBody<Content: View>: View {
  var kind: FloatingKind = .chip
  var caption: Text? = nil
  var captionPlace: CaptionPlace = .below
  /// A click on the card, not its caption.
  var tap: (() -> Void)? = nil
  @ViewBuilder let content: () -> Content
  package var body: some View {
    if captionPlace == .trailing {
      HStack(alignment: .top, spacing: Frame.captionGap) {
        card
        if let caption { FloatingCaption(text: caption) }
      }
    } else {
      VStack(alignment: .trailing, spacing: Frame.captionGap) {
        if captionPlace == .above, let caption { FloatingCaption(text: caption) }
        card
        if captionPlace == .below, let caption { FloatingCaption(text: caption) }
      }
    }
  }
  @ViewBuilder private var card: some View {
    let glass = content().floatingGlass(kind).glassTransition(.materialize)
    if let tap { glass.contentShape(Rectangle()).onTapGesture(perform: tap) } else { glass }
  }
  package init(kind: FloatingKind = .chip, caption: Text? = nil, captionPlace: CaptionPlace = .below, tap: (() -> Void)? = nil, @ViewBuilder content: @escaping () -> Content) {
    self.kind = kind
    self.caption = caption
    self.captionPlace = captionPlace
    self.tap = tap
    self.content = content
  }
}

/* a picture on a floating card's chip, its boxes on the tint; the boxes in the picture's points from its top left */
package struct MarkedPicture: View {
  let image: NSImage?
  let size: CGSize
  var marks: [CGRect] = []
  var tint: Color = .clear
  package var body: some View {
    ZStack(alignment: .topLeading) {
      if let image {
        Image(nsImage: image).resizable().interpolation(.high).frame(width: size.width, height: size.height)
        ForEach(marks.indices, id: \.self) { j in
          let b = marks[j].insetBy(dx: -1.5, dy: -1)
          RoundedRectangle(cornerRadius: 2.5).fill(tint).frame(width: b.width, height: b.height).offset(x: b.minX, y: b.minY)
        }
      }
    }
    .frame(width: size.width, height: size.height, alignment: .topLeading)
    .clipShape(FloatingCard<EmptyView>.inner)
  }
  package init(image: NSImage?, size: CGSize, marks: [CGRect] = [], tint: Color = .clear) {
    self.image = image
    self.size = size
    self.marks = marks
    self.tint = tint
  }
}

/* a floating card's caption: a capsule of glass beside the card, materializing with it */
package struct FloatingCaption: View {
  let text: Text
  package var body: some View {
    text.font(.subheadline.weight(.semibold))
      .padding(.horizontal, Frame.captionInset).frame(height: Frame.captionHeight)
      .appGlass(in: Capsule(), floating: true)
      .glassTransition(.materialize)
  }
  package init(text: Text) { self.text = text }
}
