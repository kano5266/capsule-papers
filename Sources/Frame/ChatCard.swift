/* as Capsule Slides' conversation card (Conversation.swift) */
import AppKit
import SwiftUI

package struct ChatCard<Foot: View>: View {
  @AppSetting(\.cardGlass, "ChatCard") private var glass
  @ObservedObject var chat: Chat
  @ObservedObject private var checks = CiteChecks.shared   /* a turn's count of quotes found, as checks come */
  var prompt: LocalizedStringResource = "Ask"
  /* a reply's citations checked against the PDF and shown when clicked; nil, plain links */
  var cites: ChatCites? = nil
  var place: ((ChatStep) -> (() -> Void)?)? = nil
  var context: ChatContext? = nil
  /* a pick's chip under the pointer: its number; nil when the pointer leaves */
  var light: (Int?) -> Void = { _ in }
  /* words sent or queued: the app lets go of its picks */
  var sent: () -> Void = {}
  /* offered while there is a context and nothing is typed, sent with it */
  var contextPrompts: [ChatPrompts.Prompt] = []
  /* the context let go from the field (Proof: the words selected, an area), by its chip's × */
  var letGoContext: (() -> Void)? = nil
  /* one chip of the context let go by its ×, by its place among them */
  var letGoChip: ((Int) -> Void)? = nil
  /* nil, the card's own words and symbol */
  var say: ((ChatStep) -> (words: String, symbol: String)?)? = nil
  /* the words being written, when the app keeps them */
  var text: Binding<String>? = nil
  /* the app's own sending, which asks the chat itself; the context nil, what goes with the words now */
  var ask: ((String, ChatContext?) -> Void)? = nil
  /* false: a card kept in the window while put away, which counts no reply as seen */
  var shown = true
  var takesKeys = true
  var focus = 0   /* changed: the field given the keys */
  var hasKeys: (Bool) -> Void = { _ in }
  /* Escape in the field with no request waiting */
  var escape: (() -> Void)? = nil
  /* New Chat at the card's top left, for an app with no header of its own */
  var newChat = false
  /* the conversation's top inset: clear of New Chat and History where they are shown, else ChatGPT's 12 points */
  private var top: CGFloat { newChat ? 44 : 12 }
  @ViewBuilder var foot: (ChatTurn) -> Foot
  @AppSetting(\.appColour, "ChatCard") private var colour
  @Environment(\.colorScheme) private var scheme
  @Environment(\.controlActiveState) private var active   /* .key: the window in use, the app in front */
  @ObservedObject private var unread = ChatUnread.shared
  @ObservedObject private var agents = ChatAgents.shared
  @State private var prompts: [ChatPrompts.Prompt] = []
  @State private var own = ""
  private var words: String {
    get { text?.wrappedValue ?? own }
    nonmutating set { if let text { text.wrappedValue = newValue } else { own = newValue } }
  }
  @FocusState private var focused: Bool
  @State private var following = true   /* the end kept in view as the reply grows */
  @State private var scrolling = false   /* the person's scrolling, not the card's following */
  @State private var atEnd = true
  /* the question just asked, held at the card's top while its reply writes downward under it, as ChatGPT and Zed's
     agent panel hold theirs; let go when the person scrolls */
  @State private var pinned: UUID?
  @State private var viewport: CGFloat = 0
  @State private var room: CGFloat = 54
  @State private var floating: CGFloat = 54   /* what floats over the field as it is now, the pill and the ring only when shown */
  @State private var overPill = false
  /* the field's keys as the pill reads them, set after SwiftUI's focus update: on macOS 27 a glass removal set off
     inside that update is drawn cut, though its animation runs */
  @State private var pillKeys = false
  @State private var flipped: Set<UUID> = []   /* turns whose work is folded other than as it would be */
  @State private var overStep: String?
  /* the request waiting's: an edit's new text as changed, the answers given so far */
  @State private var changed: String?
  @State private var answers: [String] = []
  @State private var picked: Set<String> = []
  /* the words sent rise out of the field into their bubble, as Telegram's */
  @State private var sending: String?
  @State private var flying: (id: UUID, words: String)?
  @State private var attached: [URL] = []
  @State private var overChip: String?   /* the chip under the pointer, which shows its × */   /* files dropped on the card, going with the next words */
  @State private var landed = false
  @Namespace private var flight
  @Namespace private var pillGlass
  @Namespace private var arrowGlass
  @StateObject private var chain = PillChain()
  @Environment(\.accessibilityReduceMotion) private var reduce
  private var flightSpring: Animation { .spring(duration: 0.35, bounce: 0.22) }
  /* every size below as drawn at 13 */
  @AppStorage(ChatType.sizeKey) private var typeSize = ChatType.standard
  @AppStorage(ChatType.faceKey) private var typeFace = ChatType.Face.system.rawValue
  private var type: ChatType { ChatType(size: typeSize, face: typeFace) }

  package var body: some View {
    Group {
      if case .missing(let why) = chat.state, chat.turns.isEmpty {
        Text(why).font(type.font(13)).foregroundStyle(.secondary).padding(16).frame(maxWidth: .infinity, maxHeight: .infinity).padding(.bottom, room)
      } else {
        ScrollViewReader { reader in
          ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
              ForEach(chat.turns) { t in
                /* the newest turn as tall as the card above the field at least, so that scrolled to its top the end
                   meets the field */
                turn(t).frame(minHeight: t.id == chat.turns.last?.id ? max(0, viewport - room - 6) : nil, alignment: .top).id(t.id)
                if t.id != chat.turns.last?.id { Divider().padding(.vertical, 2) }
              }
              ForEach(chat.queued) { q in queued(q) }
              /* the end as a view, not padding, so scrolled to, the last words stand above the field */
              Color.clear.frame(height: room + 6).id("end")
            }
            .padding(EdgeInsets(top: 4, leading: 16, bottom: 0, trailing: 16))
          }
          /* opened at its end: scrolled there on appearing, the lazy stack measured the turns before it to find the end */
          .defaultScrollAnchor(.bottom, for: .initialOffset)
          .contentMargins(.bottom, room, for: .scrollIndicators)
          /* the room under New Chat and History (8 in, 28 tall, 8 under), where a question held at the top lands */
          .contentMargins(.top, top, for: .scrollContent)
          .onScrollGeometryChange(for: CGFloat.self) { $0.containerSize.height } action: { _, h in viewport = h }
          .onScrollGeometryChange(for: [Int].self) { g in [Int(g.contentOffset.y / 50) * 50, Int(g.containerSize.height), Int(g.contentSize.height / 50) * 50] } action: { _, v in
            ChatLook.say("offset \(v[0]), card \(v[1]), content \(v[2]), turns \(chat.turns.count)")
          }
          /* only the person's scrolling stops the following: a reply growing faster than the scroll follows leaves the
             end out of view for a moment. 70 points from the end counts as the end, StackBlitz's use-stick-to-bottom's */
          .onScrollPhaseChange { _, phase in
            scrolling = phase == .interacting || phase == .decelerating
            if scrolling { pinned = nil }
          }
          .onScrollGeometryChange(for: Bool.self) { g in g.contentOffset.y + g.containerSize.height >= g.contentSize.height - 70 } action: { _, end in
            atEnd = end
            if end { if pinned == nil { following = true } } else if scrolling { following = false }
          }
          .onChange(of: chat.turns) { was, now in
            if let last = now.last, !last.over, now.count == was.count + 1, was.last?.id == (now.count > 1 ? now[now.count - 2].id : nil) {
              /* a question asked, here or elsewhere (its turn not over: a conversation of one turn read in is no
                 question): to the card's top once its turn has its height */
              pinned = last.id; following = false
              DispatchQueue.main.async { withAnimation(.smooth(duration: 0.25)) { reader.scrollTo(last.id, anchor: .top) } }
            } else if was.isEmpty || (following && pinned == nil) {
              withAnimation(.smooth(duration: 0.2)) { reader.scrollTo("end", anchor: .bottom) }
            }
          }
          .onChange(of: chat.queued.count) { was, now in
            guard now > was else { return }
            pinned = nil; following = true
            withAnimation(.smooth(duration: 0.2)) { reader.scrollTo("end", anchor: .bottom) }
          }
          .onChange(of: chat.asking?.id) { _, id in
            changed = nil; answers = []; picked = []
            if id != nil, following, pinned == nil { withAnimation(.smooth(duration: 0.2)) { reader.scrollTo("end", anchor: .bottom) } }
          }
          /* what floats over the field grown (the prompts back, more lines typed): the end kept above it */
          .onChange(of: room) { _, _ in if following, pinned == nil { reader.scrollTo("end", anchor: .bottom) } }
          /* the card's height known (after the first layout, which put the end in view with the newest turn not yet
             grown to it) or changed: its place kept */
          .onChange(of: viewport) { _, _ in
            if let p = pinned { reader.scrollTo(p, anchor: .top) } else if following { reader.scrollTo("end", anchor: .bottom) }
          }
          /* in and out as the capsules over the field come and go */
          .overlay(alignment: .bottom) {
            GlassGroup {
              if !atEnd {
                Button { pinned = nil; following = true; withAnimation(.smooth) { reader.scrollTo("end", anchor: .bottom) } } label: {
                  Image(systemName: "arrow.down").font(.system(size: 12, weight: .semibold)).frame(width: 30, height: 30)
                }
                .buttonStyle(.plain).appGlass(in: Circle(), interactive: true)
                .glassID("newest", in: arrowGlass).glassTransition(.materialize)
                .help("Go to the newest").accessibilityLabel("Go to the newest")
                .onAppear { ChatLook.say("the arrow shown") }.onDisappear { ChatLook.say("the arrow gone") }
              }
            }
            .onChange(of: atEnd) { _, e in ChatLook.say("at the end: \(e)") }
            .animation(atEnd ? ChatPill.leave : ChatPill.spring, value: atEnd)
            .padding(.bottom, floating + 2).animation(ChatPill.spring, value: floating)
          }
        }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .overlay(alignment: .bottom) {
      VStack(alignment: .leading, spacing: 6) {
        let withContext = context?.chips.isEmpty == false && !contextPrompts.isEmpty && blank && chat.state != .working
        let shownPrompts = withContext ? contextPrompts : chat.turns.isEmpty && chat.queued.isEmpty ? prompts : []
        /* the prompts placed by the chain (PillChain), not by the layout's animation; frames only while it moves */
        TimelineView(.animation(paused: !chain.moving)) { frame in
          let _ = chain.follow(count: shownPrompts.count, pill: pillShown, ring: ringed)
          let _ = chain.step(frame.date)
          GlassGroup(spacing: 6) {
            VStack(alignment: .leading, spacing: 6) {
              ForEach(Array(shownPrompts.enumerated()), id: \.element.id) { i, p in
                Button { dispatch(p.words, withContext ? context : nil); sent() } label: {
                  Text(p.id).font(type.font(12)).padding(.horizontal, 11).frame(height: ChatPill.height)
                    .appGlass(in: Capsule(), interactive: true)
                }
                .buttonStyle(.plain).help(p.words)
                .offset(y: chain.offset(shownPrompts.count - 1 - i))
                .glassID(p.id, in: pillGlass).glassTransition(.materialize)
                .animation(nil, value: pillShown).animation(nil, value: ringed)
              }
              if pillShown {
                ChatPill(chat: chat, type: type).onHover { overPill = $0 }
                  .modifier(PillPop())
                  .glassID("pill", in: pillGlass).glassTransition(.matchedGeometry)
              }
              field
                .glassID("field", in: pillGlass)
                .padding(.top, ringed ? 5 : 0)   /* 6 points from the edge seen: the keys' ring reaches 5 outside the field */
            }
          }
          .animation(pillShown ? ChatPill.spring : ChatPill.leave, value: pillShown)
          .animation(ChatPill.spring, value: ringed)
          .animation(ChatPill.spring, value: shownPrompts.map(\.id))
        }
      }
      .padding(10)
      /* the conversation's room as if the pill and the ring were always there, so it never moves as they come and go */
      .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { [pillShown, ringed] h in
        room = h + (pillShown ? 0 : ChatPill.height + 6) + (ringed ? 0 : 5); floating = h
      }
    }
    .overlay(alignment: .topLeading) { if let f = flying { flyingBubble(f) } }
    .overlay(alignment: .topLeading) {
      if newChat, !chat.turns.isEmpty || !chat.past.isEmpty {
        HStack(spacing: 6) { NewChatButton(chat: chat); HistoryButton(chat: chat) }.padding(8)
      }
    }
    .onChange(of: chat.turns.last?.id) { _, id in
      guard let id, let w = sending, let t = chat.turns.last, t.asked == w.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
      sending = nil
      if reduce { return }
      landed = false
      flying = (id, t.asked)
      DispatchQueue.main.async {
        withAnimation(flightSpring) { landed = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { if flying?.id == id { flying = nil } }
      }
    }
    .onAppear {
      if takesKeys { focused = true }; chat.show(); prompts = ChatPrompts.all(own: chat.prompts); agents.refresh()
      /* CAPSULE_CHAT_ATTACH=<file>: attached as a drop would, for a look */
      if let f = ProcessInfo.processInfo.environment["CAPSULE_CHAT_ATTACH"], attached.isEmpty { attached = [URL(fileURLWithPath: f)] }
    }
    .onChange(of: focus) { _, _ in DispatchQueue.main.async { if shown { focused = true } } }
    .onChange(of: focused) { _, f in if shown { hasKeys(f) } }
    .onChange(of: focused, initial: true) { _, f in DispatchQueue.main.async { pillKeys = f } }
    .onDisappear { chat.hide() }
    .dropDestination(for: URL.self) { urls, _ in
      let new = urls.filter { Self.attachable($0) && !attached.contains($0) }
      attached += new
      return !new.isEmpty
    }
    /* a turn ending as it is looked at is seen at once, before the service tells anyone it is unseen */
    .onChange(of: looking) { _, on in if on, unread.has(chat.doc) { ChatUnread.shared.seen(chat.doc) } }
    .onChange(of: unread.has(chat.doc), initial: true) { _, has in if has, looking { ChatUnread.shared.seen(chat.doc) } }
    .onChange(of: chat.state) { was, now in if was == .working, now != .working, active == .key, atEnd { ChatUnread.shared.seen(chat.doc) } }
    .onChange(of: chat.state) { was, now in
      guard was == .working, now == .idle, let q = chat.queued.first else { return }
      let t = chat.turns.last
      guard q.now || (t?.stopped != true && t?.denied != true && t?.failed == nil && t?.limit == nil) else { return }
      chat.queued.removeFirst()
      dispatch(q.words, q.context)
    }
  }
  private var pillShown: Bool { (pillKeys && blank && chat.state != .working && chat.asking == nil) || overPill }
  private var ringed: Bool { pillKeys && chat.state != .working }
  private var looking: Bool { shown && active == .key && atEnd && chat.state != .working }

  @ViewBuilder private func turn(_ t: ChatTurn) -> some View {
    let busy = t.id == chat.turns.last?.id && chat.state == .working
    let parts = t.parts
    let last = parts.indices.last.flatMap { i -> Int? in if case .said = parts[i] { return i } else { return nil } }
    let reply = busy ? nil : last
    let work = Array(parts[..<(reply ?? parts.count)])
    let stepCount = work.reduce(0) { n, p in if case .steps(let s) = p { return n + s.count } else { return n } }
    let open = busy != flipped.contains(t.id)
    let named = !t.agent.isEmpty && Set(chat.turns.map(\.agent).filter { !$0.isEmpty }).count > 1
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Spacer(minLength: 28)
        asked(t.asked, t.chips).textSelection(.enabled)
          .background { Color.clear.matchedGeometryEffect(id: "ground-\(t.id)", in: flight, properties: .frame) }
          .matchedGeometryEffect(id: "words-\(t.id)", in: flight, properties: .position, anchor: .bottomLeading)
          .opacity(flying?.id == t.id || (t.id == chat.turns.last?.id && sending != nil && t.asked == sending?.trimmingCharacters(in: .whitespacesAndNewlines)) ? 0 : 1)
      }
      if stepCount == 0 {
        if named { Text(ChatAgents.name(t.agent)).font(type.font(11.5, .medium)) }
        ForEach(work.indices, id: \.self) { i in part(work[i], quiet: false, underWay: busy && i == work.count - 1) }
        if busy, let r = chat.asking { held(r) }
      } else {
        Button { withAnimation(.smooth(duration: 0.25)) { if flipped.contains(t.id) { flipped.remove(t.id) } else { flipped.insert(t.id) } } } label: {
          HStack(spacing: 6) {
            Image(systemName: "chevron.right").font(type.font(9, .semibold)).rotationEffect(.degrees(open ? 90 : 0)).frame(width: 12)
            if named { Text(ChatAgents.name(t.agent)).foregroundStyle(.primary).fontWeight(.medium) + Text(" · ") + Text(worked(t, stepCount, busy: busy)) }
            else { Text(worked(t, stepCount, busy: busy)) }
          }
          .font(type.font(11.5)).foregroundStyle(.secondary).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        if open {
          VStack(alignment: .leading, spacing: 8) {
            ForEach(work.indices, id: \.self) { i in part(work[i], quiet: true, underWay: busy && i == work.count - 1) }
            if busy, let r = chat.asking { held(r) }
          }
          .padding(.leading, 10)
          .overlay(alignment: .leading) { Rectangle().fill(Color.primary.opacity(0.12)).frame(width: 1) }
          .padding(.leading, 5)
        }
      }
      if busy, parts.isEmpty { step(ChatStep(id: "thinking", tool: "", what: ""), words: String(localized: "Thinking"), underWay: true) }
      if let reply { part(parts[reply], quiet: false, underWay: false) }
      if let s = t.signIn { signIn(t, s) }
      else if let why = t.failed { Text(why).font(type.font(11.5)).foregroundStyle(.red.opacity(0.8)) }
      if t.stopped { Text("Stopped").font(type.font(11.5)).foregroundStyle(.secondary) }
      if t.denied { Text("Denied").font(type.font(11.5)).foregroundStyle(.secondary) }
      if let w = t.limit {
        Text(w).font(type.font(11.5)).foregroundStyle(.secondary)
        if t.id == chat.turns.last?.id, chat.state != .working {
          let others = agents.installed.filter { $0.id != t.agent && $0.signedIn != false }
          if !others.isEmpty {
            let each = ForEach(others) { a in
              pill(String(localized: "Continue with \(a.name)")) {
                chat.use(agent: a.id)
                dispatch(t.asked, t.chips.isEmpty && t.told.isEmpty ? nil : ChatContext(chips: t.chips, told: t.told))
              }
              .fixedSize()
            }
            ViewThatFits(in: .horizontal) {
              HStack(spacing: 6) { each }
              VStack(alignment: .leading, spacing: 5) { each }
            }
            .font(type.font(11)).foregroundStyle(.secondary)
          }
        }
      }
      if t.over, let c = cites { count(t, c) }
      if t.over { foot(t) }
    }
  }
  @ViewBuilder private func part(_ p: ChatPart, quiet: Bool, underWay: Bool) -> some View {
    switch p {
    case .said(let text):
      MarkdownText(text: text, size: type.scaled(quiet ? 11.5 : 13), cites: quiet ? nil : cites, reading: !quiet, design: type.design, scale: type.body / 13)
        .foregroundStyle(quiet ? .secondary : .primary)
        .contextMenu {
          Button("Copy") { copy(MarkdownText.plain(text)) }
          Button("Copy as Markdown") { copy(text) }
        }
    case .draft(let text): MarkdownText(text: text, size: type.scaled(quiet ? 11.5 : 13), reading: !quiet, design: type.design, scale: type.body / 13).foregroundStyle(quiet ? .secondary : .primary)
    case .steps(let all): steps(all, underWay: underWay)
    }
  }
  private func worked(_ t: ChatTurn, _ count: Int, busy: Bool) -> String {
    let n = count == 1 ? String(localized: "1 step") : String(localized: "\(count) steps")
    if busy { return String(localized: "Working · \(n)") }
    guard let secs = t.seconds else { return String(localized: "Worked · \(n)") }
    let s = Int(secs.rounded()), m = (s + 30) / 60
    return s < 60 ? String(localized: "Worked \(max(1, s)) s · \(n)") : m < 60 ? String(localized: "Worked \(m) min · \(n)")
      : String(localized: "Worked \(m / 60) h \(m % 60) min · \(n)")
  }

  @ViewBuilder private func count(_ t: ChatTurn, _ c: ChatCites) -> some View {
    let all = t.parts.flatMap { p -> [ChatCite] in if case .said(let s) = p { return MarkdownText.cites(in: s) }; return [] }.filter { !$0.wholePage }
    if !all.isEmpty {
      let found = all.map { c.found($0) }
      let quotes = "\(all.count) \(all.count == 1 ? "quote" : "quotes")"
      let missed = found.filter { $0 == false }.count
      Text(found.contains(nil) ? quotes : quotes + " · " + (missed == 0 ? "all found" : "\(missed) not found"))
        .font(type.font(11.5)).foregroundStyle(.secondary)
    }
  }

  private func steps(_ all: [ChatStep], underWay: Bool) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      ForEach(all) { s in step(s, words: say?(s)?.words ?? s.words, underWay: underWay && !s.done && s.id != chat.asking?.step) }
    }
  }
  private func step(_ s: ChatStep, words: String, underWay: Bool) -> some View {
    let go = underWay ? nil : place?(s)
    let lit = go != nil && overStep == s.id
    return HStack(spacing: 6) {
      if underWay {
        Circle().fill(LinearGradient(colors: [Color(red: 1, green: 0.42, blue: 0.6), Color(red: 0.71, green: 0.49, blue: 1), Color(red: 0.42, green: 0.64, blue: 1)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing)).frame(width: 6, height: 6)
      }
      Image(systemName: s.failed ? "xmark" : s.tool.isEmpty ? "ellipsis" : say?(s)?.symbol ?? Self.symbol(s.tool, kind: s.kind)).font(type.font(10)).frame(width: 15)
      if underWay { ShimmerText(text: words, truncation: .middle) }
      else { Text(words).lineLimit(1).truncationMode(.middle) }
      if lit { Spacer(minLength: 4); Image(systemName: "arrow.forward").font(type.font(9, .semibold)).foregroundStyle(.secondary) }
    }
    .font(type.font(11.5, underWay ? .medium : .regular))
    .foregroundStyle(underWay || lit ? .primary : .secondary)
    .padding(.horizontal, 6).padding(.vertical, 1)
    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(lit ? 0.06 : 0)))
    .padding(.horizontal, -6)
    .contentShape(Rectangle())
    .onHover { over in if over { overStep = s.id } else if overStep == s.id { overStep = nil } }
    .onTapGesture { go?() }
  }
  static func symbol(_ tool: String, kind: String = "") -> String {
    switch tool {
    case "Read": return "doc.text"
    case "Edit", "MultiEdit", "Write": return "pencil"
    case "Grep", "Glob": return "magnifyingglass"
    case "Bash": return "terminal"
    case "AskUserQuestion": return "questionmark.bubble"
    default: break
    }
    switch tool.components(separatedBy: "__").last ?? tool {
    case "find_text", "search_library": return "magnifyingglass"
    case "add_mark": return "highlighter"
    case "note_mark": return "text.bubble"
    case "remove_mark": return "eraser"
    case "get_view": return "eye"
    case "list_marks", "get_outline": return "list.bullet"
    case "add_paper": return "plus"
    default: break
    }
    switch kind {
    case "read": return "doc.text"
    case "edit": return "pencil"
    case "search": return "magnifyingglass"
    case "execute": return "terminal"
    default: return "ellipsis"
    }
  }

  private var field: some View {
    let ready = !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    return VStack(alignment: .leading, spacing: 7) {
      if context?.chips.isEmpty == false || !attached.isEmpty {
        /* each chip let go by the × under the pointer: the app's own through letGoChip, else letGoContext, which lets
           all of them go; a dropped file here */
        HStack(spacing: 4) {
          let shown = context?.chips ?? []
          ForEach(Array(shown.prefix(3).enumerated()), id: \.offset) { i, c in
            chip(c, small: false, key: "context-\(i)", remove: letGoChip.map { f in { f(i) } } ?? letGoContext)
          }
          if shown.count > 3 { Text(verbatim: "+\(shown.count - 3)").font(type.font(11.5, .semibold)).foregroundStyle(.secondary) }
          ForEach(attached, id: \.self) { u in
            chip(ChatChip(text: u.lastPathComponent, picture: u.path), small: false, key: u.path, remove: { attached.removeAll { $0 == u } })
          }
        }
        .fixedSize()
        .padding(.leading, -6).padding(.top, 3)
      }
      HStack(spacing: 8) {
      TextField(sending != nil || flying != nil ? "" : question != nil ? String(localized: "Or type an answer") : String(localized: prompt), text: Binding(get: { words }, set: { words = $0 }), axis: .vertical).textFieldStyle(.plain).font(type.font(13)).lineLimit(1...6)
        .focused($focused).onSubmit(send).tint(colour.pen)
        /* ⌘Return sends now, the turn stopped for the words, as Cursor's; Return queues them */
        .onKeyPress(.return, phases: .down) { k in
          guard k.modifiers.contains(.command) else { return .ignored }
          sendNowTyped(); return .handled
        }
        /* a request is answered from the field, which keeps the keys, so they never go astray */
        .onExitCommand { if chat.asking != nil, blank { deny() } else if chat.asking == nil { escape?() } }
        .onChange(of: words) { was, now in
          guard was.isEmpty, let q = question, now.count == 1, let n = Int(now), n >= 1, n <= q.choices.count else { return }
          words = ""
          choose(q.choices[n - 1].label, in: q)
        }
        .background(alignment: .bottomLeading) {
          Color.clear.frame(width: 1, height: 1).padding(EdgeInsets(top: 0, leading: -10, bottom: -6, trailing: 0))
            .matchedGeometryEffect(id: "words-field", in: flight, properties: .position, anchor: .bottomLeading)
        }
      let stop = chat.state == .working && words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      Button { if stop { chat.stop() } else { send() } } label: {
        Image(systemName: stop ? "stop.fill" : "arrow.up").font(.system(size: stop ? 9 : 11, weight: .bold)).foregroundStyle(.white)
          .frame(width: 24, height: 24).background(Circle().fill(colour.pen.opacity(ready || stop ? 1 : 0.35)))
      }
      .buttonStyle(.plain).disabled(!(ready || stop)).help(stop ? String(localized: "Stop") : String(localized: "Send")).accessibilityLabel(stop ? String(localized: "Stop") : String(localized: "Send"))
      }
    }
    .padding(.leading, 14).padding(.trailing, 6).padding(.vertical, 5)
    .frame(minHeight: 34)
    .background { Color.clear.matchedGeometryEffect(id: "ground-field", in: flight, properties: .frame) }
    .appGlass(in: RoundedRectangle(cornerRadius: 17, style: .continuous), interactive: true)
    /* the work's light before the keys': this field keeps the keys after a question is sent, so the agent's colours
       would never show. The keys by day a ring, as the Mac's focus ring: white light has nothing to stand on over white
       glass on a white card */
    .overlay {
      let keys = focused && chat.state != .working
      ZStack {
        AskLight(glow: chat.asking != nil ? .waiting : chat.state == .working ? .working : keys && scheme == .dark ? .keys : .none, radius: 17)
        if keys, scheme == .light {
          RoundedRectangle(cornerRadius: 20.5, style: .continuous).stroke(colour.pen.opacity(0.55), lineWidth: 3).padding(-3.5)
            .allowsHitTesting(false)
        }
      }
    }
  }
  private var blank: Bool { words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
  private func send() {
    if let r = chat.asking {
      if let q = question, !blank { let w = words.trimmingCharacters(in: .whitespacesAndNewlines); words = ""; choose(w, in: q, typed: true); return }
      if blank { allow(r); return }
    }
    let w = words
    guard !w.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
    words = ""
    if chat.state == .working {
      chat.queued.append(ChatQueued(words: w.trimmingCharacters(in: .whitespacesAndNewlines), context: withFiles(context?.chips.isEmpty == false ? context : nil)))
      sent()
      return
    }
    sending = w
    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { if sending == w { sending = nil } }
    dispatch(w, nil)
    sent()
  }
  private func dispatch(_ w: String, _ with: ChatContext?) {
    let given = withFiles(with)
    if let ask { ask(w, given) } else { chat.ask(w, with: given ?? (context?.chips.isEmpty == false ? context : nil)) }
  }
  /* the files dropped on the card going with the words, each a chip after the app's, and let go: what goes with them is
     the app's when the words come with none of their own */
  private func withFiles(_ with: ChatContext?) -> ChatContext? {
    guard !attached.isEmpty else { return with }
    let base = with ?? (context?.chips.isEmpty == false ? context : nil)
    let files = attached.map { ChatChip(text: $0.lastPathComponent, picture: $0.path) }
    let told = attached.map { "the file \($0.lastPathComponent), attached" }.joined(separator: "; ")
    attached = []
    return ChatContext(chips: (base?.chips ?? []) + files, told: [base?.told ?? "", told].filter { !$0.isEmpty }.joined(separator: "\n"))
  }
  /* a PDF or a picture: what an agent takes with a question */
  static func attachable(_ u: URL) -> Bool { u.isFileURL && ["pdf", "png", "jpg", "jpeg"].contains(u.pathExtension.lowercased()) }

   // ---------- words waiting for the turn to end ----------

  private func queued(_ q: ChatQueued) -> some View {
    VStack(alignment: .trailing, spacing: 5) {
      HStack {
        Spacer(minLength: 28)
        VStack(alignment: .leading, spacing: 6) {
          if let c = q.context, !c.chips.isEmpty { chips(c.chips, small: true) }
          Text(q.words).font(type.font(13)).lineSpacing(type.scaled(3)).fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(.primary.opacity(0.7))
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(colour.pen.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
        .textSelection(.enabled)
      }
      HStack(spacing: 8) {
        if chat.state == .working {
          Image(systemName: "clock").font(type.font(10))
          Text("After this turn")
        }
        pill(chat.state == .working ? String(localized: "Send Now") : String(localized: "Send")) { sendNow(q) }
        pill(String(localized: "Remove")) { chat.queued.removeAll { $0.id == q.id } }
      }
      .font(type.font(11)).foregroundStyle(.secondary)
    }
    .frame(maxWidth: .infinity, alignment: .trailing)
  }
  /* a turn ended for want of a sign-in: the agent's own way to sign in, offered here where Capsule can start it, then
     the question asked again by a press, never on its own */
  @ViewBuilder private func signIn(_ t: ChatTurn, _ s: ChatSignIn) -> some View {
    let title = agents.title(t.agent)
    let last = t.id == chat.turns.last?.id && chat.state != .working
    let signed = last && agents.signedIn(t.agent) == true
    let way = s.how ?? {
      switch t.agent {
      case "claude": return String(localized: "Sign in here, or with `claude auth login` in Terminal.")
      case "codex": return String(localized: "Sign in here, or with `codex login` in Terminal.")
      default: return String(localized: "Sign in here, or in \(title) itself.")
      }
    }()
    let said = signed ? String(localized: "\(title) is signed in.") : String(localized: "\(title) needs you to sign in.") + " " + way
    Text((try? AttributedString(markdown: said)) ?? AttributedString(said)).font(type.font(11.5)).foregroundStyle(.secondary)
    if last {
      Group {
        if agents.signingIn == t.agent {
          HStack(spacing: 5) { ProgressView().controlSize(.mini); Text("Signing in…") }
        } else if signed {
          pill(String(localized: "Ask Again")) {
            dispatch(t.asked, t.chips.isEmpty && t.told.isEmpty ? nil : ChatContext(chips: t.chips, told: t.told))
          }
          .fixedSize()
        } else if s.how == nil {
          pill(String(localized: "Sign In…")) { agents.signIn(t.agent) }.fixedSize()
        }
        if let why = agents.trouble[t.agent] { Text(why) }
      }
      .font(type.font(11)).foregroundStyle(.secondary)
    }
  }
  private func pill(_ words: String, _ act: @escaping () -> Void) -> some View {
    Button(action: act) {
      Text(words).padding(.horizontal, 7).frame(minHeight: 18)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.07)))
    }
    .buttonStyle(.plain)
  }
  private func sendNowTyped() {
    guard chat.state == .working, chat.asking == nil, !blank else { send(); return }
    chat.queued.insert(ChatQueued(words: words.trimmingCharacters(in: .whitespacesAndNewlines), context: context?.chips.isEmpty == false ? context : nil, now: true), at: 0)
    words = ""
    sent()
    chat.stop()
  }
  private func sendNow(_ q: ChatQueued) {
    guard let i = chat.queued.firstIndex(where: { $0.id == q.id }) else { return }
    var item = chat.queued.remove(at: i)
    if chat.state == .working {
      item.now = true
      chat.queued.insert(item, at: 0)
      chat.stop()
    } else {
      dispatch(item.words, item.context)
    }
  }
   // ---------- a request waiting: in the turn, under the step it holds up ----------

  private var question: ChatRequest.Question? {
    guard case .questions(let all)? = chat.asking?.kind, answers.count < all.count else { return nil }
    return all[answers.count]
  }
  private func allow(_ r: ChatRequest) {
    switch r.kind {
    case .edit(_, _, let new):
      var input = r.input
      if let c = changed, c != new { input["new_string"] = c }
      chat.answer(allow: true, input: input)
    case .questions(let all):
      if let q = question, q.many, !picked.isEmpty { choose(q.choices.map(\.label).filter(picked.contains).joined(separator: ", "), in: q, typed: true); return }
      if answers.count == all.count { finish(r, all) }
    default: chat.answer(allow: true)
    }
  }
  private func deny() { chat.answer(allow: false) }
  private func choose(_ label: String, in q: ChatRequest.Question, typed: Bool = false) {
    guard let r = chat.asking, case .questions(let all) = r.kind else { return }
    if q.many, !typed { if picked.contains(label) { picked.remove(label) } else { picked.insert(label) }; return }
    answers.append(label); picked = []
    if answers.count == all.count { finish(r, all) }
  }
  /* the answers by each question's words, as the Agent SDK gives them */
  private func finish(_ r: ChatRequest, _ all: [ChatRequest.Question]) {
    var input = r.input
    input["answers"] = Dictionary(zip(all.map(\.text), answers), uniquingKeysWith: { a, _ in a })
    chat.answer(allow: true, input: input)
  }

  private func held(_ r: ChatRequest) -> some View {
    let marks = blank
    return VStack(alignment: .leading, spacing: 6) {
      HStack(alignment: .firstTextBaseline, spacing: 5) {
        Image(systemName: Self.symbol(r.tool, kind: r.agentKind ?? "")).foregroundStyle(AskLight.waiting)
        Text(heldTitle(r)).fixedSize(horizontal: false, vertical: true)
      }
      .font(type.font(12, .semibold))
      switch r.kind {
      case .command(let c): code(c)
      case .tool(_, let what): if !what.isEmpty { code(what) }
      case .change: EmptyView()
      case .write(_, let text):
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        code(lines.prefix(8).joined(separator: "\n") + (lines.count > 8 ? "\n…" : ""))
      case .edit(let file, let old, let new): diff(file, old, new)
      case .questions:
        if let q = question {
          VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(q.choices.enumerated()), id: \.offset) { i, c in choice(i + 1, c, on: picked.contains(c.label)) { choose(c.label, in: q) } }
          }
        }
      }
      HStack(spacing: 6) {
        if case .questions = r.kind {
          if let q = question, q.choices.count > 1, marks { Text("1–\(q.choices.count) to choose") }
        } else {
          TimelineView(.periodic(from: .now, by: 1)) { c in Text(left(r.until, c.date)) }
        }
        Spacer(minLength: 6)
        if case .questions = r.kind {
          pill(String(localized: "Skip"), key: marks ? "esc" : nil, on: false) { deny() }
          if question?.many == true { pill(String(localized: "Answer"), key: marks ? "⏎" : nil, on: true) { allow(r) } }
        } else {
          pill(String(localized: "Deny"), key: marks ? "esc" : nil, on: false) { deny() }
          pill(String(localized: "Allow"), key: marks ? "⏎" : nil, on: true) { allow(r) }
        }
      }
      .font(type.font(10.5)).foregroundStyle(.secondary)
    }
    .padding(.horizontal, 8).padding(.vertical, 7)
    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(AskLight.waiting.opacity(0.09)))
    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(AskLight.waiting.opacity(0.35), lineWidth: 1))
    .padding(.top, 2)
  }
  private func heldTitle(_ r: ChatRequest) -> String {
    switch r.kind {
    case .command: return String(localized: "Run this command?")
    case .edit(let file, _, _): return String(localized: "Edit \(file)?")
    case .write(let file, _): return String(localized: "Write \(file)?")
    case .questions: return question?.text ?? ""
    case .tool(let name, _): return r.agentKind == nil ? String(localized: "Use \(name)?") : String(localized: "Allow \(name)?")
    case .change(let file): return String(localized: "Edit \(file)?")
    }
  }
  private func left(_ until: Date, _ now: Date) -> String {
    let s = max(0, Int(until.timeIntervalSince(now).rounded()))
    let time = String(format: "%d:%02d", s / 60, s % 60)
    return String(localized: "Denied in \(time) if unanswered")
  }
  private func code(_ s: String) -> some View {
    Text(s).font(.system(size: type.scaled(11.5), design: .monospaced)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
      .padding(.horizontal, 6).padding(.vertical, 3).frame(maxWidth: .infinity, alignment: .leading)
      .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.primary.opacity(0.07)))
  }
  private func diff(_ file: String, _ old: String, _ new: String) -> some View {
    let mono = Font.system(size: type.scaled(11.5), design: .monospaced)
    let gone = old.split(separator: "\n", omittingEmptySubsequences: false)
    return VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 5) { Image(systemName: "doc.text"); Text(file) }.font(type.font(11)).foregroundStyle(.secondary)
        .padding(.horizontal, 7).padding(.vertical, 2).frame(maxWidth: .infinity, alignment: .leading).background(Color.primary.opacity(0.04))
      ForEach(Array(gone.prefix(12).enumerated()), id: \.offset) { _, l in
        Text("- " + l).font(mono).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 7).frame(maxWidth: .infinity, alignment: .leading).background(Color.red.opacity(0.13))
      }
      if gone.count > 12 { Text(verbatim: "…").font(mono).padding(.horizontal, 7) }
      HStack(alignment: .firstTextBaseline, spacing: 0) {
        Text(verbatim: "+ ").font(mono)
        TextField("", text: Binding(get: { changed ?? new }, set: { changed = $0 }), axis: .vertical).textFieldStyle(.plain).font(mono).tint(colour.pen)
          .onSubmit { if let r = chat.asking { allow(r) } }
      }
      .padding(.horizontal, 7).frame(maxWidth: .infinity, alignment: .leading).background(Color.green.opacity(0.14))
    }
    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
  }
  private func choice(_ n: Int, _ c: ChatRequest.Question.Choice, on: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      HStack(alignment: .firstTextBaseline, spacing: 7) {
        Text(verbatim: "\(n)").font(type.font(10, .semibold)).foregroundStyle(.secondary).frame(minWidth: 15)
          .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.primary.opacity(0.07)))
        VStack(alignment: .leading) {
          Text(c.label).font(type.font(12))
          if !c.detail.isEmpty { Text(c.detail).font(type.font(11)).foregroundStyle(.secondary) }
        }
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 7).padding(.vertical, 4).contentShape(Rectangle())
      .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(on ? colour.pen.opacity(0.22) : Color(nsColor: .textBackgroundColor).opacity(0.6)))
      .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.primary.opacity(on ? 0 : 0.14), lineWidth: 0.5))
    }
    .buttonStyle(.plain)
  }
  private func pill(_ title: String, key: String?, on: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      HStack(spacing: 5) {
        Text(title)
        if let key { Text(verbatim: key).font(type.font(10, .medium)).opacity(0.6) }
      }
      .font(type.font(11)).foregroundStyle(on ? Color.white : Color.primary)
      .padding(.horizontal, 9).frame(height: 20)
      .background(Capsule().fill(on ? colour.pen : Color.clear))
      .overlay(Capsule().strokeBorder(Color.primary.opacity(on ? 0 : 0.18), lineWidth: 0.5))
      .contentShape(Capsule())
    }
    .buttonStyle(.plain)
  }

  private func asked(_ words: String, _ with: [ChatChip]) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      if !with.isEmpty { chips(with, small: true) }
      Text(words).font(type.font(13)).lineSpacing(type.scaled(3)).fixedSize(horizontal: false, vertical: true)
    }
      .padding(.horizontal, 10).padding(.vertical, 6)
      .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(colour.tone.opacity(scheme == .dark ? 0.26 : 0.18)))
  }
  private func flyingBubble(_ f: (id: UUID, words: String)) -> some View {
    let with = chat.turns.first { $0.id == f.id }?.chips ?? []
    return VStack(alignment: .leading, spacing: 6) {
      if !with.isEmpty { chips(with, small: true) }
      Text(f.words).font(type.font(13)).lineSpacing(type.scaled(3)).fixedSize(horizontal: false, vertical: true)
    }
      .padding(.horizontal, 10).padding(.vertical, 6)
      .background {
        RoundedRectangle(cornerRadius: 12, style: .continuous).fill(colour.tone.opacity(scheme == .dark ? 0.26 : 0.18))
          .matchedGeometryEffect(id: landed ? "ground-\(f.id)" : "ground-field", in: flight, properties: .frame, isSource: false)
      }
      .matchedGeometryEffect(id: landed ? "words-\(f.id)" : "words-field", in: flight, properties: .position, anchor: .bottomLeading, isSource: false)
      .allowsHitTesting(false)
  }
  /* as Slides' AskChips */
  /* what goes with words: three chips at most, then how many more */
  private func chips(_ all: [ChatChip], small: Bool) -> some View {
    HStack(spacing: 4) {
      ForEach(Array(all.prefix(3).enumerated()), id: \.offset) { i, c in chip(c, small: small, key: "chip-\(i)") }
      if all.count > 3 { Text(verbatim: "+\(all.count - 3)").font(type.font(small ? 11 : 11.5, .semibold)).foregroundStyle(.secondary) }
    }
    .fixedSize()
  }
  /* a pick in violet with its number; else the app's colour, a PDF's icon as the Finder draws it or a picture before
     the words. remove: an × shown under the pointer, its room kept so the chip does not move as it comes */
  @ViewBuilder private func chip(_ c: ChatChip, small: Bool, key: String, remove: (() -> Void)? = nil) -> some View {
    let size: CGFloat = small ? 11 : 11.5, height: CGFloat = small ? 22 : 24
    let image = c.number == nil ? c.picture.flatMap(Self.image) : nil, document = c.picture.map(Self.isDocument) ?? false
    HStack(spacing: 4) {
      if let n = c.number {
        Text(verbatim: "\(n)").font(type.font(small ? 10 : 10.5, .bold)).foregroundStyle(Self.violetOn)
          .padding(.horizontal, 5).frame(minWidth: small ? 16 : 17, minHeight: small ? 16 : 17, maxHeight: small ? 16 : 17)
          .background(Capsule().fill(Self.violet))
      } else if let image {
        if document { Image(nsImage: image).resizable().aspectRatio(contentMode: .fit).frame(width: small ? 14 : 16, height: small ? 14 : 16) }
        else {
          Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)   /* a line's start, as the words start */
            .frame(width: small ? 20 : 24, height: small ? 14 : 16, alignment: .leading).clipped()
            .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
        }
      }
      Text(c.text).font(type.font(size, .semibold)).lineLimit(1)
      if let remove {
        Button(action: remove) { Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(.secondary) }
          .buttonStyle(.plain).opacity(overChip == key ? 1 : 0).allowsHitTesting(overChip == key)
          .help(String(localized: "Remove \(c.text)")).accessibilityLabel(String(localized: "Remove \(c.text)"))
          .padding(.trailing, -4)
      }
    }
    .padding(.leading, c.number == nil && image == nil ? (small ? 8 : 9) : 4).padding(.trailing, small ? 8 : 9).frame(height: height)
    .background(Capsule().fill(c.number != nil ? Self.violet.opacity(scheme == .dark ? 0.3 : 0.18) : colour.pen.opacity(scheme == .dark ? 0.35 : 0.2)))
    .onHover { h in
      if h { overChip = key } else if overChip == key { overChip = nil }
      if !small, let n = c.number { light(h ? n : nil) }
    }
  }
  static func isDocument(_ path: String) -> Bool { (path as NSString).pathExtension.lowercased() == "pdf" }
  static func image(_ path: String) -> NSImage? { isDocument(path) ? NSWorkspace.shared.icon(forFile: path) : NSImage(contentsOfFile: path) }
  /* Slides' Ink.ai and Ink.aiOn */
  static var violet: Color { Color(nsColor: NSColor(name: nil) { a in
    a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(srgbRed: 0xb4 / 255, green: 0x95 / 255, blue: 0xea / 255, alpha: 1)
                                                       : NSColor(srgbRed: 0x99 / 255, green: 0x73 / 255, blue: 0xcf / 255, alpha: 1)
  }) }
  static var violetOn: Color { Color(nsColor: NSColor(name: nil) { a in
    a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(srgbRed: 0x1b / 255, green: 0x14 / 255, blue: 0x26 / 255, alpha: 1) : .white
  }) }
  private func copy(_ text: String) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string) }
  package init(chat: Chat, prompt: LocalizedStringResource = "Ask", cites: ChatCites? = nil, place: ((ChatStep) -> (() -> Void)?)? = nil, context: ChatContext? = nil, light: @escaping (Int?) -> Void = { _ in }, sent: @escaping () -> Void = {}, contextPrompts: [ChatPrompts.Prompt] = [], letGoContext: (() -> Void)? = nil, letGoChip: ((Int) -> Void)? = nil, say: ((ChatStep) -> (words: String, symbol: String)?)? = nil, text: Binding<String>? = nil, ask: ((String, ChatContext?) -> Void)? = nil, shown: Bool = true, takesKeys: Bool = true, focus: Int = 0, hasKeys: @escaping (Bool) -> Void = { _ in }, escape: (() -> Void)? = nil, newChat: Bool = false, @ViewBuilder foot: @escaping (ChatTurn) -> Foot) {
    self.chat = chat
    self.prompt = prompt
    self.cites = cites
    self.place = place
    self.context = context
    self.light = light
    self.sent = sent
    self.contextPrompts = contextPrompts
    self.letGoContext = letGoContext
    self.letGoChip = letGoChip
    self.say = say
    self.text = text
    self.ask = ask
    self.shown = shown
    self.takesKeys = takesKeys
    self.focus = focus
    self.hasKeys = hasKeys
    self.escape = escape
    self.newChat = newChat
    self.foot = foot
  }
}

