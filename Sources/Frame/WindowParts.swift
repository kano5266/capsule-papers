import SwiftUI

extension NSWindow {
  /// The window's three buttons: close, minimize, zoom.
  package var lights: [NSButton] { [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { standardWindowButton($0) } }
}

/* ---------- the bar that comes down in full screen, on no white of the system's, the buttons on a pill ---------- The
   bar that comes down with the menu bar in full screen is a window of its own (NSToolbarFullScreenWindow), out of reach
   of the window's transparent title bar, with a white title bar background. Hidden again at every app update while in
   full screen and every frame of the motion in and out, since the bar's window is made and laid out again. */
@MainActor package enum FullScreenBar {
  private static var following: NSObjectProtocol?, frames: Timer?, until: TimeInterval = 0
  private static var owners: [() -> NSWindow?] = []
  private static var pilled: [ObjectIdentifier: GlassBox] = [:], leaving: Set<ObjectIdentifier> = []   /* by the window that asked */
  private static var backs: [ObjectIdentifier: NSView] = [:]   /* under each pill */
  /// Every full screen of `window` followed, its bar cleared of the system's white and kept whole. Once a window.
  /// `pill`: the window's buttons on a pill of the app colour's glass in the bar, as Rex's.
  package static func watch(_ window: NSWindow, pill: Bool = false) {
    let id = ObjectIdentifier(window)
    if pill { pilled[id] = GlassBox(); backs[id] = NSView() }
    ScrollThrough.start()
    let center = NotificationCenter.default
    center.addObserver(forName: NSWindow.willEnterFullScreenNotification, object: window, queue: .main) { [weak window] _ in
      MainActor.assumeIsolated { leaving.remove(id); follow(true, window: window); motion() }
    }
    center.addObserver(forName: NSWindow.didEnterFullScreenNotification, object: window, queue: .main) { _ in
      MainActor.assumeIsolated { clear() }
    }
    /* the window's own title bar takes the buttons' view back, the pill with it */
    center.addObserver(forName: NSWindow.willExitFullScreenNotification, object: window, queue: .main) { _ in
      MainActor.assumeIsolated { leaving.insert(id); pilled[id]?.removeFromSuperview(); backs[id]?.removeFromSuperview(); motion() }
    }
    center.addObserver(forName: NSWindow.didExitFullScreenNotification, object: window, queue: .main) { [weak window] _ in
      MainActor.assumeIsolated { follow(false, window: window) }
    }
    if window.styleMask.contains(.fullScreen) { follow(true, window: window) }
  }
  private static func follow(_ on: Bool, window: NSWindow?) {
    owners.removeAll { $0() == nil || $0() === window }
    if on, let window { owners.append({ [weak window] in window }) }
    if owners.isEmpty, let f = following { NotificationCenter.default.removeObserver(f); following = nil }
    guard !owners.isEmpty else { return }
    clear()
    if following == nil {
      following = NotificationCenter.default.addObserver(forName: NSApplication.didUpdateNotification, object: nil, queue: .main) { _ in
        MainActor.assumeIsolated { clear() }
      }
    }
  }
  /* the system's motion into full screen and out: the bar cleared each frame, as it is made and laid out */
  private static func motion() {
    until = ProcessInfo.processInfo.systemUptime + 1.5
    guard frames == nil else { return }
    let t = Timer(timeInterval: 1.0 / 120, repeats: true) { t in
      MainActor.assumeIsolated {
        clear()
        if ProcessInfo.processInfo.systemUptime > until { t.invalidate(); frames = nil }
      }
    }
    RunLoop.main.add(t, forMode: .common)
    frames = t
  }
  /// An AppKit window's full-screen options, from its delegate: the toolbar comes down with the menu bar (SwiftUI's
  /// windowToolbarFullScreenVisibility(.onHover)).
  package static let options: NSApplication.PresentationOptions = [.fullScreen, .autoHideToolbar, .autoHideMenuBar, .autoHideDock]
  /* the store build (NO_PRIVATE_API) keeps the system's bar as it is, white, with the buttons on it and no pill */
  private static func clear() {
    guard !owners.isEmpty else { return }
    for w in NSApp.windows where String(describing: type(of: w)) == "NSToolbarFullScreenWindow" && w.isOnActiveSpace {
      w.backgroundColor = .clear
      func walk(_ v: NSView) {
        let n = String(describing: type(of: v))
        if (n.hasPrefix("NSTitlebarBackground") || n.hasPrefix("_NSTitlebarDecoration")) && !v.isHidden { v.isHidden = true }
        v.subviews.forEach(walk)
      }
      if let f = w.contentView?.superview { walk(f) }
    }
    for get in owners { if let w = get() { placePill(w) } }
  }
  /* behind the buttons, in the view they stand in, which AppKit carries into the bar's window in full screen */
  private static func placePill(_ w: NSWindow) {
    guard let g = pilled[ObjectIdentifier(w)], let back = backs[ObjectIdentifier(w)] else { return }
    let bs = w.lights
    guard let first = bs.first, let up = first.superview, w.styleMask.contains(.fullScreen), !leaving.contains(ObjectIdentifier(w))
    else { g.removeFromSuperview(); back.removeFromSuperview(); return }
    let r = bs.reduce(first.frame) { $0.union($1.frame) }.insetBy(dx: -9, dy: -9)
    if g.superview !== up { up.addSubview(g, positioned: .below, relativeTo: first) }
    if back.superview !== up { up.addSubview(back, positioned: .below, relativeTo: g) }
    dress(g, back, r)
  }
  /// The pill's glass and what lies under it, over `r`, 9 out from the buttons' frames (the Gallery's too).
  package static func dress(_ g: GlassBox, _ back: NSView, _ r: NSRect) {
    if g.frame != r { g.frame = r; back.frame = r }
    g.cornerRadius = r.height / 2
    back.wantsLayer = true
    back.layer?.cornerRadius = r.height / 2
    /* the clear glass bends what it lies over like a lens; at 70% that shows only faintly */
    back.effectiveAppearance.performAsCurrentDrawingAppearance {
      back.layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.7).cgColor
    }
    let tint = AppColour.chosen().toneNS.withAlphaComponent(0.1)   /* the cards' glass, TintedGlass.strength */
    if g.tintColor != tint { g.tintColor = tint }
  }
}

