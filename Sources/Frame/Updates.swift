import AppKit
import SwiftUI

/* ---------- a newer version of the app, said and installed in the window ---------- The public builds' updates
   (Sparkle, driven by SparkleUpdates.swift): a small capsule by the window's buttons in the open sidebar's top row,
   never a window, since an editor brings the app forward in the middle of a build; the capsule grows into the card that
   installs it. The app places UpdateBadge in that row and UpdateDrop over its cards, both in the coordinate space it
   names. */
@MainActor package final class Updates: ObservableObject {
  static let shared = Updates()
  struct Release: Equatable {
    let version: String
    let notes: [String]
    /// its page on GitHub, the way by hand when an install fails
    let page: URL?
    init(version: String, notes: [String], page: URL?) { self.version = version; self.notes = notes; self.page = page }
  }
  package enum Stage: Equatable {
    case found
    /// bytes so far of the expected, which is 0 until the server says it
    case downloading(UInt64, UInt64)
    /// downloaded, its signature checked, unpacked and handed to the installer
    case installing
    /// the relaunch waiting for a click: the card was closed while it downloaded
    case ready
    case failed(String)
  }
  package enum Choice { case install, skip, later, relaunch, installOnQuit, cancel, acknowledge }
  /// a newer release, not skipped: the capsule shows while it is set
  @Published var available: Release?
  @Published var stage: Stage = .found
  @Published var cardShown = false
  /// the capsule's place in the sidebar's row, in the app's coordinate space, where UpdateDrop draws it
  @Published var badgeFrame: CGRect = .zero
  /// the app's name as the card says it
  var name = ""
  /// the updater's: what a button of the card chose
  var choose: (Choice) -> Void = { _ in }
  /// the app's: its sidebar opened in a window to hang the card from; false with no window, when an alert asks instead
  var reveal: () -> Bool = { false }
  var mine: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

  func set(_ r: Release?) {
    guard r != available else { return }
    withTransaction(Transaction(animation: Frame.glassMotion(r != nil))) { available = r }
  }

  /// The card hangs from the capsule in the sidebar's top row, so the sidebar opens first; with no window, an alert.
  func show() {
    guard let r = available else { return }
    if reveal() {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { Updates.shared.setCard(true) }
    } else {
      let a = NSAlert()
      a.messageText = String(localized: "\(name) \(r.version) is available")
      a.informativeText = String(localized: "You have \(mine).")
      a.addButton(withTitle: String(localized: "Install and Relaunch")); a.addButton(withTitle: String(localized: "Skip This Version"))
      a.addButton(withTitle: String(localized: "Not Now"))
      switch a.runModal() { case .alertFirstButtonReturn: choose(.install); case .alertSecondButtonReturn: skip(); default: choose(.later) }
    }
  }

  func setCard(_ on: Bool) { withAnimation(GlassDrop.morph) { cardShown = on } }
  /// the capsule removed while the card morphs back into it goes at once, with no dissolve, so it waits for the morph
  func closing(_ c: Choice) {
    setCard(false)
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { Updates.shared.choose(c) }
  }
  func skip() { closing(.skip) }

  func alert(_ title: String, _ text: String) {
    let a = NSAlert(); a.messageText = title; a.informativeText = text; a.runModal()
  }

  /// A release's notes as the card lists them: its items, else its first paragraph.
  static func notes(_ body: String) -> [String] {
    let lines = body.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
    let items = lines.filter { $0.hasPrefix("- ") || $0.hasPrefix("* ") }.map { String($0.dropFirst(2)) }
    if !items.isEmpty { return Array(items.prefix(5)) }
    let first = lines.drop { $0.isEmpty || $0.hasPrefix("#") }.prefix { !$0.isEmpty }.joined(separator: " ")
    return first.isEmpty ? [] : [first.count > 240 ? String(first.prefix(240)) + "…" : first]
  }
}

