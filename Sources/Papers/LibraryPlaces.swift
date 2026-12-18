/* where a library is found on a Mac: the app's and the papers command's (Command/), not Core's: Core is the iPad's too */
import Foundation
import PapersCore

extension Library {
  /* the person's own, the sandbox's container's being the app's home in a sandboxed Papers */
  static var home: URL { URL(fileURLWithPath: String(cString: getpwuid(getuid()).pointee.pw_dir), isDirectory: true) }
  /* iCloud Drive's folder, nil when iCloud Drive is off */
  static var iCloudDrive: URL? {
    let u = home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")
    return FileManager.default.fileExists(atPath: u.path) ? u : nil
  }
  /* Capsule is the working directory the desk and Capsule Note share; on this Mac beside Documents, never in it, as the
     system asks before an app reads Documents; never hidden, as the files are the library */
  static var inICloud: URL? { iCloudDrive?.appendingPathComponent("Capsule/papers") }
  static var onThisMac: URL { home.appendingPathComponent("Capsule/papers") }
  /* the Mac App Store's Papers', in iCloud Drive's Capsule folder that is every Capsule app's container: read by the
     papers command, which is not sandboxed */
  static var inCapsuleContainer: URL { home.appendingPathComponent("Library/Mobile Documents/iCloud~com~jialima~capsule/Documents/papers") }
  static var found: URL? {
    [inICloud, onThisMac, inCapsuleContainer].compactMap { $0 }.first {
      var dir: ObjCBool = false
      return FileManager.default.fileExists(atPath: $0.path, isDirectory: &dir) && dir.boolValue
    }
  }
  /* the papers folder of a library chosen; a Papers library chosen itself is kept */
  static func papers(in library: URL) -> URL { isLibrary(library) ? library : library.appendingPathComponent("papers") }
}