/* ---------- a scroll over what does not scroll goes to what scrolls under it ---------- AppKit gives a scroll to the
   view under the pointer and the views around it, never to a view lying beneath it. A header lies over the scroll view
   running up under it, and in full screen the bar that comes down is a window of its own over the top of the window it
   came down for (it carries that window's buttons): a scroll on either reached nothing. A scroll on a view inside a
   scroll view goes as AppKit sends it. */
@MainActor package enum ScrollThrough {
  private static var monitor: Any?
  package static func start() {
    guard monitor == nil else { return }
    monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { e in MainActor.assumeIsolated { pass(e) }; return e }
  }
  private static func pass(_ e: NSEvent) {
    guard let source = e.window else { return }
    /* the bar is the window that holds another's buttons */
    let owner = NSApp.windows.first { $0 !== source && $0.standardWindowButton(.closeButton)?.window === source }
    let bar = owner != nil
    let w = owner ?? source
    guard let frame = w.contentView?.superview else { return }
    let at = w.convertPoint(fromScreen: source.convertPoint(toScreen: e.locationInWindow))
    if !bar, let hit = frame.hitTest(at), hit is NSScrollView || hit.enclosingScrollView != nil { return }
    func under(_ v: NSView) -> NSScrollView? {
      guard !v.isHidden, v.alphaValue > 0, v.bounds.contains(v.convert(at, from: nil)) else { return nil }
      for sub in v.subviews.reversed() { if let s = under(sub) { return s } }
      return v as? NSScrollView
    }
    under(frame)?.scrollWheel(with: e)
  }
}

