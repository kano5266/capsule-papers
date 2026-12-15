/// What moved in a library: the papers' folders, its file, its people. Made by the library from its own writes and by
/// the folder's watcher from the system's events, and handed to everything made of the library, so each redoes only its
/// part.
public struct LibraryChange: Equatable, Sendable {
  public var keys: Set<String>
  public var info: Bool
  public var people: Bool
  /// Read the folder whole: the first read, or the system's events lost.
  public var everything: Bool

  public init(keys: Set<String> = [], info: Bool = false, people: Bool = false, everything: Bool = false) {
    self.keys = keys; self.info = info; self.people = people; self.everything = everything
  }
  public static let all = LibraryChange(everything: true)
  public var isEmpty: Bool { keys.isEmpty && !info && !people && !everything }
  public mutating func formUnion(_ o: LibraryChange) {
    keys.formUnion(o.keys); info = info || o.info; people = people || o.people; everything = everything || o.everything
  }
}
