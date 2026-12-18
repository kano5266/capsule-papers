/* the first run, card after card: the library's place, the look, what to do on one card (Safari's button while it is
   off, the agents' skill while an agent found has none), Chat's choice when an agent is on this Mac, Zotero's import
   when its data is. The library opens after the last. A kept library not found shows the place alone */
import AppKit
import SafariServices
import SwiftUI
import CommonRules
import PapersCore

struct Welcome: View {
  @EnvironmentObject var libraries: Libraries
  @ObservedObject private var agents = ChatAgents.shared
  @ObservedObject private var command = PapersCommand.shared
  @State private var step: Step?
  @State private var root: URL?
  @State private var size: CGSize?
  @State private var safariOff = false   /* as Welcome opened: its row is asked */
  @State private var safariOn = false    /* as Safari says now */
  @State private var leaving = false
  @Environment(\.accessibilityReduceMotion) private var still

  enum Step: Hashable { case place, create, look, todo, chat, zotero, review }

  var body: some View {
    ZStack {
      WindowGround(bar: .pill).ignoresSafeArea()
      BarWash().ignoresSafeArea()
      /* one card on the app's glass, its size eased to each step's while the steps cross-fade inside it; each step a
         view of its own: one Continue kept across steps keeps the first step's action on Return */
      ZStack {
        Group {
          switch step ?? first {
          case .place: PlaceCard(missing: libraries.missing, found: found, cloud: libraries.capsule, chosen: placed) { step = .create }
          case .create: NewLibraryCard(back: { step = .place }, made: placed)
          case .look: LookCard(back: { before(.look) }) { after(.look) }
          case .todo:
            TodoCard(safari: safariOff, safariOn: safariOn, skill: Self.store ? false : command.unset, skillDone: command.skills == .current, busy: command.busy,
                     password: command.needsTool, cliDone: [.installed, .homebrew].contains(command.tool),
                     agents: command.agentNames, open: {
              SFSafariApplication.showPreferencesForExtension(withIdentifier: Self.safariButton) { _ in }
            }, install: { command.installBoth() }, back: { before(.todo) }) { after(.todo) }
          case .chat:
            ChatChoiceCard(agents: agents.installed.map { ($0.id, agents.title($0.id)) }, chosen: agents.defaultAgent, back: { before(.chat) }) { on in
              UserDefaults.standard.set(on, forKey: ChatSwitch.key)
              after(.chat)
            }
          case .zotero:
            let into = target ?? Library.papers(in: Library.homeFolder.appendingPathComponent("Capsule"))
            ZoteroImportCard(root: into, name: into.deletingLastPathComponent().lastPathComponent, skip: "Start with an Empty Library", done: "Continue", back: { before(.zotero) }, skipFirst: true) { brought in
              if brought { step = .review } else { finish() }
            }
          case .review:
            let into = target ?? Library.papers(in: Library.homeFolder.appendingPathComponent("Capsule"))
            TagReviewCard(root: into) { finish() }
          }
        }
        .id(step ?? first)
        .fixedSize()
        .onGeometryChange(for: CGSize.self, of: \.size) { new in
          withAnimation(size == nil || still ? nil : .smooth(duration: 0.3)) { size = new }
        }
        .transition(.opacity)
      }
      /* the steps laid out in the whole window, which never moves: a step on its way out keeps its place in its
         container, and in the card's own frame it rode the card's top-left corner as the card eased about its centre */
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .mask { GlassCard.inner.frame(width: size?.width, height: size?.height) }
      .background { if let size { GlassCard(size: size) } }
      .blur(radius: leaving && !still ? 4 : 0)
      .scaleEffect(leaving && !still ? 0.98 : 1)
      .opacity(size == nil || leaving ? 0 : 1)
      .animation(.smooth(duration: 0.3), value: step)
      .animation(.easeIn(duration: 0.18), value: leaving)
    }
    .ignoresSafeArea()
    .onAppear {
      if libraries.missing == nil {
        agents.refresh()
        command.refresh()
        checkSafari(first: true)
      }
    }
    /* Safari says nothing when its button is turned on: asked again each time Papers comes back to the front */
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in checkSafari(first: false) }
  }

  /* a copy with no button of its own, or another id, is told no such extension: no row */
  private func checkSafari(first: Bool) {
    SFSafariExtensionManager.getStateOfSafariExtension(withIdentifier: Self.safariButton) { state, _ in
      DispatchQueue.main.async {
        if first { safariOff = state.map { !$0.isEnabled } ?? false }
        safariOn = state?.isEnabled ?? false
      }
    }
  }

  private var first: Step {
    return .place
  }

  private var found: URL? {
    return Libraries.sandboxed ? nil : Library.libraryFound   /* seen in a sandbox, not reachable until picked */
  }

  private func placed(_ library: URL) {
    root = Library.papers(in: library)
    if libraries.missing != nil { finish() } else { after(.place) }
  }

  static let store = false
  static var safariButton: String { (Bundle.main.bundleIdentifier ?? "") + ".extension" }

  /* the card after `done`, each only when it applies */
  private func after(_ done: Step) {
    let order: [Step] = [.look, .todo, .chat, .zotero]
    let next = order.firstIndex(of: done).map { $0 + 1 } ?? 0
    for s in order[next...] where applies(s) { step = s; return }
    finish()
  }

  /* the card before `s` that applied, the place first of all */
  private func before(_ s: Step) {
    let order: [Step] = [.look, .todo, .chat, .zotero]
    guard let i = order.firstIndex(of: s) else { return }
    for b in order[..<i].reversed() where applies(b) { step = b; return }
    step = .place
  }

  private func applies(_ s: Step) -> Bool {
    switch s {
    case .todo: return safariOff || command.unset
    case .chat:
      if agents.installed.isEmpty { UserDefaults.standard.set(false, forKey: ChatSwitch.key); return false }
      return true
    case .zotero: return FileManager.default.fileExists(atPath: ZoteroLibrary.standard.appendingPathComponent("zotero.sqlite").path)
    default: return true
    }
  }

  /* the papers folder chosen */
  private var target: URL? {
    return root
  }

  /* the card leaves into a blur, faster than the library comes in on the same wash (LibraryWindow.arriving) */
  private func finish() {
    guard let target, !leaving else { return }
    leaving = true
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
      LibraryWindow.arriving = true
      libraries.open(target)
    }
  }
}

