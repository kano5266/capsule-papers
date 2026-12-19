import AppKit
import SwiftUI
import Sparkle

/* ---------- Sparkle driving the window's update capsule and card (Updates.swift) ---------- SPUUpdater with a user
   driver of ours, so Sparkle opens no window of its own. The feed, its key and the first check's consent are the
   build's Info.plist's (SUFeedURL, SUPublicEDKey, SUEnableAutomaticChecks); Settings' "Check for updates automatically"
   is the checkForUpdates default, handed to the updater as it changes. */
@MainActor package final class SparkleUpdates: NSObject, SPUUserDriver {
  package static let shared = SparkleUpdates()
  private var updater: SPUUpdater?
  private let model = Updates.shared
  private let d = UserDefaults.standard
  /// the answer Sparkle waits for while the capsule shows
  private var reply: ((SPUUserUpdateChoice) -> Void)?
  private var cancellation: (() -> Void)?
  private var acknowledgement: (() -> Void)?
  private var byHand = false
  /// Install was chosen: the relaunch asked for once the download is checked and ready, if the card is still open
  private var installing = false
  private var expected: UInt64 = 0, received: UInt64 = 0
  /// the download's last step said, a hundredth of it, so the card is not drawn again for each packet
  private var said = -1

  /// `reveal` opens the sidebar of a window, false with none (Updates.reveal).
  package static func start(name: String, reveal: @escaping () -> Bool) {
    let u = shared, m = u.model
    m.name = name; m.reveal = reveal; m.choose = { u.choose($0) }
    u.d.register(defaults: ["checkForUpdates": true])
    let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: u, delegate: nil)
    do { try updater.start() } catch { NSLog("Updates: \(error.localizedDescription)"); return }
    u.updater = updater
    updater.automaticallyChecksForUpdates = u.d.bool(forKey: "checkForUpdates")
    NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { _ in
      MainActor.assumeIsolated {
        let on = u.d.bool(forKey: "checkForUpdates")
        if updater.automaticallyChecksForUpdates != on { updater.automaticallyChecksForUpdates = on }
      }
    }
  }

  /// The menu's Check for Updates…: every outcome is said, a skipped release too.
  package func checkByHand() {
    guard let updater else { return }
    if model.available != nil { model.show(); return }
    updater.checkForUpdates()
  }

  private func choose(_ c: Updates.Choice) {
    switch c {
    case .install:
      installing = true
      answer(.install)
    case .relaunch: answer(.install)
    case .skip: answer(.skip)
    case .later, .installOnQuit: answer(.dismiss)
    case .cancel: let c = cancellation; cancellation = nil; c?()
    case .acknowledge: let a = acknowledgement; acknowledgement = nil; a?()
    }
  }
  private func answer(_ c: SPUUserUpdateChoice) { let r = reply; reply = nil; r?(c) }
  private func stage(_ s: Updates.Stage) {
    guard model.stage != s else { return }
    withAnimation(GlassDrop.morph) { model.stage = s }
  }

   // ---------- SPUUserDriver ----------

  /// Not asked: SUEnableAutomaticChecks is in the build's Info.plist.
  package func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
    reply(SUUpdatePermissionResponse(automaticUpdateChecks: d.bool(forKey: "checkForUpdates"), sendSystemProfile: false))
  }

  package func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) { byHand = true }

  package func showUpdateFound(with appcastItem: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void) {
    self.reply = reply
    installing = false
    stage(.found)
    model.set(Updates.Release(version: appcastItem.displayVersionString, notes: Updates.notes(appcastItem.itemDescription ?? ""), page: appcastItem.infoURL))
    if state.userInitiated { model.show() }
  }

  package func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}
  package func showUpdateReleaseNotesFailedToDownloadWithError(_ error: any Error) {}

  package func showUpdateNotFoundWithError(_ error: any Error, acknowledgement: @escaping () -> Void) {
    if byHand { model.alert(String(localized: "\(model.name) is up to date"), String(localized: "\(model.mine) is the newest version.")) }
    byHand = false
    acknowledgement()
  }

  /// A failure of an install asked for is said in the card, opened for it; of a check by hand, in an alert; of a check
  /// on its own, nowhere.
  package func showUpdaterError(_ error: any Error, acknowledgement: @escaping () -> Void) {
    defer { byHand = false; installing = false }
    if installing, model.available != nil {
      self.acknowledgement = acknowledgement
      stage(.failed(error.localizedDescription))
      if !model.cardShown { model.show() }
      return
    }
    if byHand { model.alert(String(localized: "Couldn’t update \(model.name)"), error.localizedDescription) }
    acknowledgement()
  }

  package func showDownloadInitiated(cancellation: @escaping () -> Void) {
    self.cancellation = cancellation; expected = 0; received = 0; said = -1
    stage(.downloading(0, 0))
  }
  package func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {
    expected = expectedContentLength; received = 0; said = -1
    model.stage = .downloading(0, expected)
  }
  package func showDownloadDidReceiveData(ofLength length: UInt64) {
    received += length
    let step = expected > 0 ? Int(min(received, expected) * 100 / expected) : Int(received >> 18)
    guard step != said else { return }
    said = step
    model.stage = .downloading(received, expected)
  }
  package func showDownloadDidStartExtractingUpdate() { cancellation = nil; stage(.installing) }
  package func showExtractionReceivedProgress(_ progress: Double) {}

  /// With the card open the relaunch Install and Relaunch asked for comes now; with it closed it waits in the capsule.
  package func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
    if installing && model.cardShown { reply(.install) } else { self.reply = reply; stage(.ready) }
  }

  package func showInstallingUpdate(withApplicationTerminated applicationTerminated: Bool, retryTerminatingApplication: @escaping () -> Void) { stage(.installing) }

  package func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) { acknowledgement() }

  package func showUpdateInFocus() { model.show() }

  package func dismissUpdateInstallation() {
    reply = nil; cancellation = nil; acknowledgement = nil; byHand = false; installing = false
    model.setCard(false)
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { Updates.shared.set(nil); Updates.shared.stage = .found }
  }
}