/* ---------- the window's ground ---------- It also sets the window up. The title bar's area is given back to the
   content: macOS counts it as the window's top safe area, and SwiftUI stretched a scroll view starting inside it up
   over the cards' headers, where it took their clicks. Given back at each layout and around full screen, where the
   toolbar comes and goes with no layout of this view. In full screen nothing of the desktop is behind the window, so
   its own ground lies under the wash. */
package struct WindowGround: NSViewRepresentable {
  package enum Bar {
    /// the app's own window sets its bar up
    case plain
    /// the system's title and toolbar shown, nothing given back; in full screen the bar cleared of its white
    case titled
    /// the app's headers in the title bar (FrameTitleBar): in full screen the buttons on a pill (FullScreenForm)
    case pill
  }
  package var bar: Bar = .plain
  package var lowersButtons: CGFloat = 0   /* LowerButtons; negative raises */
  /// with.pill: the header's form, set as FullScreenForm tells it (true in full screen)
  package var fullScreen: Binding<Bool>? = nil
  package func makeNSView(context: Context) -> NSVisualEffectView {
    let g = Ground(bar: bar, lowersButtons: lowersButtons)
    g.fullScreen = fullScreen
    return g
  }
  package func updateNSView(_ v: NSVisualEffectView, context: Context) {
    let t = context.transaction
    (v as? Ground)?.fullScreen = fullScreen
    (v as? Ground)?.lowers(lowersButtons, animated: t.animation != nil && !t.disablesAnimations)
  }

  package final class Ground: NSVisualEffectView {
    private var watching = false
    package let bar: Bar
    package var fullScreen: Binding<Bool>?
    private var lowersButtons: CGFloat
    private var form: FullScreenForm?
    private var lower: LowerButtons?
    package init(bar: Bar, lowersButtons: CGFloat) {
      self.bar = bar; self.lowersButtons = lowersButtons
      super.init(frame: .zero)
    }
    private var titled: Bool { bar == .titled }
    package required init?(coder: NSCoder) { fatalError() }
    package override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      guard let w = window else { return }
      w.titleVisibility = titled ? .visible : .hidden; w.titlebarAppearsTransparent = true; w.titlebarSeparatorStyle = .none
      if titled { w.styleMask.insert(.fullSizeContentView) }
      state = .active
      ground(full: w.styleMask.contains(.fullScreen))
      guard !watching else { return }
      watching = true
      let center = NotificationCenter.default
      center.addObserver(forName: NSWindow.willEnterFullScreenNotification, object: w, queue: .main) { [weak self] _ in
        MainActor.assumeIsolated { self?.ground(full: true) }
      }
      center.addObserver(forName: NSWindow.willExitFullScreenNotification, object: w, queue: .main) { [weak self] _ in
        MainActor.assumeIsolated { self?.ground(full: false) }
      }
      for n in [NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification] {
        center.addObserver(forName: n, object: w, queue: .main) { [weak self] _ in
          DispatchQueue.main.async { MainActor.assumeIsolated { self?.giveBack() } }
        }
      }
      switch bar {
      case .plain: break
      case .titled: FullScreenBar.watch(w)
      case .pill:
        form = FullScreenForm(w)
        form?.changed = { [weak self] on in self?.fullScreen?.wrappedValue = on }
      }
      if lowersButtons != 0 { lower = LowerButtons(w, drop: lowersButtons) }
    }
    package func lowers(_ by: CGFloat, animated: Bool) {
      guard by != lowersButtons else { return }
      lowersButtons = by
      if let l = lower { l.set(drop: by, animated: animated) } else if by != 0, watching, let w = window { lower = LowerButtons(w, drop: by) }
    }
    package override func layout() { super.layout(); giveBack() }
    private func giveBack() { if !titled { WindowGround.giveBack(window) } }
    private func ground(full: Bool) {
      material = full ? .windowBackground : .fullScreenUI
      blendingMode = full ? .withinWindow : .behindWindow
    }
  }
  /// At once, for a change of toolbar that lays nothing out: a turn later, the header showed a frame low.
  @MainActor package static func giveBack(_ w: NSWindow?) {
    guard let c = w?.contentView else { return }
    let top = -(c.safeAreaInsets.top - c.additionalSafeAreaInsets.top)
    if c.additionalSafeAreaInsets.top != top { c.additionalSafeAreaInsets = NSEdgeInsets(top: top, left: 0, bottom: 0, right: 0) }
  }
  package init(bar: Bar = .plain, lowersButtons: CGFloat = 0, fullScreen: Binding<Bool>? = nil) {
    self.bar = bar
    self.lowersButtons = lowersButtons
    self.fullScreen = fullScreen
  }
}