// ---------- the cards ----------

/* a floating card (FloatingGlass) holding a card of its own: white by day, Papers' card at night, as the browser
   button's popup */
private struct GlassCard: View {
  static let inner = FloatingCard<EmptyView>.inner
  let size: CGSize
  @Environment(\.colorScheme) private var scheme
  var body: some View {
    let day = scheme == .light
    Self.inner.fill(day ? Color.white : Color(white: 0.11).opacity(0.8))
      .overlay(Self.inner.strokeBorder(Color.white.opacity(day ? 0 : 0.14), lineWidth: 0.5))
      .frame(width: size.width, height: size.height)
      .floatingGlass()
  }
}

/* three ways in, as Obsidian's welcome: the quick start, a new library, one already made */
private struct PlaceCard: View {
  let missing: String?
  let found: URL?
  let cloud: URL?   /* a sandboxed Papers' Capsule folder in iCloud Drive */
  let chosen: (URL) -> Void
  let create: () -> Void

  var body: some View {
    let quick = found ?? cloud ?? Library.homeFolder.appendingPathComponent("Capsule")
    VStack(spacing: 0) {
      Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 80, height: 80)
      Text(missing == nil ? "Where to Keep Your Library" : "Library Not Found").font(.title2.weight(.semibold)).multilineTextAlignment(.center).padding(.top, 8)
      Group {
        if let missing, Libraries.sandboxed { Text("Papers can’t open \(missing). Choose it again to keep using it.") }
        else if let missing { Text("\(missing) can’t be found.") } else { Text("Choose a folder to keep your papers in.") }
      }
      .foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
      VStack(spacing: 6) {
        /* a sandboxed Papers reaches a folder only once it is picked: the panel opens where the quick start would go */
        Button { if !Libraries.sandboxed || found ?? cloud != nil { chosen(quick) } else if let u = Self.pick(prompt: String(localized: "Choose"), at: quick.deletingLastPathComponent()) { chosen(u) } } label: {
          Group {
            if let found { Text("Continue with “\(found.lastPathComponent)”") }
            else if cloud != nil || Library.iCloudDrive != nil { Text("Use iCloud Drive") } else { Text("Use This Mac") }
          }
          .frame(minWidth: 180)
        }
        .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
        Text(Library.shown(quick)).font(.callout).foregroundStyle(.secondary)
      }
      .padding(.top, 20)
      VStack(spacing: 0) {
        row("Create New Library", "Name it and choose where it goes.", "Create…", create)
        Divider()
        row(found == nil ? "Open Existing Library" : "Open Another Library", found == nil ? "A library you already have." : "A library somewhere else.", "Open…") {
          if let u = Self.pick(prompt: String(localized: "Open")) { chosen(u) }
        }
      }
      .padding(.horizontal, 14)
      .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.04)))
      .padding(.top, 16)
    }
    .padding(.horizontal, 32).padding(.top, 28).padding(.bottom, 24)
    .frame(width: 500)
  }

  private func row(_ title: LocalizedStringKey, _ line: LocalizedStringKey, _ button: LocalizedStringKey, _ act: @escaping () -> Void) -> some View {
    HStack(spacing: 12) {
      VStack(alignment: .leading, spacing: 2) {
        Text(title).font(.headline)
        Text(line).font(.callout).foregroundStyle(.secondary)
      }
      Spacer()
      Button(button, action: act)
    }
    .padding(.vertical, 12)
  }

  static func pick(prompt: String, at place: URL = Library.homeFolder) -> URL? {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.canCreateDirectories = true
    panel.directoryURL = place
    panel.prompt = prompt
    return panel.runModal() == .OK ? panel.url : nil
  }
}

