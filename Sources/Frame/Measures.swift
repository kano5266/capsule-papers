/* the measures the frame's apps share, on the Mac and the iPad; an app's own widths are its Chrome.swift's, in an
   extension. macOS 26's geometry for a floating sidebar, the window's corner 26: a card inset 8 with corners 18 has the
   middle of its corner curve 26 in, where a toolbar window puts its first button. A Mac toolbar's items lie 7 from the
   window's edge (Finder on 27.2: 38 tall). On the iPad a button is 38, under the 44 a finger hits surely: the Pencil
   and the trackpad are the hands there, and a finger still hits 38 */
import SwiftUI

package enum Frame {
  package static let inset: CGFloat = 8, radius: CGFloat = 18
  #if os(macOS)
  package static let button: CGFloat = 28   /* a large search field's height */
  /* a button set in a line of words: macOS's regular control height, the system's own Show in Finder's */
  package static let smallButton: CGFloat = 24
  #else
  static let button: CGFloat = 38
  static let smallButton: CGFloat = 38
  #endif
  package static let header: CGFloat = 44
  /* a disabled button's label; its face stays whole: dimmed, a face lets what lies under the button through, and macOS
     27's glass ignores an opacity set on it */
  package static let disabledLabel: Double = 0.45
  /* a card's round buttons this far in from its edges, and this far apart and from a header's title */
  package static let buttonInset: CGFloat = inset, buttonGap: CGFloat = inset
  /* a header's title this far in from the card's edge when no button comes before it: where the corner's curve ends */
  package static let titleInset: CGFloat = radius
  /* a list's rows this far in from the edge of the card or group holding them, as the sidebar's */
  package static let rowInset: CGFloat = 10
  /* the window's buttons on the first card's header line, their middles 30 below the window's top (the card's 8 and
     half the header's 44): macOS puts them 26 below in a window with a toolbar (FrameTitleBar), and they are lowered
     the rest (LowerButtons, WindowGround's lowersButtons); `lights` the room they take in that header from the card's
     edge, their middles 26 in from the window's corner */
  package static let lightsLine: CGFloat = inset + header / 2
  package static let systemLights: CGFloat = 26
  package static let lightsDrop: CGFloat = lightsLine - systemLights
  package static let lights: CGFloat = 70
  /* the window's buttons' room in a header line that starts 18 in (headerLine(.title)), its next item 8 after it */
  package static let lightsSpacer: CGFloat = lights - titleInset
  package static let sidebar: CGFloat = 232   /* a sidebar or an outline until dragged, and after a double-click at its edge */
  package static let columnLeast: CGFloat = 220, columnMost: CGFloat = 420   /* a column dragged at its edge (ColumnEdge) */
  /* a floating card (FloatingCard): its content this far in from the glass's edge, the content's corner the card's
     radius less it; its caption a capsule this tall, this far from the card */
  package static let floatingInset: CGFloat = 8, captionHeight: CGFloat = 20, captionGap: CGFloat = 4
  /// A caption-size button's symbol, semibold as the caption's words: it draws a ✕ 7 tall, under their capitals' 8.
  package static let captionSymbol: CGFloat = 9
  /* a plain floating card: words and controls on the glass itself, in where the glass's corner curve ends */
  package static let floatingTextInset: CGFloat = radius
  /* the caption's words this far in from its capsule's ends */
  package static let captionInset: CGFloat = 8
  /* a status capsule this tall, its foot this far above its card's */
  package static let statusHeight: CGFloat = 28, statusFoot: CGFloat = 14
  /* a name in a capsule starts at the capsule's radius, where its round end ends: a text button's, a switch's segment's */
  package static func capsuleInset(_ height: CGFloat) -> CGFloat { height / 2 }
  /* a switch: its segments on glass, the strip's rim round them and between them */
  package static let switchRim: CGFloat = stripRim, switchSegment: CGFloat = button - 2 * switchRim
  package static let switchInset: CGFloat = capsuleInset(switchSegment)
  /* a sidebar row: this tall and this far from the next; its symbol in a slot this wide; a level of nesting this much
     further in. A row's symbol and count lie a button's inset inside it, and the rows the rest of the card's radius in
     from the card, so both lie at the card's radius from its edges; the chosen row's glass concentric with the card's
     corner */
  package static let sidebarRow: CGFloat = 30, sidebarRowGap: CGFloat = 2, sidebarSymbol: CGFloat = 20, sidebarLevel: CGFloat = 16
  /* a fold's slot as NSOutlineView's on macOS 27 (13 wide, every style); every row's symbol moved in by what it takes
     past the row's own inset, while some row has an arrow */
  package static let sidebarFold: CGFloat = 13, sidebarFoldInset: CGFloat = buttonInset, sidebarFoldRoom: CGFloat = sidebarFoldInset + sidebarFold - buttonInset
  package static let sidebarRowInside: CGFloat = buttonInset, sidebarRowsInset: CGFloat = radius - sidebarRowInside
  package static let sidebarRowRadius: CGFloat = radius - sidebarRowsInset
  /* a tab (TabChip in TabTrack): as tall as a round button; its name this far in at rest, further while chosen or under
     the pointer; a rule this tall between two quiet tabs; its close mark this square; as narrow and as wide as it goes,
     Papers' widest the longer, for papers' titles. The tabs' glass this far round them, the strip of Papers' Separate
     tabs this far below the window's top */
  package static let tabRule: CGFloat = 12, tabClose: CGFloat = 16
  /* the close mark centred in the tab's round end, the name clear of it; with no mark shown, the buttons' gap */
  package static func tabCloseInset(_ height: CGFloat) -> CGFloat { (height - tabClose) / 2 }
  package static let tabInset: CGFloat = tabCloseInset(button) + tabClose, tabQuietInset: CGFloat = buttonGap
  package static let tabLeast: CGFloat = 70, tabMost: CGFloat = 220, tabMostPapers: CGFloat = 240
  /* the strip's glass rim takes 1 from the 8 outside it and adds 1 to it: 7 to the glass, 9 to the tab */
  package static let stripRim: CGFloat = 2, stripGap: CGFloat = inset - stripRim / 2
  /* with Separate tabs the window's buttons on the strip's line, raised from where macOS puts them */
  package static let stripLightsLine: CGFloat = stripGap + stripRim + button / 2
  package static let stripLightsRaise: CGFloat = systemLights - stripLightsLine
  package static let slideSeconds = 0.32
  package static let slide = Animation.smooth(duration: slideSeconds)
  /* a sidebar settling after a swipe's lift, quicker than the system's spring */
  package static let settleSeconds = 0.26, settle = Animation.smooth(duration: settleSeconds)
  /* glass coming and going, with.glassEffectTransition(.materialize): in on the glass's curve, out easing; a trial
     stretches either with.speed */
  package static let glassCurve: (Float, Float, Float, Float) = (0.2, 0.9, 0.25, 1)
  package static let glassInSeconds = 0.3, glassOutSeconds = 0.2
  package static func glassMotion(_ on: Bool) -> Animation {
    let c = glassCurve
    return on ? .timingCurve(Double(c.0), Double(c.1), Double(c.2), Double(c.3), duration: glassInSeconds) : .easeOut(duration: glassOutSeconds)
  }
}
