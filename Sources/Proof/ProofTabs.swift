import SwiftUI

/// Proof's window's tabs in its header in the title's place (ProofFrame.swift, PageSheets): a tab a PDF named by its
/// file.
struct ProofTabs: View {
    @ObservedObject var model: SidebarModel

    var body: some View {
        FileTabs(ids: model.tabs, shown: model.pdf, height: Frame.button,
                 title: { $0.deletingPathExtension().lastPathComponent }, help: { $0.path },
                 show: { model.showTab($0) }, close: { model.closeTab($0) }, order: { model.tabs = $0 },
                 tearOff: { model.tearOff($0, $1) }, take: { model.takeTabs($0, $1) })
    }
}
