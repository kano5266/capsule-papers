/* the window's capsule for the library's work, in both tabs: the work under way, what it came to, a failure kept with
   what came of each thing behind Show and its fix; and over it, papers newly found retracted. NoticeBoard (PapersCore)
   holds the rules; this is their state for a window, their words and their timing, and the capsule drawn at the foot of
   the main card (Window.swift) */
import AppKit
import SwiftUI
import PapersCore

@MainActor @Observable final class Notices {
  private(set) var board = NoticeBoard()
  /// The failure's Show card open.
  var showing = false
  /* what ✕ on a work stops, and a save from Safari's own number for its work */
  @ObservationIgnored private var stops: [Int: () -> Void] = [:]
  @ObservationIgnored private var saves: [Int: Int] = [:]
  static let fades: Duration = .seconds(3)

  func begin(_ work: NoticeBoard.Work, total: Int = 0, stop: (() -> Void)? = nil) -> Int {
    let id = board.begin(work, total: total)
    stops[id] = stop; showing = false
    return id
  }
  func progress(_ id: Int, done: Int, total: Int) { board.update(id) { $0.done = done; $0.total = total } }
  func end(_ id: Int, said: String? = nil, failed: NoticeBoard.Failure? = nil) {
    stops[id] = nil
    if let s = board.end(id, said: said, failed: failed) { fade(s) }
  }
  /// A success with no work shown before it (a file attached).
  func say(_ text: String) { fade(board.say(text)) }
  /// A failure with no work shown before it (a write, the Trash, a tag renamed).
  func fail(_ f: NoticeBoard.Failure) { board.fail(f) }
  /// A statement of what went wrong, with its reasons behind Show.
  func fail(_ said: String, _ lines: [String] = []) {
    board.fail(NoticeBoard.Failure(.said(said), missed: max(1, lines.count), lines: lines.map { .init($0, ok: false) }))
  }
  func dismiss() { board.dismiss(); showing = false }
  func stoppable(_ id: Int) -> Bool { stops[id] != nil }
  func stop(_ id: Int) { stops[id]?() }
  private func fade(_ id: Int) {
    Task { [weak self] in try? await Task.sleep(for: Self.fades); self?.board.fade(id) }
  }

  /* ---------- a save from Safari, as the inbox tells it (on main) ---------- */

  func saving(_ told: Inbox.Told) {
    switch told {
    case .began(let s): saves[s] = begin(.saving)
    case .step(let s, let step, let title):
      guard let id = saves[s] else { return }
      board.update(id) { $0.step = step.key; $0.service = step.service; if let title { $0.title = title } }
    case .ended(let s, let status, let title, let page, let error):
      guard let id = saves.removeValue(forKey: s) else { return }
      let from = page ?? String(localized: "the page")
      switch status {
      case "unchanged": end(id, said: Self.safariResult(status))
      case "new", "kept", "updated", "published":
        let word = Self.safariResult(status)
        end(id, said: title.map { String(localized: "saved.titled", defaultValue: "\(word) “\(Self.short($0))”", comment: "a save's result, then the paper's title") } ?? word)
      case "none":
        end(id, failed: NoticeBoard.Failure(.nothingOnPage, lines: [.init(String(localized: "Nothing found for \(from)"), ok: false)]))
      default:
        let why = error.map { String(localized: "\(from) could not be added: \($0)") } ?? String(localized: "safari.failed", defaultValue: "Couldn’t save.")
        end(id, failed: NoticeBoard.Failure(.notSaved, lines: [.init(why, ok: false)]))
      }
    }
  }

  /* ---------- the words ---------- */

