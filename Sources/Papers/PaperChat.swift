/* a paper's Chat: the frame's chat, the person's Claude Code run in the paper's folder, which holds its PDF, its.bib
   and the note */
import Combine
import PDFKit
import SwiftUI
import PapersCore

/* the Dock's count, made again whenever the replies or the library change, never kept as a count of its own */
@MainActor enum PapersBadge {
  private static var watch: AnyCancellable?
  static func follow(_ shelf: Shelf) {
    watch = ChatUnread.shared.$docs.map { _ in () }.merge(with: shelf.objectWillChange.map { _ in () })
      .debounce(for: .milliseconds(200), scheduler: RunLoop.main)
      .sink { [weak shelf] in
        MainActor.assumeIsolated {
          guard let shelf else { return }
          ChatUnread.badge(ChatUnread.shared.docs.filter { $0.hasPrefix("paper:") && shelf.paper(String($0.dropFirst(6))) != nil }.count)
        }
      }
    ChatUnread.badge(ChatUnread.shared.docs.filter { $0.hasPrefix("paper:") && shelf.paper(String($0.dropFirst(6))) != nil }.count)
  }
}

/* kept while the app runs: switching papers and back finds the conversation as it was */
@MainActor enum PaperChats {
  private static var chats: [URL: Chat] = [:]
  /* the note as it was before each question (nil inside: there was none), kept here: kept in the view, a write from the
     chat's call did not stay */
  static var before: [UUID: String?] = [:]
  static func chat(for folder: URL) -> Chat {
    if let c = chats[folder] { return c }
    let c = Chat(doc: "paper:" + folder.lastPathComponent, folder: folder)   /* the paper's, the same in Proof (ProofChat.swift) */
    c.asPaper()
    c.servers["papers"] = PaperTools.address(paper: folder.lastPathComponent)
    c.standing = (c.standing ?? "") + Chat.checking
    chats[folder] = c; return c
  }

  /* Proof lights the cited words on their page (its cite request) */
  static func cites(_ shelf: Shelf, _ key: String) -> ChatCites {
    func pdf(_ c: ChatCite) -> URL? { shelf.opened(c.paper ?? key).flatMap { $0.pathExtension.lowercased() == "pdf" ? $0 : nil } }
    return ChatCites(found: { c in
      guard let u = pdf(c) else { return false }
      return CiteChecks.shared.found(c, in: u)
    }, open: { c in
      guard let u = pdf(c) else { NSSound.beep(); return }
      let proof = URL(fileURLWithPath: "/Applications/Proof.app")
      let chosen = Prefs.pdfApp
      guard FileManager.default.fileExists(atPath: proof.path), chosen == nil || chosen?.standardizedFileURL == proof.standardizedFileURL else { return shelf.openFile(u) }
      let p = Process()
      p.executableURL = proof.appendingPathComponent("Contents/MacOS/Proof")
      p.arguments = ["cite", u.path, String(c.page), c.quoted ? "1" : "0", c.words]
      if (try? p.run()) == nil { shelf.openFile(u) }
    })
  }
}

struct PaperChat: View {
  @EnvironmentObject var shelf: Shelf
  let key: String
  @Binding var page: CardPage
  @State private var undone: Set<UUID> = []
  @ObservedObject private var asking = ReaderAsking.shared   /* the reader's words or area, for this paper (ReaderAsking.swift) */

  private var noteURL: URL { shelf.url(key, Documents.note(key)) }
  private var chat: Chat { PaperChats.chat(for: noteURL.deletingLastPathComponent()) }

  var body: some View {
    let read = asking.context(for: key)
    ChatCard(chat: chat, prompt: "Ask about this paper", cites: PaperChats.cites(shelf, key), place: place, context: read ?? looked,
             sent: { if read != nil { asking.letGo() } }, contextPrompts: [ReaderAsk.explain], letGoContext: read == nil ? nil : { asking.letGo() },
             focus: asking.keys) { t in foot(t) }
      .onAppear {
        PaperTools.shelf = shelf
        let url = noteURL
        chat.willAsk = { id in PaperChats.before[id] = .some(try? String(contentsOf: url, encoding: .utf8)) }
      }
  }

  private var looked: ChatContext? {
    return nil
  }

  private func place(_ s: ChatStep) -> (() -> Void)? {
    guard !s.failed else { return nil }
    if ["Edit", "MultiEdit", "Write"].contains(s.tool), s.what == Documents.note(key) { return { page = .note } }
    let tool = s.tool.components(separatedBy: "__").last ?? s.tool
    guard tool == "find_text", !s.detail.isEmpty else { return nil }
    let cites = PaperChats.cites(shelf, key), c = ChatCite(words: s.detail, quoted: true, paper: s.paper, page: 1)
    return { cites.open(c) }
  }

  @ViewBuilder private func foot(_ t: ChatTurn) -> some View {
    let note = Documents.note(key)
    if t.edited.contains(note) {
      HStack(spacing: 8) {
        Text(undone.contains(t.id) ? "Undone" : "Edited \(note)").font(.system(size: 11.5)).foregroundStyle(.secondary)
        Spacer(minLength: 0)
        if t.id == chat.turns.last?.id, !undone.contains(t.id), let was = PaperChats.before[t.id] {
          Button("Undo") {
            _ = shelf.saveNote(key, was ?? "")
            undone.insert(t.id)
          }
        }
        Button("Show Note") { page = .note }
      }
      .buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.small)
    }
  }
}