/// The capsule's place in the open sidebar's top row, level with the window's buttons, not with the sidebar button,
/// which sits lower: kept empty and measured, the capsule itself drawn by UpdateDrop over the cards, since the
/// sidebar's card clips what it holds and the card the capsule grows into is wider than it.
package struct UpdateBadge: View {
  let dy: CGFloat
  let space: String
  @ObservedObject private var updates = Updates.shared
  @State private var place: CGRect = .zero
  package init(dy: CGFloat, space: String) { self.dy = dy; self.space = space }
  package var body: some View {
    if updates.available != nil {
      // the full words where the row has the room, "Update" where it is narrower, none if even that would not fit
      ViewThatFits(in: .horizontal) { UpdateCapsule(short: false) {}; UpdateCapsule(short: true) {}; Color.clear.frame(width: 0, height: 0) }
        .hidden()
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(space)) } action: { place = $0; report() }
        .onChange(of: dy) { report() }
    }
  }
  private func report() { updates.badgeFrame = place.offsetBy(dx: 0, dy: dy) }
}

/// The app colour at 70 %: between the chosen glass's 40 % and the app's "on". While the card is closed it says how the
/// update goes on.
struct UpdateCapsule: View {
  static let strength = 0.7
  let short: Bool
  var drop: Namespace.ID? = nil
  let action: () -> Void
  @ObservedObject private var updates = Updates.shared
  @AppStorage("colour") private var colour = AppColour.blue.rawValue
  var body: some View {
    Button(action: action) {
      HStack(spacing: 3) {
        switch updates.stage {
        case .downloading(let got, let of) where of > 0:
          let p = min(1, Double(got) / Double(of))
          UpdateRing(done: p)
          Text(short ? p.formatted(.percent.precision(.fractionLength(0))) : String(localized: "Downloading \(p.formatted(.percent.precision(.fractionLength(0))))"))
        case .downloading, .installing:
          ProgressView().progressViewStyle(.circular).controlSize(.mini).frame(width: 10, height: 10)
          Text(short ? String(localized: "Updating", comment: "the sidebar's capsule while a newer version downloads, short for Updating…") : String(localized: "Updating…"))
        case .ready:
          Image(systemName: "arrow.down.circle.fill")
          Text(short ? String(localized: "Relaunch", comment: "the sidebar's capsule when a newer version is ready, short for Relaunch to Update") : String(localized: "Relaunch to Update"))
        case .found, .failed:
          Image(systemName: "arrow.down.circle.fill")
          Text(short ? String(localized: "Update", comment: "the sidebar's capsule when a newer version is out, short for Update Available") : String(localized: "Update Available"))
        }
      }
      .font(.caption.weight(.semibold)).lineLimit(1)
      .padding(.horizontal, 6).frame(height: 18)
      .rimmedGlass(FrameGlass.regular.tint((AppColour(rawValue: colour) ?? .blue).tone.opacity(Self.strength)).interactive(), in: Capsule())
      .glassID(drop)
    }
    .buttonStyle(.plain).fixedSize()
  }
}

/// The capsule over the cards at its place in the sidebar's row, growing into the update card and back (GlassDrop); a
/// click elsewhere or Esc closes it.
package struct UpdateDrop: View {
  let shown: Bool
  @ObservedObject private var updates = Updates.shared
  @Namespace private var drop
  package init(shown: Bool) { self.shown = shown }
  package var body: some View {
    ZStack(alignment: .topLeading) {
      GlassDropBackdrop(open: $updates.cardShown)
      if shown, let r = updates.available {
        let f = updates.badgeFrame
        GlassDropContainer(open: updates.cardShown, spacing: 0) {
          ZStack(alignment: .topLeading) {
            if updates.cardShown {
              UpdateCard(release: r).floatingGlass(.plain)
                .glassID("update", in: drop)
                .glassDropCard(updates.cardShown)
                .blurDropGrows(from: .topLeading)
            } else {
              ViewThatFits(in: .horizontal) {
                UpdateCapsule(short: false, drop: drop) { GlassDrop.set($updates.cardShown, true) }
                UpdateCapsule(short: true, drop: drop) { GlassDrop.set($updates.cardShown, true) }
              }
              .frame(width: f.width, height: f.height)
              .glassTransition(.materialize)
              .help(String(localized: "\(updates.name) \(r.version) is available"))
            }
          }
          .fixedSize()
        }
        .offset(x: f.minX, y: f.minY)
      }
    }
    /* badgeFrame is from the window's top left: the backdrop is empty while the card is closed, so a stack that centres
       would put the capsule at the window's middle */
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }
}
private extension View {
  @ViewBuilder func glassID(_ space: Namespace.ID?) -> some View {
    if let space { glassID("update", in: space) } else { self }
  }
}