/* the old conversation stays in Claude Code's records */
package struct NewChatButton: View {
  @ObservedObject var chat: Chat
  package var body: some View {
    CardButton(symbol: "square.and.pencil", help: "New Chat") { chat.newChat() }
      .disabled(chat.state == .working || chat.turns.isEmpty)
  }
  package init(chat: Chat) { self.chat = chat }
}

/* after Zed's Thread History and Cursor's history button: it grows into a card of the conversations (HeaderDrop) */
package struct HistoryButton: View {
  @ObservedObject var chat: Chat
  @State private var open = ProcessInfo.processInfo.environment["CAPSULE_CHAT_HISTORY"] != nil   /* a look: the list open as it appears */
  package var body: some View {
    if !chat.past.isEmpty {
      HeaderDrop(open: $open, kind: .chip) {
        CardButton(symbol: "clock.arrow.circlepath", help: "Earlier Conversations") { open = true }
          .disabled(chat.state == .working)
      } card: {
        VStack(alignment: .leading, spacing: 1) {
          if let now = chat.turns.first {
            row(now.asked, Self.meta(now.started, chat.turns.count, now: true), current: true) {}
          }
          ForEach(chat.past) { p in row(p.first, Self.meta(p.at, p.turns, now: false), current: false) { open = false; chat.choose(p.id) } }
        }
        .frame(width: 290 - 2 * Frame.floatingInset)
      }
    }
  }
  private func row(_ first: String, _ meta: String, current: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      HStack(alignment: .firstTextBaseline, spacing: 6) {
        Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold)).opacity(current ? 1 : 0).frame(width: 12)
        VStack(alignment: .leading) {
          Text(first).font(.callout.weight(.semibold)).lineLimit(1).truncationMode(.tail)
          Text(meta).font(.subheadline).foregroundStyle(.secondary)
        }
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 8).padding(.vertical, 5).contentShape(Rectangle())
    }
    .buttonStyle(PastRow())
    .disabled(current)
  }
  private static func meta(_ at: Date?, _ turns: Int, now: Bool) -> String {
    let when = now ? String(localized: "Now", comment: "the conversation shown, in the list of a document's conversations") : at.map { $0.formatted(.relative(presentation: .named)) } ?? ""
    let n = turns == 1 ? String(localized: "1 turn") : String(localized: "\(turns) turns")
    return when.isEmpty ? n : String(localized: "\(when) · \(n)")
  }
  package init(chat: Chat) { self.chat = chat }
}
private struct PastRow: ButtonStyle {
  @State private var over = false
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.accentColor.opacity(over ? 0.18 : configuration.isPressed ? 0.25 : 0)))
      .onHover { over = $0 }
  }
}

