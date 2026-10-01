//
//  TerminalContainer+Links.swift
//  Deepscape
//
//  Opening links clicked in the terminal: OSC 8 hyperlinks, and URLs in the output.
//

import Cocoa

extension TerminalContainer {
    /// Open an OSC 8 hyperlink target. The target is producer-controlled terminal output —
    /// its visible text can differ from where it leads — so only web links open directly, in a
    /// browser tab. Anything else (mailto:, file://, an app's custom scheme) could hand control
    /// to another application, so it's confirmed first, as a browser pane does (`LinkRouter`).
    func openHyperlink(_ value: String) {
        // Require an explicit scheme so a relative or bare-path target can't be
        // reinterpreted as a local file by Launch Services.
        guard let url = URL(string: value), url.scheme != nil else { return }
        if LinkRouter.isWeb(url) {
            LinkRouter.openWeb(url)
        } else {
            LinkRouter.confirmExternal(url, on: window)
        }
    }

    /// Open a URL libghostty found in the output (not an OSC 8 hyperlink), returning whether
    /// it was handled. Web links open in a browser tab (`LinkRouter`); anything else — a file
    /// path, another scheme — is left to libghostty's own `open` fallback.
    func openDetectedLink(_ value: String) -> Bool {
        guard let url = URL(string: value), LinkRouter.isWeb(url) else { return false }
        DispatchQueue.main.async { LinkRouter.openWeb(url) }
        return true
    }
}
