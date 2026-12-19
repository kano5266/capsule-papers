/* Cited in: the notes beside the library that cite its papers (PapersCore's CitedIn). At launch the cache is read and
   the notes checked by their dates on a queue of their own, and the result taken whole; after, each note the folder's
   watcher names is read on the queue and put in here alone. The cache is written on the queue after the launch's check
   and a few seconds after a change; a note changed after the last write is found by its date at the next launch. */
import AppKit
import PapersCore

@MainActor @Observable final class NotesCiting {
  private(set) var index = CitedIn()
  @ObservationIgnored let folder: URL
  @ObservationIgnored private let cache: URL?
  @ObservationIgnored private let queue = DispatchQueue(label: "papers.notes-citing", qos: .utility)
  @ObservationIgnored private var events: Events?
  @ObservationIgnored private var unsaved = false
  @ObservationIgnored private var started = false

  init(library root: URL, cache: URL?) {
    folder = NoteCites.folder(beside: root)
    self.cache = cache
  }

  func citing(_ key: String) -> [(note: CitingNote, sentence: String)] { index.citing(key) }

  func start() {
    guard !started, FileManager.default.fileExists(atPath: folder.path) else { return }
    started = true
    watch()
    let folder = folder, cache = cache
    queue.async { [weak self] in
      var c = cache.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(CitedIn.self, from: $0) } ?? CitedIn()
      if !c.reconcile(folder).isEmpty { Self.write(c, to: cache) }
      DispatchQueue.main.async { self?.index = c }
    }
  }

  private nonisolated static func write(_ c: CitedIn, to cache: URL?) {
    guard let cache, let data = try? JSONEncoder().encode(c) else { return }
    try? FileManager.default.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? data.write(to: cache, options: .atomic)
  }

  /* a burst of saves written once, from a copy taken when the wait ends */
  private func save() {
    guard !unsaved else { return }
    unsaved = true
    DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
      guard let self else { return }
      self.unsaved = false
      let c = self.index, cache = self.cache
      self.queue.async { Self.write(c, to: cache) }
    }
  }

  /* the notes a change names, read on the queue: behind the launch's check, so its result is taken first */
  private func changed(_ files: Set<String>) {
    let folder = folder
    queue.async { [weak self] in
      let read = files.map { ($0, CitedIn.read($0, in: folder)) }
      DispatchQueue.main.async {
        guard let self else { return }
        var changed = false
        for (f, n) in read where self.index.notes[f] != n { self.index.put(f, n); changed = true }
        if changed { self.save() }
      }
    }
  }

  private func watch() {
    let root = folder.standardizedFileURL.path
    let real = realpath(root, nil).map { p in defer { free(p) }; return String(cString: p) } ?? root
    final class Box { weak var owner: NotesCiting?; let roots: [String]; init(_ o: NotesCiting, _ r: [String]) { owner = o; roots = r } }
    let box = Unmanaged.passRetained(Box(self, Array(Set([root, real]))))
    var ctx = FSEventStreamContext(version: 0, info: box.toOpaque(), retain: nil, release: { Unmanaged<Box>.fromOpaque($0!).release() }, copyDescription: nil)
    let callback: FSEventStreamCallback = { _, info, n, paths, _, _ in
      guard let info else { return }
      let box = Unmanaged<Box>.fromOpaque(info).takeUnretainedValue()
      let all = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as? [String] ?? []
      var files: Set<String> = []
      for p in all.prefix(n) {
        let path = (p as NSString).standardizingPath
        guard let r = box.roots.first(where: { path.hasPrefix($0 + "/") }) else { continue }
        let f = String(path.dropFirst(r.count + 1))
        if f.hasSuffix(".md"), NoteCites.places.contains((f as NSString).deletingLastPathComponent) { files.insert(f) }
      }
      guard !files.isEmpty else { return }
      MainActor.assumeIsolated { box.owner?.changed(files) }
    }
    events = FSEventStreamCreate(nil, callback, &ctx, [root] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.3,
                                 FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes)).map(Events.init)
  }

  /* the stream stopped with the library it watches for */
  private final class Events {
    let stream: FSEventStreamRef
    init(_ s: FSEventStreamRef) { stream = s; FSEventStreamSetDispatchQueue(s, .main); FSEventStreamStart(s) }
    deinit { FSEventStreamStop(stream); FSEventStreamInvalidate(stream); FSEventStreamRelease(stream) }
  }
}