/// The window's buttons' line in a row: how far their middle lies above (−) or below (+) the middle of the view it is
/// set behind, in points, from the close button itself (AppKit's place, lowered by the frame's LowerButtons, so no
/// constant of ours says it). None in full screen, where they stand in the bar's own window.
package struct LightsLine: NSViewRepresentable {
  @Binding var dy: CGFloat
  package init(dy: Binding<CGFloat>) { _dy = dy }
  package func makeNSView(context: Context) -> Probe {
    let v = Probe()
    v.report = { d in DispatchQueue.main.async { if abs(d - dy) > 0.25 { dy = d } } }
    return v
  }
  package func updateNSView(_ v: Probe, context: Context) { v.measure() }
  package final class Probe: NSView {
    var report: (CGFloat) -> Void = { _ in }
    override package func hitTest(_ p: NSPoint) -> NSView? { nil }
    override package func layout() { super.layout(); measure() }
    override package func viewDidMoveToWindow() { super.viewDidMoveToWindow(); DispatchQueue.main.async { self.measure() } }
    func measure() {
      guard let w = window, let b = w.standardWindowButton(.closeButton), b.window === w, let up = b.superview else { return }
      let lights = up.convert(b.frame, to: nil), mine = convert(bounds, to: nil)   // the window's own, y up
      report(mine.midY - lights.midY)
    }
  }
}

/// A plain floating card: its words 18 in, its buttons 8 from the edges in a card's white (FloatingCard.swift). The
/// same card at each step, the notes kept while it downloads so it keeps its size.
struct UpdateCard: View {
  let release: Updates.Release
  @ObservedObject private var updates = Updates.shared
  @AppStorage("colour") private var colour = AppColour.blue.rawValue
  var body: some View {
    let u = updates, name = u.name
    ButtonsWiden(least: 384 - 2 * Frame.floatingTextInset) {
      VStack(alignment: .leading, spacing: 10) {
        HStack(spacing: 11) {
          Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 40, height: 40)
          VStack(alignment: .leading, spacing: 1) {
            if case .failed = u.stage {
              Text("Couldn’t update \(name)").font(.title3.weight(.semibold))
              Text(verbatim: "\(name) \(release.version)").font(.callout).foregroundStyle(.secondary)
            } else {
              Text(verbatim: "\(name) \(release.version)").font(.title3.weight(.semibold))
              Group {
                switch u.stage {
                case .found, .failed: Text("You have \(u.mine).")
                case .downloading: Text("Downloading…")
                case .installing: Text("Installing…")
                case .ready: Text("Ready to install.")
                }
              }
              .font(.callout).foregroundStyle(.secondary)
            }
          }
        }
        switch u.stage {
        case .ready:
          Divider()
          Text("\(name) quits, updates and opens again.").font(.body)
        case .failed(let why):
          Divider()
          Text(why).font(.body).fixedSize(horizontal: false, vertical: true)
        default:
          if !release.notes.isEmpty {
            Divider()
            VStack(alignment: .leading, spacing: 3) {
              ForEach(release.notes, id: \.self) { n in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                  Text(verbatim: "•")
                  Text((try? AttributedString(markdown: n, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(n))
                    .fixedSize(horizontal: false, vertical: true)
                }
              }
            }
            .font(.body)
          }
        }
        if case .downloading(let got, let of) = u.stage {
          VStack(alignment: .leading, spacing: 6) {
            UpdateBar(done: of > 0 ? min(1, Double(got) / Double(of)) : 0, tone: (AppColour(rawValue: colour) ?? .blue).tone)
            Text(of > 0 ? "\(got.formatted(.byteCount(style: .file))) of \(of.formatted(.byteCount(style: .file)))" : "\(got.formatted(.byteCount(style: .file)))")
              .font(.caption).foregroundStyle(.secondary).monospacedDigit()
          }
        } else if case .installing = u.stage {
          UpdateBar(done: 1, tone: (AppColour(rawValue: colour) ?? .blue).tone)
        }
      }
      buttons.floatingButtons()
      found.floatingButtons().hidden().accessibilityHidden(true)
    }
    .onCardGlass()
  }

