/* Safari asks a web extension for a principal class; the button speaks to Papers over the loopback (Inbox.swift) */
import SafariServices

final class Handler: NSObject, NSExtensionRequestHandling {
  func beginRequest(with context: NSExtensionContext) { context.completeRequest(returningItems: nil) }
}
