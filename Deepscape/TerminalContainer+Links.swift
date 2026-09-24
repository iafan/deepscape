//
//  TerminalContainer+Links.swift
//  Deepscape
//
//  Opening OSC 8 hyperlinks clicked in the terminal.
//

import Cocoa
import SwiftUI

extension TerminalContainer {
    /// Open an OSC 8 hyperlink target. The target is producer-controlled terminal output —
    /// its visible text can differ from where it leads — so only web links open directly.
    /// Anything else (mailto:, file://, an app's custom scheme) could hand control to another
    /// application, so it asks first with the same `ExternalLinkSheet` a browser tab shows
    /// (mirrors `WebView`'s `presentExternalLinkPrompt`).
    func openHyperlink(_ value: String) {
        // Require an explicit scheme so a relative or bare-path target can't be
        // reinterpreted as a local file by Launch Services.
        guard let url = URL(string: value), let scheme = url.scheme?.lowercased() else { return }

        if ["http", "https"].contains(scheme), url.host?.isEmpty == false {
            NSWorkspace.shared.open(url)
            return
        }

        // No window means no place to ask, so the link is dropped rather than handed to
        // another app unconfirmed.
        guard let window else { return }
        SheetPresenter.present(on: window) { dismiss in
            ExternalLinkSheet(
                url: value,
                onOpen: {
                    dismiss()
                    NSWorkspace.shared.open(url)
                },
                onCancel: dismiss
            )
        }
    }
}
