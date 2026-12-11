/* the tags an app knows: a list kept in the app's own file beside its colours and pins, with whatever its files carry.
   A tag joins the list the first time a file is seen carrying it, so it stays, at a count of 0, when its last file
   drops it; only Delete Tag takes it off. Each tag is listed with its parents, as Papers' library.json keeps them.
   Foundation alone, as TagName */
import Foundation

public nonisolated enum TagList {
  /* what the sidebar shows, a nested tag after its parent */
  public static func shown(_ list: [String], carried: some Sequence<String>) -> [String] {
    Set(list.flatMap(TagName.paths)).union(carried.flatMap(TagName.paths)).sorted(by: TagName.order)
  }
  /* the list with every tag the files carry; nil when it held them all, so nothing need be written */
  public static func joined(_ list: [String], carried: some Sequence<String>) -> [String]? {
    let have = Set(list), new = Set(carried.flatMap(TagName.paths)).subtracting(have)
    return new.isEmpty ? nil : have.union(new).sorted(by: TagName.order)
  }
  /* New Tag: nil for an empty name, or one listed already */
  public static func adding(_ name: String, to list: [String]) -> [String]? {
    name.isEmpty ? nil : joined(list, carried: [name])
  }
  /* the tags nested in it move with it */
  public static func renaming(_ old: String, to new: String, in list: [String]) -> [String] {
    Set(list.map { TagName.moved($0, from: old, to: new) ?? $0 }.flatMap(TagName.paths)).sorted(by: TagName.order)
  }
  /* the tags nested in it go with it */
  public static func removing(_ tag: String, from list: [String]) -> [String] {
    list.filter { !TagName.within($0, tag) }
  }
}