/* ---------- the header's form in full screen, and the window's buttons there on a pill ---------- The window's empty
   toolbar is kept in full screen, so the bar that comes down with the menu bar is a toolbar tall and the buttons in it
   lie on the headers' line, on a pill (FullScreenBar). The header changes form outside the system's motion, since macOS
   shows a picture of the window as it goes in and out, so a change made during it is never seen moving; and a SwiftUI
   window's change animated during the motion out made SwiftUI widen the window at each layout by the screen's width
   less the window's, until AppKit stopped the app. */
@MainActor package final class FullScreenForm {
  private weak var window: NSWindow?
  private var watching: [NSObjectProtocol] = []
  /// The header's form: true in full screen. Told inside the frame's slide.
  package var changed: (Bool) -> Void = { _ in }
  package init(_ w: NSWindow) {
    window = w
    FullScreenBar.watch(w, pill: true)
    let center = NotificationCenter.default
    watching.append(center.addObserver(forName: NSWindow.didEnterFullScreenNotification, object: w, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { self?.entered() }
    })
    watching.append(center.addObserver(forName: NSWindow.willExitFullScreenNotification, object: w, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { self?.lights(0, seconds: 0) }
    })
    watching.append(center.addObserver(forName: NSWindow.didExitFullScreenNotification, object: w, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { self?.left() }
    })
  }
  deinit { watching.forEach(NotificationCenter.default.removeObserver) }
  private func entered() {
    withAnimation(Frame.slide) { changed(true) }
  }
  private func left() {
    guard let w = window else { return }
    WindowGround.giveBack(w)
    withAnimation(Frame.slide) { changed(false) }
    /* once the header has slid out of their way: shown at once, the sidebar's button slid out from under them */
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.lights(1, seconds: 0.2) }
  }
  private func lights(_ alpha: CGFloat, seconds: Double) {
    guard let bs = window?.lights else { return }
    if seconds == 0 { bs.forEach { $0.alphaValue = alpha }; return }
    NSAnimationContext.runAnimationGroup { c in c.duration = seconds; bs.forEach { $0.animator().alphaValue = alpha } }
  }
}

/* ---------- the window's buttons moved off AppKit's place, and kept there ---------- The buttons on the header line
   are the user's decision: a fault here is fixed in the placing, never by leaving them at macOS's place. Public calls
   alone, for the App Store: AppKit's own offset for them (NSThemeFrame) and buttons of the app's own
   (standardWindowButton(_:for:), no glyphs on hover on macOS 27.2) were tried and refused. `drop` lower than macOS puts
   them (their middles at 26 below the window's top; a card's header line is at 30: the card's 8 and the 44-tall
   header's 22). In a window only: in full screen they are left where macOS puts them, since moved there, the green one,
   which AppKit lays out last at every frame of the bar's slide, was drawn at macOS's place for 3 to 5 frames of each
   slide. AppKit has no setting for it: they are moved again each time AppKit puts them back, heard as their frames
   change, as Electron's and Tauri's windows do, and once AppKit has laid out the view they stand in, by a view of ours
   in it, before anything is drawn: AppKit puts the three back one after another and a frame change is heard only at the
   next button's, so the green one stood 4 higher while the window's edge was dragged. And as the window resizes: a
   resize of its height alone (its top edge dragged) puts them back with that view's size unchanged, so it is not laid
   out again (macOS 27.2). */
