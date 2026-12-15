/* the library's folder read off the main thread, one request after another in the order they came. A serial dispatch
   queue, not an actor: a file call that blocks holds its thread for as long as the disk takes (an iCloud file being
   fetched), which in an actor is one of the few threads Swift's tasks share, and an actor neither keeps the order calls
   were made in nor runs one to its end before the next */
import Foundation

public final class LibraryWorker: @unchecked Sendable {
  public let root: URL
  private let queue = DispatchQueue(label: "papers.library", qos: .userInitiated)
  /* its own copy of the library, touched on the queue only: what a write over many files is made against. It takes
     every read the worker makes, so it is as the files were last read here */
  private var files: Library?

  public init(root: URL) { self.root = root }

  /// The folders `change` names read as they are now, or every folder; `done` is called on the worker's queue.
  public func read(_ change: LibraryChange, known: Library.Known, done: @escaping @Sendable (Library.Read) -> Void) {
    let root = root
    queue.async { let r = Library.read(change, root: root, known: known); _ = self.files?.take(r, always: true); done(r) }
  }

  /// Records' changes and the library file written in their turn (`Library.write`); `done` is called on the worker's queue.
  public func write(_ edits: [Library.Edit], info: LibraryInfo?, stamp: Int, done: @escaping @Sendable (Library.Read, [String: Error]) -> Void) {
    let root = root
    queue.async { let (r, failed) = Library.write(edits, info: info, root: root, stamp: stamp); _ = self.files?.take(r, always: true); done(r, failed) }
  }

  /// The library as first read, to be the worker's own copy from now on. Given after anything sent before.
  public func adopt(_ library: Library) { queue.async { self.files = library } }

  /// A write over many files (the Trash, merging, a tag renamed, files attached) made against the worker's copy of the
  /// library: `keys`, the folders it acts on, read first, nil when it reads what it needs itself (`Library.load`). The
  /// folders and the library file it wrote are read back for the main thread, which asked when its stamp was `stamp`.
  public func perform<T>(_ keys: Set<String>?, stamp: Int, _ work: @escaping (Library) throws -> T,
                         done: @escaping (Result<T, Error>, Library.Read) -> Void) {
    let root = root
    queue.async {
      let library = self.files ?? { let l = Library(root: root); l.load(); return l }()
      self.files = library
      library.loadInfo()
      if let keys { library.load(keys: keys) }
      let result = Result { try work(library) }
      let r = Library.read(library.takeWritten(), root: root, known: Library.known(stamp: stamp))
      done(result, r)
    }
  }

  /// Returns once what was sent before has been done: for a write still made on the main thread, so the files are
  /// written in the order the edits were made.
  public func drain() { queue.sync {} }

  /// Other work on the library's files, in its turn.
  public func run(_ work: @escaping @Sendable () -> Void) { queue.async(execute: work) }
}
