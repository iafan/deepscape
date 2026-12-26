//
//  SurfaceRegistry+NamedTargets.swift
//  Deepscape
//
//  Routes a named-target open (see `NamedTarget`, `NamedTargetBridge`) across windows: the
//  target pane may live in any window, since panes move freely, so the lookup spans them all —
//  the opener's window first, so if two panes ever share a name (a config opened twice), the
//  one beside the opener wins.
//

import Foundation

extension SurfaceRegistry {

    /// Load `url` into the pane named `name` in the opener's scope — navigating it when it
    /// exists, else creating it per `features`. Dropped if no window hosts the opener.
    func openInTarget(fromSurface openerID: UUID, url: URL, name: String, features: TargetFeatures) {
        guard let content = TargetContent(url: url) else { return }
        guard let openerHost = hostController(forSurface: openerID),
              let scope = openerHost.targetScope(forOpener: openerID) else {
            sessionLog("SurfaceRegistry: target \"\(name)\" open from \(openerID.uuidString.prefix(4)) dropped — no host window")
            return
        }
        let target = NamedTarget(scope: scope, name: name)
        let background = opensBehind(openerID, in: openerHost)
        if let (host, surfaceID) = targetSurface(target, preferring: openerHost) {
            sessionLog("SurfaceRegistry: target \"\(name)\" → existing \(surfaceID.uuidString.prefix(4))")
            host.loadTarget(surfaceID, content: content, focus: features.focus, background: background)
            return
        }
        // Beside the `of` pane when it exists (in whichever window it's in), else the opener.
        let (anchorHost, anchorID) = features.of
            .flatMap { targetSurface(NamedTarget(scope: scope, name: $0), preferring: openerHost) }
            ?? (openerHost, openerID)
        let profileKind = openerHost.allTabs.first { $0.surfaceID == openerID }?.surface?.profileKind ?? .default
        sessionLog("SurfaceRegistry: target \"\(name)\" → new pane, \(features.placement)")
        anchorHost.createTarget(target, content: content, features: features,
                                beside: anchorID, profileKind: profileKind, background: background)
    }

    /// The window and surface of the pane named `target`, searching `host` first.
    private func targetSurface(_ target: NamedTarget, preferring host: WindowController) -> (WindowController, UUID)? {
        let others = WindowController.allControllers.filter { $0 !== host }
        for controller in [host] + others {
            if let surfaceID = controller.surfaceID(forTarget: target) { return (controller, surfaceID) }
        }
        return nil
    }
}
