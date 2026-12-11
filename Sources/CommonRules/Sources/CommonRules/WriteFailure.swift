/* one wording for every app's failed write */
import Foundation

/* url nil: the words name no file, for a message that names the notes itself */
public func writeFailure(_ e: Error, _ url: URL?) -> String {
  let ns = e as NSError, file = url?.lastPathComponent ?? ""
  if ns.domain == NSCocoaErrorDomain {
    switch ns.code {
    case NSFileWriteNoPermissionError: return url == nil ? String(localized: "no permission") : String(localized: "no permission to write “\(file)”")
    case NSFileWriteOutOfSpaceError: return String(localized: "the disk is full")
    case NSFileWriteVolumeReadOnlyError: return String(localized: "the disk is read-only")
    case NSFileNoSuchFileError, NSFileWriteInvalidFileNameError, NSFileReadNoSuchFileError: return url == nil ? String(localized: "not found") : String(localized: "“\(file)” could not be found")
    case NSFileReadNoPermissionError: return url == nil ? String(localized: "no permission to read") : String(localized: "no permission to read “\(file)”")
    default: break
    }
  }
  var s = ns.localizedDescription
  if s.hasSuffix(".") { s.removeLast() }
  return s.prefix(1).lowercased() + s.dropFirst()
}