  private var found: some View {
    let u = updates
    return HStack(spacing: Frame.buttonGap) {
      CardButton(title: "Skip This Version", help: "Skip This Version") { u.skip() }
      Spacer()
      CardButton(title: "Not Now", help: "Not Now") { u.closing(.later) }
      CardButton(title: "Install and Relaunch", help: "Install and Relaunch", lit: true) { u.choose(.install) }
    }
    .padding(.leading, Frame.buttonInset - Frame.floatingTextInset)
  }

  @ViewBuilder private var buttons: some View {
    let u = updates
    switch u.stage {
    case .found:
      found
    case .downloading:
      HStack(spacing: Frame.buttonGap) {
        Spacer()
        CardButton(title: "Cancel", help: "Cancel") { u.closing(.cancel) }
      }
    case .installing:
      EmptyView()
    case .ready:
      HStack(spacing: Frame.buttonGap) {
        Spacer()
        CardButton(title: "Install on Quit", help: "Install on Quit") { u.closing(.installOnQuit) }
        CardButton(title: "Relaunch", help: "Relaunch", lit: true) { u.choose(.relaunch) }
      }
    case .failed:
      HStack(spacing: Frame.buttonGap) {
        Spacer()
        if let page = release.page {
          CardButton(title: "Open Release Page", help: "Open Release Page") { NSWorkspace.shared.open(page); u.closing(.acknowledge) }
        }
        CardButton(title: "OK", help: "OK", lit: true) { u.closing(.acknowledge) }
      }
    }
  }
}

/// The capsule's download done so far, a pie in its words' colour.
private struct UpdateRing: View {
  let done: Double
  var body: some View {
    ZStack {
      Circle().strokeBorder(lineWidth: 1)
      Pie(done: done).padding(1)
    }
    .frame(width: 10, height: 10)
  }
  private struct Pie: Shape {
    let done: Double
    func path(in r: CGRect) -> Path {
      var p = Path()
      p.move(to: CGPoint(x: r.midX, y: r.midY))
      p.addArc(center: CGPoint(x: r.midX, y: r.midY), radius: r.width / 2, startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * done), clockwise: false)
      p.closeSubpath()
      return p
    }
  }
}

/// The download's bar in the app's own colour, which a linear ProgressView's tint does not keep on macOS 15.
private struct UpdateBar: View {
  let done: Double
  let tone: Color
  @Environment(\.colorScheme) private var scheme
  var body: some View {
    Capsule().fill(scheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.1))
      .overlay(alignment: .leading) {
        GeometryReader { g in Capsule().fill(tone).frame(width: max(5, g.size.width * done)) }
      }
      .frame(height: 5)
  }
}

/// A card's words over its row of buttons, then the widest row it shows, unseen: as wide as `least` or as either row in
/// full if it needs more, so the card keeps its width from step to step, and a language's longer words widen it rather
/// than cut its buttons short.
private struct ButtonsWiden: Layout {
  let least: CGFloat
  private func width(_ s: Subviews) -> CGFloat { s.dropFirst().reduce(least) { max($0, $1.sizeThatFits(.unspecified).width) } }
  func sizeThatFits(proposal: ProposedViewSize, subviews s: Subviews, cache: inout ()) -> CGSize {
    let w = width(s)
    return CGSize(width: w, height: s.prefix(2).reduce(0) { $0 + $1.sizeThatFits(ProposedViewSize(width: w, height: nil)).height })
  }
  func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews s: Subviews, cache: inout ()) {
    var y = b.minY
    for v in s.prefix(2) {
      let h = v.sizeThatFits(ProposedViewSize(width: b.width, height: nil)).height
      v.place(at: CGPoint(x: b.minX, y: y), proposal: ProposedViewSize(width: b.width, height: h))
      y += h
    }
    for v in s.dropFirst(2) { v.place(at: b.origin, proposal: ProposedViewSize(width: b.width, height: 0)) }
  }
}