/* GitHub's Markdown, as an agent writes it, read by Foundation */
package struct MarkdownText: View {
  let text: String
  let size: CGFloat
  var cites: ChatCites? = nil
  /* spaced as Slides' card reads; false, close (the agent's words folded in its work) */
  var reading = true
  /* the card's face, and its size to the 13 it was drawn at, which the room between lines and blocks follows */
  var design: Font.Design = .default
  var scale: CGFloat = 1
  @ObservedObject private var checks = CiteChecks.shared   /* a quote's mark drawn once its check is known */
  /* a table's rows, the first its head */
  private enum Block: Hashable { case para(AttributedString), heading(AttributedString), item(AttributedString, String, Int), code(String), table([[AttributedString]]) }

  package var body: some View {
    let (all, table) = Self.read(text, size: size, design: design, cites: cites)
    let line: CGFloat = (reading ? 4 : 1) * scale
    VStack(alignment: .leading, spacing: 0) {
      ForEach(Array(all.enumerated()), id: \.offset) { i, b in
        let gap: CGFloat = i == 0 ? 0 : { if case .item = b, case .item = all[i - 1] { return (reading ? 6 : 3) * scale }; return (reading ? 10 : 6) * scale }()
        Group {
          switch b {
          case .para(let a): Text(a).font(.system(size: size, design: design)).lineSpacing(line)
          case .heading(let a): Text(a).font(.system(size: size + 0.5, weight: .semibold, design: design)).padding(.top, 4)
          case .item(let a, let mark, let depth):
            HStack(alignment: .firstTextBaseline, spacing: 6) { Text(mark).foregroundStyle(.secondary); Text(a).lineSpacing(line) }
              .font(.system(size: size, design: design)).padding(.leading, CGFloat(depth) * 16)
          case .code(let c):
            Text(c).font(.system(size: size - 1.5, design: .monospaced)).padding(8).frame(maxWidth: .infinity, alignment: .leading)
              .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)))
          case .table(let rows): Self.table(rows, size: size, design: design)
          }
        }
        .padding(.top, gap)
      }
    }
    .textSelection(.enabled)
    .fixedSize(horizontal: false, vertical: true)
    .environment(\.openURL, OpenURLAction { url in
      if url.isFileURL { return cites?.file?(url) == true ? .handled : .systemAction }
      guard url.scheme == "capsule-cite", let i = Int(url.absoluteString.dropFirst("capsule-cite:".count)), table.indices.contains(i) else { return .systemAction }
      cites?.open(table[i]); return .handled
    })
  }

  private static func table(_ rows: [[AttributedString]], size: CGFloat, design: Font.Design) -> some View {
    Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 5) {
      ForEach(rows.indices, id: \.self) { r in
        GridRow {
          ForEach(rows[r].indices, id: \.self) { c in
            Text(rows[r][c]).font(.system(size: size - 1, weight: r == 0 ? .semibold : .regular, design: design)).fixedSize(horizontal: false, vertical: true)
          }
        }
        if r == 0 { Divider().gridCellUnsizedAxes(.horizontal) }
      }
    }
  }

  /* a text is read once, however often it is drawn: read in every body, the parse and the citations' lookups were most
     of what a Chat card cost to build, again at every switch of paper */
  private final class Read { let blocks: [Block], table: [ChatCite]; init(_ b: [Block], _ t: [ChatCite]) { blocks = b; table = t } }
  private final class Cites { let all: [ChatCite]; init(_ a: [ChatCite]) { all = a } }
  private static let reads = NSCache<NSString, Read>(), citesRead = NSCache<NSString, Cites>()
  private static func read(_ text: String, size: CGFloat, design: Font.Design, cites: ChatCites?) -> ([Block], [ChatCite]) {
    let key = "\(cites != nil) \(size) \(design)\n\(text)" as NSString
    if let r = reads.object(forKey: key) { return (r.blocks, r.table) }
    let (b, t, checking) = blocks(text, size: size, design: design, cites: cites)
    if !checking { reads.setObject(Read(b, t), forKey: key) }   /* read again once its quotes are checked */
    return (b, t)
  }

  package static func cites(in text: String) -> [ChatCite] {
    if let c = citesRead.object(forKey: text as NSString) { return c.all }
    guard let a = try? AttributedString(markdown: text, options: .init(interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible)) else { return [] }
    let all = a.runs[\.link].compactMap { link, r in link.flatMap { ChatCite.from($0, text: String(a[r].characters)) } }
    citesRead.setObject(Cites(all), forKey: text as NSString)
    return all
  }

  /* "not found" written after a citation not found, as a SwiftUI text cannot give a part of itself a tooltip; a quote
     still being checked plain, with no mark yet (checking true) */
  private static func marked(_ a: inout AttributedString, size: CGFloat, design: Font.Design, cites: ChatCites) -> (table: [ChatCite], checking: Bool) {
    var found: [(Range<AttributedString.Index>, ChatCite)] = []
    for (link, r) in a.runs[\.link] { if let u = link, let c = ChatCite.from(u, text: String(a[r].characters)) { found.append((r, c)) } }
    var table: [ChatCite] = [], checking = false
    for (i, (r, c)) in found.enumerated().reversed() {
      table.insert(c, at: 0)
      if c.wholePage { a[r].link = URL(string: "capsule-cite:\(i)"); continue }   /* a page, not words: nothing to find */
      guard let ok = cites.found(c) else { a[r].link = nil; checking = true; continue }
      var tag = AttributedString(ok ? " p. \(c.page)" : " not found")
      if let first = a[r].runs.first { tag.presentationIntent = first.presentationIntent }
      tag.font = .system(size: size - 2, design: design); tag.foregroundColor = .secondary
      if ok { a[r].link = URL(string: "capsule-cite:\(i)") } else { a[r].link = nil; a[r].foregroundColor = .secondary }
      a.insert(tag, at: r.upperBound)
    }
    return (table, checking)
  }

  /* a link to a path made a file's link; inline code that is only a path shown as its file's name, a link to it */
  private static func files(_ a: inout AttributedString) {
    var named: [(Range<AttributedString.Index>, URL)] = []
    for r in a.runs {
      if let l = r.link { if let u = ChatFiles.file(l), u != l { a[r.range].link = u }; continue }
      guard r.inlinePresentationIntent?.contains(.code) == true, let u = ChatFiles.file(String(a[r.range].characters)) else { continue }
      named.append((r.range, u))
    }
    for (range, u) in named.reversed() {
      var shown = AttributedString(ChatFiles.name(u))
      if let first = a[range].runs.first { shown.mergeAttributes(first.attributes) }
      shown.link = u
      a.replaceSubrange(range, with: shown)
    }
  }

  private static func blocks(_ text: String, size: CGFloat, design: Font.Design, cites: ChatCites?) -> ([Block], [ChatCite], Bool) {
    guard var a = try? AttributedString(markdown: ChatFiles.directives(text), options: .init(interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible))
    else { return ([.para(AttributedString(text))], [], false) }
    files(&a)
    let (table, checking) = cites.map { marked(&a, size: size, design: design, cites: $0) } ?? ([], false)
    var out: [Block] = [], current: (id: Int, block: Block)?
    var grid: (id: Int, rows: [[AttributedString]], row: Int)?
    func flushGrid() { if let t = grid { out.append(.table(t.rows)) }; grid = nil }
    func flush() { if let c = current { out.append(c.block) }; current = nil; flushGrid() }
    for r in a.runs {
      let intent = r.presentationIntent?.components ?? []
      let piece = AttributedString(a[r.range])
      if let cell = intent.first(where: { if case .tableCell = $0.kind { return true }; return false }), case .tableCell(let column) = cell.kind,
         let whole = intent.first(where: { if case .table = $0.kind { return true }; return false }),
         let row = intent.first(where: { if case .tableRow = $0.kind { return true }; if case .tableHeaderRow = $0.kind { return true }; return false }) {
        if let c = current { out.append(c.block); current = nil }
        if grid?.id != whole.identity { flushGrid(); grid = (whole.identity, [], -1) }
        if grid!.row != row.identity { grid!.rows.append([]); grid!.row = row.identity }
        var cells = grid!.rows[grid!.rows.count - 1]
        while cells.count <= column { cells.append(AttributedString()) }
        cells[column] += piece
        grid!.rows[grid!.rows.count - 1] = cells
        continue
      }
      if grid != nil { flushGrid() }
      guard let inner = intent.first else { flush(); out.append(.para(piece)); continue }
      var block: Block
      switch inner.kind {
      case .header: block = .heading(piece)
      case .codeBlock: block = .code(String(piece.characters))
      default:
        if let item = intent.first(where: { if case .listItem = $0.kind { return true }; return false }), case .listItem(let n) = item.kind {
          let ordered = intent.contains { if case .orderedList = $0.kind { return true }; return false }
          let depth = intent.filter { if case .unorderedList = $0.kind { return true }; if case .orderedList = $0.kind { return true }; return false }.count - 1
          block = .item(piece, ordered ? "\(n)." : "•", max(0, depth))
        } else { block = .para(piece) }
      }
      if let c = current, c.id == inner.identity {
        switch (c.block, block) {
        case (.para(let x), .para(let y)): current = (c.id, .para(x + y))
        case (.heading(let x), .heading(let y)): current = (c.id, .heading(x + y))
        case (.item(let x, let m, let d), .item(let y, _, _)): current = (c.id, .item(x + y, m, d))
        case (.code(let x), .code(let y)): current = (c.id, .code(x + y))
        default: flush(); current = (inner.identity, block)
        }
      } else { flush(); current = (inner.identity, block) }
    }
    flush()
    return (out, table, checking)
  }
  static func plain(_ text: String) -> String {
    guard let a = try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) else { return text }
    return String(a.characters)
  }
}

/* CAPSULE_CHAT_LOG=1: what the card does with its scrolling, said in the app's log, for a trial */
enum ChatLook {
  static let on = ProcessInfo.processInfo.environment["CAPSULE_CHAT_LOG"] != nil
  static func say(_ s: String) { if on { NSLog("chat look: %@", s) } }
}

/* a turn's foot: what the turn changed, in words, and its buttons at the end, small and bordered as the system's */
package struct ChatTurnFoot<Buttons: View>: View {
  let note: Text
  @ViewBuilder let buttons: () -> Buttons
  package var body: some View {
    HStack(spacing: 8) {
      note.font(.callout).foregroundStyle(.secondary)
      Spacer(minLength: 0)
      buttons()
    }
    .buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.small)
  }
  package init(note: Text, @ViewBuilder buttons: @escaping () -> Buttons) { self.note = note; self.buttons = buttons }
}
