//
//  OwnedSurfaceApproval.swift
//  Deepscape
//
//  The user's consent for a plugin app to own browser panes: shown before the app's first
//  pane, listing the hosts its manifest's content scripts run on — they run with the browsing
//  profile's sign-ins. A grant is stored in `PermissionStore`, keyed by the app's directory and
//  its host list, so an app that adds a host asks again. A refusal lasts until Deepscape quits,
//  so a developer who declined can retry after a relaunch rather than being locked out with no
//  way to undo it.
//

import SwiftUI

enum OwnedSurfaceApproval {
    /// Refusals this run, by approval key.
    private static var denied: Set<String> = []
    /// Requests waiting on a prompt already showing, by approval key, so a page opening several
    /// panes at once asks once.
    private static var pending: [String: [(Bool) -> Void]] = [:]

    /// Resolves whether `app` may own panes, prompting on `window` once if still undecided.
    /// Refuses without asking when there's no window to ask on.
    static func resolve(app: String, appDir: String, hosts: [String], window: NSWindow?,
                        completion: @escaping (Bool) -> Void) {
        let key = "app:\(appDir)|\(hosts.joined(separator: ","))"
        if PermissionStore.shared.status(origin: key, feature: .ownedSurfaces) == .granted {
            completion(true)
            return
        }
        if denied.contains(key) {
            completion(false)
            return
        }
        if pending[key] != nil {
            pending[key]?.append(completion)
            return
        }
        guard let window else {
            completion(false)
            return
        }
        pending[key] = [completion]
        let finish: (Bool) -> Void = { granted in
            if granted {
                PermissionStore.shared.set(.granted, origin: key, feature: .ownedSurfaces)
            } else {
                denied.insert(key)
            }
            for waiter in pending.removeValue(forKey: key) ?? [] { waiter(granted) }
        }
        SheetPresenter.present(on: window) { dismiss in
            MessageSheet(
                title: "Allow \u{201C}\(app)\u{201D} to control web pages?",
                message: "The app can open pages in the background and run its own scripts on these sites, signed in with your browsing profile.",
                detail: hosts.isEmpty ? nil : hosts.joined(separator: "\n"),
                confirmTitle: "Allow", cancelTitle: "Don\u{2019}t Allow",
                onConfirm: { _ in dismiss(); finish(true) },
                onCancel: { dismiss(); finish(false) }
            )
        }
    }
}