/* a new library: a name and a place, then made there */
private struct NewLibraryCard: View {
  let back: () -> Void
  let made: (URL) -> Void
  @State private var name = "Capsule"
  @State private var place = Library.homeFolder

  var body: some View {
    let trimmed = name.trimmingCharacters(in: .whitespaces), target = place.appendingPathComponent(trimmed)
    let taken = !trimmed.isEmpty && FileManager.default.fileExists(atPath: target.path)
    let bad = trimmed.isEmpty || trimmed.contains("/") || trimmed.hasPrefix(".")
    VStack(spacing: 0) {
      Text("New Library").font(.title2.weight(.semibold))
      Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 12) {
        GridRow {
          Text("Name").font(.headline)
          TextField("", text: $name).textFieldStyle(.roundedBorder)
        }
        GridRow {
          Text("Location").font(.headline)
          HStack {
            Text(Library.shown(place)).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
            Button("Browse…") { if let u = PlaceCard.pick(prompt: String(localized: "Choose")) { place = u } }
          }
        }
      }
      .padding(14)
      .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.04)))
      .padding(.top, 18)
      Group {
        if taken { Text("A folder named “\(trimmed)” is already there.") }
        else if !bad { Text("\(trimmed) will be made in \(Library.shown(place)).") } else { Text(verbatim: " ") }
      }
      .font(.callout).foregroundStyle(.secondary).padding(.top, 12)
      HStack {
        Spacer()
        Button("Back", action: back).keyboardShortcut(.cancelAction)
        Button("Create") {
          guard (try? FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)) != nil else { return }
          made(target)
        }
        .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(bad || taken)
      }
      .controlSize(.large).padding(.top, 20)
    }
    .padding(.horizontal, 32).padding(.top, 28).padding(.bottom, 24)
    .frame(width: 500)
  }
}