@MainActor package final class LowerButtons: NSObject {
  private weak var window: NSWindow?
  private var drop: CGFloat
  private var placed: [ObjectIdentifier: CGFloat] = [:]   /* the place given each button */
  private var busy = false, queued = false
  private var sliding = 0   /* buttons moving under AppKit's animation (set(drop:animated:)) */

  package init(_ window: NSWindow, drop: CGFloat = Frame.lightsDrop) {
    self.drop = drop
    super.init()
    self.window = window
    for b in window.lights {
      b.postsFrameChangedNotifications = true
      NotificationCenter.default.addObserver(self, selector: #selector(moved), name: NSView.frameDidChangeNotification, object: b)
    }
    NotificationCenter.default.addObserver(self, selector: #selector(moved), name: NSWindow.didResizeNotification, object: window)
    if let up = window.lights.first?.superview {
      let watch = Watch(frame: up.bounds)
      watch.autoresizingMask = [.width, .height]
      watch.owner = self
      up.addSubview(watch, positioned: .below, relativeTo: nil)
    }
    place()
  }
  /* a view as large as the one the buttons stand in, under them, drawing nothing and taking no click: its layout
     follows AppKit's of that view, the buttons already put back */
  private final class Watch: NSView {
    weak var owner: LowerButtons?
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func layout() { super.layout(); owner?.place() }
  }

  /* lowered by another amount: each button where we put it moved by the difference, in step with SwiftUI's change that
     asked for it when that is animated (the frame's slide, 0.32 s); one at AppKit's own place is lowered the new amount
     at its next placing */
  package func set(drop new: CGFloat, animated: Bool = false) {
    let by = new - drop
    drop = new
    guard by != 0, let w = window, !w.styleMask.contains(.fullScreen) else { return }
    busy = true
    defer { busy = false }
    for b in w.lights {
      guard let up = b.superview, let p = placed[ObjectIdentifier(b)], abs(b.frame.minY - p) < 0.5 else { continue }
      let y = up.isFlipped ? p + by : p - by
      placed[ObjectIdentifier(b)] = y
      guard animated else { b.setFrameOrigin(NSPoint(x: b.frame.minX, y: y)); continue }
      /* each step of AppKit's animation a frame change heard: left alone until it ends, or each was taken for AppKit's
         own place and lowered again */
      sliding += 1
      NSAnimationContext.runAnimationGroup({ c in
        c.duration = 0.32; c.timingFunction = CAMediaTimingFunction(controlPoints: 0.25, 0.1, 0.25, 1)
        b.animator().setFrameOrigin(NSPoint(x: b.frame.minX, y: y))
      }, completionHandler: { [weak self] in
        MainActor.assumeIsolated { guard let self else { return }; self.sliding -= 1; if self.sliding == 0 { self.place() } }
      })
    }
  }

  /* at once, and again a turn later: AppKit lays one button out while another is being moved, a change heard while busy */
  @objc private func moved() {
    place()
    guard !queued else { return }
    queued = true
    DispatchQueue.main.async { [weak self] in self?.queued = false; self?.place() }
  }

  private func place() {
    guard !busy, sliding == 0, let w = window, !w.styleMask.contains(.fullScreen) else { return }
    busy = true
    defer { busy = false }
    for b in w.lights {
      guard let up = b.superview else { continue }
      let y = b.frame.minY
      if let p = placed[ObjectIdentifier(b)], abs(y - p) < 0.5 { continue }   /* where we put it */
      let to = up.isFlipped ? y + drop : y - drop                            /* AppKit's place, moved */
      b.setFrameOrigin(NSPoint(x: b.frame.minX, y: to))
      placed[ObjectIdentifier(b)] = to
    }
  }
}
