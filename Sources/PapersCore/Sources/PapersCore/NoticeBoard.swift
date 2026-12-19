/* what a window says of the library's work in its one capsule: the work under way, a success that fades, a failure kept
   until it is dismissed or new work starts, a second failure added to the first, never in its place. The rules alone;
   the words, the timing and the look are the app's */
public struct NoticeBoard: Equatable, Sendable {
  public enum Work: Equatable, Sendable { case adding, findingPDFs, copying, saving }
  public struct Running: Equatable, Sendable, Identifiable {
    public let id: Int
    public let work: Work
    public var done = 0, total = 0
    /// A save's step (Saving.Step's key), the service it asks, and the paper's title once the page is read.
    public var step: String? = nil, service: String? = nil, title: String? = nil
  }
  /// A thing given and what came of it.
  public struct Line: Equatable, Sendable {
    public var text: String
    public var ok: Bool
    public init(_ text: String, ok: Bool) { self.text = text; self.ok = ok }
  }
  public struct Failure: Equatable, Sendable {
    /// `said`: a statement of the library's work that went wrong, its words given.
    public enum Kind: Equatable, Sendable { case notFound, notSaved, nothingOnPage, noPDF, said(String) }
    public var kind: Kind
    public var missed: Int
    /// How many the work was given, while the failure is one work's alone.
    public var of: Int?
    /// Failures of more than one kind added together.
    public var mixed = false
    /// Every failure added was one of adding's.
    public var adding: Bool
    /// Its fix is in Settings.
    public var settings: Bool
    public var lines: [Line]
    /// What was given and not found, to be corrected and given again.
    public var retry: [String]
    public init(_ kind: Kind, missed: Int = 1, of: Int? = 1, lines: [Line] = [], retry: [String] = [], settings: Bool = false) {
      self.kind = kind; self.missed = missed; self.of = of; self.lines = lines; self.retry = retry; self.settings = settings
      adding = [.notFound, .notSaved, .nothingOnPage].contains(kind)
    }
    /// A work's lines as a failure when any failed, every line kept; nil when none did.
    public static func from(_ lines: [Line], retry: [String]) -> Failure? {
      let missed = lines.filter { !$0.ok }.count
      return missed == 0 ? nil : Failure(.notFound, missed: missed, of: lines.count, lines: lines, retry: retry)
    }
    mutating func add(_ f: Failure) {
      mixed = mixed || f.mixed || f.kind != kind
      adding = adding && f.adding
      settings = settings || f.settings
      missed += f.missed; of = nil
      lines += f.lines; retry += f.retry.filter { !retry.contains($0) }
    }
  }
  public struct Success: Equatable, Sendable {
    public let id: Int
    public let text: String
  }
  public enum Shown: Equatable, Sendable { case nothing, working(Running), failure(Failure), success(Success) }

  public private(set) var running: [Running] = []
  public private(set) var success: Success?
  public private(set) var failure: Failure?
  private var serial = 0
  public init() {}

  /// The newest work while any runs, else a failure kept, else a success.
  public var shown: Shown {
    if let r = running.last { return .working(r) }
    if let failure { return .failure(failure) }
    if let success { return .success(success) }
    return .nothing
  }

  /// New work: what the last work came to is put away, a failure too.
  public mutating func begin(_ work: Work, total: Int = 0) -> Int {
    serial += 1
    running.append(Running(id: serial, work: work, total: total))
    success = nil; failure = nil
    return serial
  }
  public mutating func update(_ id: Int, _ change: (inout Running) -> Void) {
    guard let i = running.firstIndex(where: { $0.id == id }) else { return }
    change(&running[i])
  }
  /// The work ended with a success, a failure, or neither (stopped with nothing come of it). Returns the success's id,
  /// for its fading.
  @discardableResult public mutating func end(_ id: Int, said: String? = nil, failed: Failure? = nil) -> Int? {
    running.removeAll { $0.id == id }
    if let failed { fail(failed) }
    return said.map { say($0) }
  }
  /// A success said while a failure is kept is not kept: it would show once the failure is dismissed, out of its time.
  @discardableResult public mutating func say(_ text: String) -> Int {
    serial += 1
    success = failure == nil ? Success(id: serial, text: text) : nil
    return serial
  }
  public mutating func fail(_ f: Failure) {
    if failure == nil { failure = f } else { failure!.add(f) }
  }
  /// The success gone, unless a newer one took its place.
  public mutating func fade(_ id: Int) { if success?.id == id { success = nil } }
  public mutating func dismiss() { failure = nil }
}