/* the look, as the Mac's Setup Assistant asks it: a picture of the window for each appearance, the app's colours as
   dots under them; each taken at once, so the window behind the card turns with it */
private struct LookCard: View {
  let back: () -> Void, next: () -> Void
  @AppStorage("appearance") private var appearance = "system"
  @AppStorage("colour") private var colour = AppColour.blue.rawValue
  private let looks: [(tag: String, name: LocalizedStringKey)] = [("light", "Light"), ("dark", "Dark"), ("system", "System")]

  var body: some View {
    let chosen = AppColour(rawValue: colour) ?? .blue
    VStack(spacing: 0) {
      Text("Choose Your Look").font(.title2.weight(.semibold))
      Text("Pick how Papers looks, and its colour.").foregroundStyle(.secondary).padding(.top, 6)
      HStack(spacing: 18) {
        ForEach(looks, id: \.tag) { look in
          let on = appearance == look.tag
          Button {
            appearance = look.tag
            Appearance.apply(look.tag)
          } label: {
            VStack(spacing: 7) {
              WindowPicture(colour: chosen, look: look.tag)
                .padding(3)
                .overlay { if on { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(chosen.pen, lineWidth: 2.5) } }
              Text(look.name).font(.callout.weight(on ? .semibold : .regular))
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityAddTraits(on ? .isSelected : [])
        }
      }
      .padding(.top, 22)
      ColourDots(colour: $colour, size: 22, gap: 6).padding(.top, 20)
      Text(chosen.name).font(.callout).foregroundStyle(.secondary).padding(.top, 2)
      HStack {
        Text("You can change these in Settings.").font(.callout).foregroundStyle(.secondary)
        Spacer()
        Button("Back", action: back).keyboardShortcut(.cancelAction)
        Button("Continue", action: next).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
      }
      .controlSize(.large).padding(.top, 18)
    }
    .padding(.horizontal, 32).padding(.top, 28).padding(.bottom, 24)
    .frame(width: 500)
  }
}

/* Papers' window drawn small: its wash in the colour, the sidebar and the paper on their cards; System half by day and
   half at night, as the Mac's own pictures of it */
private struct WindowPicture: View {
  let colour: AppColour, look: String
  var body: some View {
    Group {
      switch look {
      case "light": window(night: false)
      case "dark": window(night: true)
      default: window(night: false).overlay(window(night: true).mask(LowerRight()))
      }
    }
    .frame(width: 132, height: 86)
    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(.black.opacity(0.18), lineWidth: 0.5))
  }

  private func window(night: Bool) -> some View {
    let card = night ? Color(white: 0.12) : .white, line = night ? Color(white: 0.30) : Color(white: 0.85)
    func bars(_ widths: [CGFloat]) -> some View {
      ForEach(Array(widths.enumerated()), id: \.offset) { Capsule().fill(line).frame(width: $0.element, height: 3) }
    }
    return ZStack(alignment: .topLeading) {
      night ? Color(white: 0.08) : Color.white
      LinearGradient(stops: colour.wash(night: night), startPoint: .topLeading, endPoint: .bottomTrailing)
      HStack(spacing: 4) { ForEach(0..<3, id: \.self) { _ in Circle().fill(line).frame(width: 4, height: 4) } }.offset(x: 7, y: 6)
      HStack(alignment: .top, spacing: 4) {
        VStack(alignment: .leading, spacing: 4) {
          Capsule().fill(Color(nsColor: colour.pen(night: night))).frame(width: 22, height: 4)
          bars([18, 20, 15])
        }
        .padding(5).frame(width: 34, height: 65, alignment: .topLeading)
        .background(card.opacity(0.85), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        VStack(alignment: .leading, spacing: 4) {
          Capsule().fill(night ? Color(white: 0.85) : Color(white: 0.17)).frame(width: 44, height: 4)
          bars([66, 60, 66, 48])
        }
        .padding(7).frame(width: 82, height: 65, alignment: .topLeading)
        .background(card, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
      }
      .offset(x: 6, y: 15)
    }
  }

  private struct LowerRight: Shape {
    func path(in r: CGRect) -> Path { Path { p in p.move(to: CGPoint(x: r.maxX, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.maxY)); p.addLine(to: CGPoint(x: r.minX, y: r.maxY)); p.closeSubpath() } }
  }
}

/* what the person is asked to do, a row each and each only when it applies: Continue lit once every row shown is done,
   Not Now to leave them. Safari keeps a new app's extension off until it is turned on in its own Settings */
private struct TodoCard: View {
  let safari: Bool, safariOn: Bool
  let skill: Bool, skillDone: Bool, busy: Bool
  let password: Bool, cliDone: Bool   /* the CLI to put on the PATH first; there now */
  let agents: String   /* the agents found, named */
  let open: () -> Void, install: () -> Void, back: () -> Void
  let done: () -> Void
  @State private var installedHere = false
  @State private var asking = false
  @AppStorage("colour") private var colour = AppColour.blue.rawValue

  private var skillShown: Bool { skill || installedHere }
  private var allDone: Bool { (!safari || safariOn) && (!skillShown || skillDone) }

  var body: some View {
    let pen = (AppColour(rawValue: colour) ?? .blue).pen
    VStack(spacing: 0) {
      Image(systemName: "gearshape").font(.system(size: 40)).foregroundStyle(pen).frame(height: 64)
      Text("A few more things").font(.title2.weight(.semibold)).padding(.top, 10)
      VStack(spacing: 0) {
        if safari {
          if safariOn {
            row("safari", "Save papers from Safari", "Papers’ button is on in Safari.") { finished("On") }
          } else {
            row("safari", "Save papers from Safari", "Turn on Papers’ button in Safari’s Settings.") { Button("Open Safari Settings", action: open) }
          }
        }
        if skillShown {
          if safari { Divider() }
          if skillDone {
            row("terminal", "Your library for your agents", cliDone ? "The papers skill and CLI are installed." : "The papers skill is installed for \(agents). The CLI can be installed in Settings.") { finished("Installed") }
          } else {
            row("terminal", "Your library for your agents", "With the papers skill and CLI, \(agents) can find, cite and add papers in your library for you.") {
              if busy { ProgressView().controlSize(.small) } else { Button("Install") { if password { asking = true } else { installedHere = true; install() } } }
            }
          }
        }
      }
      .padding(.horizontal, 14)
      .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
      .padding(.top, 18)
      HStack {
        Spacer()
        Button("Back", action: back)
        Button("Not Now", action: done).keyboardShortcut(.cancelAction)
        Button("Continue", action: done).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(!allDone)
      }
      .controlSize(.large).padding(.top, 24)
    }
    .padding(.horizontal, 32).padding(.top, 28).padding(.bottom, 24)
    .frame(width: 500)
    /* what will happen said first, before macOS asks for the password, as Settings' Install… */
    .alert("Install the papers skill and CLI?", isPresented: $asking) {
      Button("Cancel", role: .cancel) {}
      Button("Install") { installedHere = true; install() }
    } message: {
      Text("Papers will install the papers skill for \(agents), and put a link named papers in /usr/local/bin so Terminal finds it. macOS will ask for your password.")
    }
  }

  private func finished(_ word: LocalizedStringKey) -> some View {
    HStack(spacing: 5) {
      Image(systemName: "checkmark.circle.fill").foregroundStyle((AppColour(rawValue: colour) ?? .blue).pen)
      Text(word).foregroundStyle(.secondary)
    }
  }

  private func row(_ symbol: String, _ title: LocalizedStringKey, _ text: LocalizedStringKey, @ViewBuilder control: () -> some View) -> some View {
    HStack(spacing: 12) {
      Image(systemName: symbol).font(.system(size: 20)).foregroundStyle((AppColour(rawValue: colour) ?? .blue).pen).frame(width: 30)
      VStack(alignment: .leading, spacing: 1) {
        Text(title).fontWeight(.semibold)
        Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      control()
    }
    .padding(.vertical, 12)
  }
}

/* a choice: Chat on or not, the agents found named, the one new chats start with marked */
private struct ChatChoiceCard: View {
  let agents: [(id: String, title: String)]
  let chosen: String
  let back: () -> Void
  let turned: (Bool) -> Void
  @AppStorage("colour") private var colour = AppColour.blue.rawValue

  init(agents: [(String, String)], chosen: String, back: @escaping () -> Void, turned: @escaping (Bool) -> Void) {
    self.agents = agents.map { (id: $0.0, title: $0.1) }; self.chosen = chosen; self.back = back; self.turned = turned
  }

  var body: some View {
    VStack(spacing: 0) {
      Image(systemName: Frame.chatSymbol).font(.system(size: 40)).foregroundStyle((AppColour(rawValue: colour) ?? .blue).pen).frame(height: 64)
      Text("Chat about your papers").font(.title2.weight(.semibold)).multilineTextAlignment(.center).padding(.top, 10)
      Text("Ask an agent about a paper, and it answers from the PDF and your library. It signs in with its own account, so the papers you chat about go to its provider.")
        .foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).padding(.top, 8)
      Text("Agents on this Mac").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 16).padding(.bottom, 6).padding(.leading, 2)
      VStack(spacing: 0) {
        ForEach(Array(agents.enumerated()), id: \.element.id) { i, a in
          if i > 0 { Divider() }
          HStack {
            Text(verbatim: a.title).fontWeight(.semibold)
            Spacer()
            if a.id == chosen { Text(String(localized: "welcome.chat.default", defaultValue: "Default", comment: "Welcome's Chat card: the agent new chats start with")).foregroundStyle(.secondary) }
          }
          .padding(.vertical, 9)
        }
      }
      .padding(.horizontal, 14)
      .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
      HStack {
        Text("You can change this in Settings.").font(.callout).foregroundStyle(.secondary)
        Spacer()
        Button("Back", action: back)
        Button("Not Now") { turned(false) }.keyboardShortcut(.cancelAction)
        Button("Turn On Chat") { turned(true) }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
      }
      .controlSize(.large).padding(.top, 24)
    }
    .padding(.horizontal, 32).padding(.top, 28).padding(.bottom, 24)
    .frame(width: 500)
  }
}

/* after Zotero's import, what came in as the sidebar shows it: the collections as pinned rows, the tags as capsules,
   each with its papers; a click leaves one out, its papers staying */
private struct TagReviewCard: View {
  let root: URL
  let done: () -> Void
  @State private var library: Library?
  @State private var out: Set<String> = []
  @State private var open: Set<String> = []   /* the collections unfolded; all folded at first */
  @AppStorage("colour") private var colour = AppColour.blue.rawValue

  var body: some View {
    VStack(spacing: 0) {
      Image(systemName: "tag").font(.system(size: 40)).foregroundStyle((AppColour(rawValue: colour) ?? .blue).pen).frame(height: 64)
      Text("Tags from Zotero").font(.title2.weight(.semibold)).padding(.top, 10)
      Text("Click one to leave it out. Its papers stay.").foregroundStyle(.secondary).padding(.top, 6)
      if let library {
        let rows = library.info.pinnedRows
        let places = Set(library.info.pinnedPlaces)
        let tags = library.info.tags.keys.filter { t in !places.contains(t) && !rows.contains { TagName.within(t, $0.tag) } && count(t, library) > 0 }
          .sorted { (count($0, library), $1) > (count($1, library), $0) }
        ScrollView {
          VStack(alignment: .leading, spacing: 0) {
            if !rows.isEmpty {
              heading("Collections, pinned in the sidebar")
              VStack(spacing: 0) {
                ForEach(rows, id: \.tag) { r in
                  ForEach([r.tag] + (open.contains(r.tag) ? r.inside : []), id: \.self) { t in
                    /* the row's own action runs on the press and again on the release (SidebarRow), right for choosing
                       and wrong for a switch: the row only drawn, the click a button over it (a button whose label
                       takes no clicks takes none either) */
                    PinnedTagRow(title: String(t.split(separator: "/").last ?? ""), count: count(t, library), chosen: false,
                                 depth: t == r.tag ? 0 : 1, mark: library.info.color(of: t).map { TagTint.of($0).mark }, choose: {},
                                 fold: nil, struck: left(t))
                    .allowsHitTesting(false)
                    .overlay {
                      Button { flip(t) } label: { Color.clear.contentShape(Rectangle()) }
                        .buttonStyle(.plain).accessibilityLabel(Text(verbatim: String(t.split(separator: "/").last ?? "")))
                    }
                    .overlay(alignment: .leading) {
                      if t == r.tag && !r.inside.isEmpty {
                        SidebarFold(open: open.contains(t)) {
                          withAnimation(.smooth(duration: 0.2)) { if open.contains(t) { open.remove(t) } else { open.insert(t) } }
                        }
                      }
                    }
                    .opacity(left(t) ? 0.38 : 1)
                    .transition(.opacity)
                  }
                }
              }
              .sidebarFolds(rows)
              .padding(.vertical, 6).padding(.horizontal, 10)
              .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.04)))
            }
            if !tags.isEmpty {
              heading("Tags").padding(.top, rows.isEmpty ? 0 : 14)
              Flow(spacing: 6) {
                ForEach(tags, id: \.self) { t in
                  Button { flip(t) } label: {
                    HStack(spacing: 4) {
                      Text(verbatim: t).strikethrough(out.contains(t)).lineLimit(1)
                      Text(count(t, library), format: .number).foregroundStyle(.secondary).monospacedDigit()
                    }
                    .font(.callout).padding(.horizontal, 9).padding(.vertical, 4)
                    .modifier(TagFill(color: library.info.color(of: t), on: false))
                    .contentShape(Capsule())
                  }
                  .buttonStyle(.plain).opacity(out.contains(t) ? 0.38 : 1)
                }
              }
              .padding(10)
              .frame(maxWidth: .infinity, alignment: .leading)
              .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.04)))
            }
          }
          .padding(.top, 18)
        }
        .frame(maxHeight: 380)
        .fixedSize(horizontal: false, vertical: true)
      } else {
        ProgressView().controlSize(.small).padding(.top, 18)
      }
      HStack {
        Text("You can change these later in the sidebar.").font(.callout).foregroundStyle(.secondary)
        Spacer()
        Button("Continue") { leave() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
      }
      .controlSize(.large).padding(.top, 22)
    }
    .padding(.horizontal, 32).padding(.top, 28).padding(.bottom, 24)
    .frame(width: 500)
    .task {
      let root = root
      let lib = await Task.detached { let l = Library(root: root); l.load(); return l }.value
      library = lib
    }
  }

  private func heading(_ s: LocalizedStringKey) -> some View {
    Text(s).font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.bottom, 6).padding(.leading, 2)
  }
  private func count(_ t: String, _ l: Library) -> Int { l.papers.filter { $0.carries(t) }.count }
  /* a row left out, or inside one left out */
  private func left(_ t: String) -> Bool { out.contains { TagName.within(t, $0) } }
  private func flip(_ t: String) {
    if out.contains(t) { out.remove(t) } else { out.insert(t) }
  }
  /* the tags left out taken off their papers, a parent before its children (removeTag takes those with it) */
  private func leave() {
    guard let library, !out.isEmpty else { return done() }
    let gone = out.sorted { $0.count < $1.count }.filter { t in !out.contains { $0 != t && TagName.within(t, $0) } }
    Task.detached {
      for t in gone { _ = try? library.removeTag(t) }
      await MainActor.run { done() }
    }
  }
}