  static func said(_ r: NoticeBoard.Running) -> String {
    let at = min(r.done + 1, r.total)
    switch r.work {
    case .adding, .copying: return r.total > 1 ? String(localized: "Adding… \(at) of \(r.total)") : String(localized: "Adding…")
    case .findingPDFs: return String(localized: "Finding PDFs… \(at) of \(r.total)")
    case .saving:
      let step = r.step.map { safariStep($0, service: r.service) }
      switch (r.title.map(short), step) {
      case (let t?, let s?): return String(localized: "Saving “\(t)” · \(s)", comment: "a save from Safari: the paper's title, then its step")
      case (let t?, nil): return String(localized: "Saving “\(t)”", comment: "a save from Safari: the paper's title")
      case (nil, let s?): return String(localized: "Saving from Safari · \(s)", comment: "then the save's step")
      case (nil, nil): return String(localized: "Saving from Safari")
      }
    }
  }
  static func said(_ f: NoticeBoard.Failure) -> String {
    if f.mixed { return f.adding ? inflected("Couldn’t add ^[\(f.missed) paper](inflect: true)") : inflected("^[\(f.missed) problem](inflect: true)") }
    switch (f.kind, f.of) {
    case (.said(let words), _): return words
    case (.notSaved, _?): return String(localized: "safari.failed", defaultValue: "Couldn’t save.")
    case (.nothingOnPage, _?): return String(localized: "safari.none", defaultValue: "No paper found on this page.")
    case (.notFound, 1?): return String(localized: "Couldn’t find this paper.")
    case (.notFound, let of?): return String(localized: "Couldn’t find \(f.missed) of \(of)")
    case (.notFound, nil): return inflected("Couldn’t find ^[\(f.missed) paper](inflect: true)")
    case (.noPDF, 1?): return String(localized: "No PDF was found")
    case (.noPDF, let of?): return String(localized: "No PDF found for \(f.missed) of \(of)")
    case (.noPDF, nil): return inflected("No PDF found for ^[\(f.missed) paper](inflect: true)")
    case (.notSaved, nil), (.nothingOnPage, nil): return inflected("Couldn’t add ^[\(f.missed) paper](inflect: true)")
    }
  }
  /* a title in the capsule's one line */
  static func short(_ title: String) -> String { title.count > 40 ? String(title.prefix(38)).trimmingCharacters(in: .whitespaces) + "…" : title }

  /* the words of Safari's button's popup (Retrieval/Extension/_locales), in the same three languages */
  static func safariStep(_ key: String, service: String?) -> String {
    switch key {
    case "readingPage": String(localized: "safari.stepReadingPage", defaultValue: "Reading the page…")
    case "askingSite": String(localized: "safari.stepAskingSite", defaultValue: "Asking the site…")
    case "downloadingPDF": String(localized: "safari.stepDownloadingPDF", defaultValue: "Downloading the PDF…")
    case "lookingUp": String(localized: "safari.stepLookingUp", defaultValue: "Looking it up…")
    case "readingPDFTitle": String(localized: "safari.stepReadingPDFTitle", defaultValue: "Reading the PDF for its title…")
    case "searchingTitles": String(localized: "safari.stepSearchingTitles", defaultValue: "Searching Crossref, arXiv and DBLP…")
    case "asking": String(localized: "safari.stepAsking", defaultValue: "Asking \(service ?? "")…")
    default: String(localized: "safari.stepSaving", defaultValue: "Saving…")
    }
  }
  static func safariResult(_ status: String) -> String {
    switch status {
    case "updated": String(localized: "safari.updated", defaultValue: "Updated")
    case "unchanged": String(localized: "safari.unchanged", defaultValue: "Already in Library")
    case "published": String(localized: "safari.published", defaultValue: "Updated to the published version")
    case "kept": String(localized: "safari.kept", defaultValue: "Added, no details found")
    default: String(localized: "safari.added", defaultValue: "Added")
    }
  }
}

/* the capsule at the foot of the window's main card, over the papers or the page; `raised` above the reader's own page
   capsule while that shows. Show grows its glass into the lines, which a click anywhere else or Esc shrinks back */
