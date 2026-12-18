/* the mark is the conversation's, kept by capsule-agents in agents.json (a document's "unread") and read here whether
   or not the app is connected; an app's badge is made from it every time, never kept as a count of its own */
import AppKit
import Combine
import SwiftUI

@MainActor package final class ChatUnread: ObservableObject {
  package static let shared = ChatUnread()
  /* whose last reply is unseen */
  @Published package private(set) var docs: Set<String> = []
  private var watching: [NSObjectProtocol] = []
  private var switched: AnyCancellable?

  private init() {
    read()
    switched = ChatSwitch.shared.$on.dropFirst().sink { _ in MainActor.assumeIsolated { ChatUnread.shared.read() } }
    watching.append(DistributedNotificationCenter.default().addObserver(forName: AgentsSocket.unread, object: AgentsSocket.folder.path, queue: .main) { _ in
      MainActor.assumeIsolated { ChatUnread.shared.read() }
    })
    watching.append(NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
      MainActor.assumeIsolated { ChatUnread.shared.read() }
    })
  }

  package func has(_ doc: String) -> Bool { docs.contains(doc) }
  package func read() {
    let all = (try? Data(contentsOf: AgentsSocket.records)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: [String: Any]] } ?? [:]
    let now = !ChatSwitch.stored ? [] : Set(all.compactMap { $0.value["unread"] as? Bool == true ? $0.key : nil })
    if now != docs { docs = now }
  }
  package func seen(_ doc: String) {
    docs.remove(doc)
    AgentsClient.shared.seen(doc)
  }
  package static func badge(_ count: Int) {
    let label = count > 0 ? String(count) : nil
    if NSApp.dockTile.badgeLabel != label { NSApp.dockTile.badgeLabel = label }
    if ProcessInfo.processInfo.environment["CAPSULE_AGENTS_DEBUG"] != nil {   /* a trial's look at the count */
      FileHandle.standardError.write(Data("agents: badge \(label ?? "none")\n".utf8))
    }
  }
}

/* Settings › Chat's switch, each app's own; off, the app shows no chat and so starts no agent */
@MainActor package final class ChatSwitch: ObservableObject {
  package static let shared = ChatSwitch()
  package nonisolated static let key = "chatOn"
  package nonisolated static var stored: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
  @Published package private(set) var on = ChatSwitch.stored
  private var watching: NSObjectProtocol?
  private init() {
    watching = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { _ in
      MainActor.assumeIsolated { let s = ChatSwitch.shared; if s.on != ChatSwitch.stored { s.on = ChatSwitch.stored } }
    }
  }
}

/* an app's Settings › Chat: the switch, then the app's rows while it is on */
package struct ChatSwitchRows<Rows: View>: View {
  @AppStorage(ChatSwitch.key) private var on = true
  @ViewBuilder package let rows: Rows
  package var body: some View {
    Section { Toggle("Chat", isOn: $on) }
    if on { rows }
  }
  package init(@ViewBuilder rows: () -> Rows) { self.rows = rows() }
}
