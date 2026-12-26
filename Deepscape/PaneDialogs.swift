//
//  PaneDialogs.swift
//  Deepscape
//
//  The dialogs over one browser pane: a page's own (window.alert / confirm / prompt) and the app's
//  questions about the tab. They show one at a time, in the order they came, because each holds an
//  answer someone waits for: replacing one on screen would leave its page or program hanging.
//
//  Owned by the tab's `WebHostView`, which outlives its page, so a question can also show over a tab
//  whose page isn't loaded. A page with no host yet (a probed link) keeps its own.
//

import AppKit
import SwiftUI

final class PaneDialogs {
    struct Dialog {
        let id: UUID
        let sheet: MessageSheet
        /// Set for a page's own dialog, which ends with the page: settles it unanswered.
        var onPageClosed: (() -> Void)?
    }

    private weak var host: NSView?
    private let overlay: PaneBlockingOverlay
    /// The first one is on screen, or will be once the tab is.
    private var dialogs: [Dialog] = []

    init(host: NSView) {
        self.host = host
        overlay = PaneBlockingOverlay(host: host)
    }

    func show(_ dialog: Dialog) {
        dialogs.append(dialog)
        sessionLog("PaneDialogs: “\(dialog.sheet.title)” added, \(dialogs.count - 1) ahead of it")
        if dialogs.count == 1 { presentFirst() }
    }

    /// Takes a dialog away, answered or withdrawn, and shows the next.
    func remove(_ id: UUID) {
        guard let index = dialogs.firstIndex(where: { $0.id == id }) else { return }
        let dialog = dialogs.remove(at: index)
        sessionLog("PaneDialogs: “\(dialog.sheet.title)” removed, \(dialogs.count) left")
        guard index == 0 else { return }
        if dialogs.isEmpty { overlay.dismiss() } else { presentFirst() }
    }

    /// Ends the page's own dialogs, leaving questions about the tab.
    func pageClosed() {
        for dialog in dialogs {
            guard let onPageClosed = dialog.onPageClosed else { continue }
            remove(dialog.id)
            onPageClosed()
        }
    }

    /// How long the current dialog has been on screen: a click aimed at what it covered comes
    /// right after it appears.
    var timeOnScreen: TimeInterval { overlay.shownAt.map { Date().timeIntervalSince($0) } ?? 0 }

    /// Keeps the dialog over the pane. The host calls it from `layout` and `viewDidMoveToWindow`.
    func sync() { overlay.sync() }

    private func presentFirst() {
        guard let host, let sheet = dialogs.first?.sheet else { return }
        // Matches `RoundedPaneClip` in PaneTreeView.
        let radius = AppSettings.shared.roundedPaneCorners.boolValue ? PaneView.paneCornerRadius : 0
        overlay.present(cornerRadii: RectangleCornerRadii(topLeading: radius, bottomLeading: radius,
                                                          bottomTrailing: radius, topTrailing: radius),
                        layout: { overlay, card in
                            // Centered horizontally, a constant gap below the pane's top.
                            CGPoint(x: (overlay.width - card.width) / 2, y: 40)
                        },
                        animation: sheetPaneOverlayAnimation) {
            PaneDialogCard(theme: ThemeContext(scheme: host.effectiveAppearance.colorScheme)) { sheet }
        }
    }

    deinit { pageClosed() }
}
