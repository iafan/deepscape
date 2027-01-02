//
//  LayoutSyncNotice.swift
//  Deepscape
//
//  The strip across the top of a tab kept in a file (`LayoutSync`) while its latest layout isn't
//  there, with the ways to settle it.
//

import SwiftUI

/// Renders nothing while there's no problem, like `BrowserAdBlockNotice`.
struct LayoutSyncNotice: View {
    let file: String?
    let fg: Color
    let onSaveElsewhere: () -> Void

    @ObservedObject private var sync = LayoutSync.shared

    var body: some View {
        VStack(spacing: 0) {
            if let file, let problem = sync.visibleProblem(of: file) {
                let name = (file as NSString).lastPathComponent
                switch problem {
                case .unwritable(let reason):
                    NoticePanel(icon: "exclamationmark.triangle",
                                text: "Can’t save this tab’s layout to \(name): \(reason).",
                                buttonTitle: "Save Elsewhere\u{2026}", onButton: onSaveElsewhere,
                                onClose: { sync.hideProblem(of: file) }, fg: fg)
                case .changedOutside:
                    NoticePanel(icon: "exclamationmark.triangle",
                                text: "\(name) was changed outside Deepscape. Syncing is paused.",
                                buttonTitle: "Load File",
                                onButton: { WindowController.reloadSyncedTab(from: file) },
                                secondButtonTitle: "Overwrite", onSecondButton: { sync.overwrite(file) },
                                onClose: { sync.hideProblem(of: file) }, fg: fg)
                }
            }
        }
    }
}
