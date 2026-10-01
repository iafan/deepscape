//
//  LinkRouter.swift
//  Deepscape
//
//  Where a link the user activates inside Deepscape goes: a web link opens in a browser tab of
//  this instance, a link meant for another application is confirmed first and then handed to
//  the system. Shared by browser panes (`WebView`) and terminals (`TerminalContainer+Links`).
//
//  What counts as "ours" stays per pane: a browser keeps everything WebKit can load
//  (`WebView.Coordinator.isExternalAppScheme`), while a terminal opens only web links directly,
//  since its targets are whatever a program printed.
//

import AppKit
import SwiftUI

enum LinkRouter {
    /// Open a web link (`isWeb`) in a browser tab of this instance. Deepscape is a browser, so
    /// its own links stay in it — handing one to the system would send it to the default
    /// browser, which for a debug build beside a stable copy is the other build.
    static func openWeb(_ url: URL) {
        AppDelegate.shared.openInBrowser(url)
    }

    /// Ask whether to hand `url` to another application (`ExternalLinkSheet`) as a sheet on
    /// `window`, and give it to the system on confirmation. Without a window there's no place to
    /// ask, so the link is dropped rather than opened unconfirmed.
    static func confirmExternal(_ url: URL, on window: NSWindow?) {
        guard let window else { return }
        SheetPresenter.present(on: window) { dismiss in
            ExternalLinkSheet(
                url: url.absoluteString,
                onOpen: {
                    dismiss()
                    sessionLog("LinkRouter: opening external link in system handler")
                    NSWorkspace.shared.open(url)
                },
                onCancel: dismiss
            )
        }
    }

    /// Whether `scheme` is http or https, in any case.
    static func isWebScheme(_ scheme: String?) -> Bool {
        guard let scheme = scheme?.lowercased() else { return false }
        return scheme == "http" || scheme == "https"
    }

    /// Whether `url` has an http(s) scheme.
    static func isWebScheme(_ url: URL?) -> Bool {
        isWebScheme(url?.scheme)
    }

    /// Whether `url` is a web link that can open in a tab: http(s) with a host.
    static func isWeb(_ url: URL) -> Bool {
        isWebScheme(url) && url.host?.isEmpty == false
    }
}