struct NoticeCapsule: View {
  @Environment(Shelf.self) private var shelf
  var raised = false
  let edit: ([String]) -> Void
  var body: some View {
    let notices = shelf.notices, line = line(notices)
    StatusCapsuleSlot(.notice, line: line, change: line?.kind == .working && !isSaving(notices) ? .roll : .crossFade, slow: MarkBar.slow,
                      card: AnyView(NoticeLines(lines: lines(notices))), open: notices.showing, dismiss: { notices.showing = false })
      .allowsHitTesting(line?.buttons.isEmpty == false)
      .padding(.bottom, Frame.statusFoot - StatusCapsuleHost.margin + (raised ? Frame.statusHeight + Frame.buttonGap : 0))
      .animation(.smooth(duration: 0.25), value: raised)
  }
  private func lines(_ n: Notices) -> [NoticeBoard.Line] { if case .failure(let f) = n.board.shown { f.lines } else { [] } }
  private func isSaving(_ n: Notices) -> Bool { if case .working(let r) = n.board.shown { r.work == .saving } else { false } }
  private func line(_ n: Notices) -> StatusLine? {
    switch n.board.shown {
    case .nothing: return nil
    case .working(let r):
      return StatusLine(text: Notices.said(r), kind: .working,
                        buttons: n.stoppable(r.id) ? [StatusButton(symbol: "xmark", help: "Stop") { n.stop(r.id) }] : [])
    case .success(let s): return StatusLine(text: s.text, kind: .notice, symbol: "checkmark.circle")
    case .failure(let f):
      var buttons: [StatusButton] = []
      if !f.retry.isEmpty { buttons.append(StatusButton(title: "Edit", help: "Correct what was not found and add it again") { edit(f.retry) }) }
      if f.settings { buttons.append(StatusButton(title: "Open Settings", help: "An email for Unpaywall, in Settings, may find more.") { SettingsWindow.show() }) }
      if !f.lines.isEmpty { buttons.append(StatusButton(title: "Show", help: "Show what came of each") { n.showing.toggle() }) }
      buttons.append(StatusButton(symbol: "xmark", help: "Close") { n.dismiss() })
      return StatusLine(text: Notices.said(f), kind: .warning, buttons: buttons)
    }
  }
}

/* papers newly found retracted, over the window's other capsules (`under` of them), until Show or ✕; red, the user's
   choice */
struct RetractionCapsule: View {
  @Environment(Shelf.self) private var shelf
  let under: Int
  var body: some View {
    let keys = shelf.newlyRetracted
    StatusCapsuleSlot(.notice, line: keys.isEmpty ? nil : StatusLine(
      text: inflected("^[\(keys.count) paper](inflect: true) newly retracted"), kind: .error, symbol: "exclamationmark.octagon.fill",
      buttons: [StatusButton(title: "Show", help: "Choose the papers newly retracted") {
                  shelf.newlyRetracted = []
                  if shelf.tabs.current != nil { shelf.tabs.show(nil) }
                  shelf.show(.papers(keys, in: .retracted))
                },
                StatusButton(symbol: "xmark", help: "Close") { shelf.newlyRetracted = [] }]))
      .allowsHitTesting(!keys.isEmpty)
      .padding(.bottom, Frame.statusFoot - StatusCapsuleHost.margin + CGFloat(under) * (Frame.statusHeight + Frame.buttonGap))
      .animation(.smooth(duration: 0.25), value: under)
  }
}

/* what came of each thing given, as the Add Papers card listed it; scrolled past `most` */
struct NoticeLines: View {
  let lines: [NoticeBoard.Line]
  private let most: CGFloat = 320
  @State private var height: CGFloat = 0
  var body: some View {
    let list = VStack(alignment: .leading, spacing: 4) {
      ForEach(lines.indices, id: \.self) { i in
        Label(lines[i].text, systemImage: lines[i].ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
          .font(.callout).foregroundStyle(lines[i].ok ? AnyShapeStyle(.primary) : AnyShapeStyle(.orange))
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .padding(EdgeInsets(top: 8, leading: 10, bottom: 8, trailing: 10))
    .frame(width: 380, alignment: .leading)
    ScrollView { list.onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { height = $0 } }
      .scrollBounceBehavior(.basedOnSize)
      .frame(height: min(height, most))
    .background(Color(nsColor: .textBackgroundColor))
    .clipShape(FloatingCard<EmptyView>.inner)
  }
}

/* the reader's page capsule shown or not, for the work capsule to rise above it */
struct PageCapsuleShown<Content: View>: View {
  @ObservedObject var model: StatusCapsuleModel
  @ViewBuilder let content: (Bool) -> Content
  var body: some View { content(model.on) }
}
