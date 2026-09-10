//
//  BrowserAdBlockNotice.swift
//  Deepscape
//
//  The ad-block "reload to apply" notice for a browser tab. When the user toggles ad
//  blocking in Settings, `AdBlockManager` reconfigures each tab so its next navigation
//  reflects the change, but never reloads the live page. This strip tells the user the
//  current page still needs a reload, and offers a Reload button; the existing reload
//  (context menu / shortcut) dismisses it just the same, since any navigation commit
//  brings the page back in sync.
//
//  It's a thin, observable bridge (like `BrowserNavState`) around the surface's
//  `WebView.Coordinator`, wrapping the dumb, reusable `NoticePanel`.
//

import Combine
import SwiftUI

/// Sits below the URL bar in a browser tab and shows the ad-block reload notice while the
/// tab's loaded page is out of sync with the ad-block setting. Renders nothing otherwise,
/// so it takes no vertical space and doesn't push content down until there's a notice.
struct BrowserAdBlockNotice: View {
    var store: TabViewStore
    var surfaceID: UUID?
    var theme: ThemeContext

    @StateObject private var model = AdBlockNoticeModel()

    var body: some View {
        // A concrete container (not a `Group`) so the lifecycle modifiers always have a real
        // view to attach to — a `Group` whose content is conditionally empty drops `.onAppear`,
        // which would leave the model un-attached and the notice unable to ever appear. Empty
        // it collapses to zero height, so it takes no space until there's a notice.
        VStack(spacing: 0) {
            if model.isPending {
                NoticePanel(
                    icon: "exclamationmark.shield",
                    text: "Ad-block setting changed. Reload this page for it to take effect.",
                    buttonTitle: "Reload",
                    onButton: { model.reload() },
                    onClose: { model.dismiss() },
                    fg: theme.fg,
                    // Match the URL input field's font.
                    font: .system(size: 13, weight: .light)
                )
            }
        }
        .onAppear { model.attach(store: store, surfaceID: surfaceID) }
        .onChange(of: surfaceID) { _, _ in model.attach(store: store, surfaceID: surfaceID) }
    }
}

/// Observes a browser surface's coordinator and publishes whether the ad-block reload
/// notice should show. Mirrors `BrowserNavState`'s attach-with-retry, since the coordinator
/// is created a beat after the pane first renders.
final class AdBlockNoticeModel: ObservableObject {
    @Published var isPending = false

    private weak var coordinator: WebView.Coordinator?
    private var retriesLeft = 0

    /// (Re)attach to the surface's coordinator. Called on appear and when the surface
    /// identity changes; a no-op once bound to the same coordinator.
    func attach(store: TabViewStore, surfaceID: UUID?) {
        retriesLeft = 20
        tryAttach(store: store, surfaceID: surfaceID)
    }

    private func tryAttach(store: TabViewStore, surfaceID: UUID?) {
        guard let coordinator = store.coordinator(for: surfaceID) else {
            // No coordinator yet (web view created during this render pass, or the tab is
            // still on the start pane with no URL): retry briefly, then let it lapse.
            guard retriesLeft > 0 else { return }
            retriesLeft -= 1
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                self?.tryAttach(store: store, surfaceID: surfaceID)
            }
            return
        }
        retriesLeft = 0
        guard coordinator !== self.coordinator else { return }  // already bound
        self.coordinator = coordinator
        // Capture the coordinator weakly: the closure is stored *on* the coordinator, so a
        // strong capture would be a retain cycle.
        coordinator.onAdBlockNoticeChanged = { [weak self, weak coordinator] in
            self?.isPending = coordinator?.adBlockReloadPending ?? false
        }
        isPending = coordinator.adBlockReloadPending
    }

    func reload() { coordinator?.reload() }
    func dismiss() { coordinator?.dismissAdBlockNotice() }
}
