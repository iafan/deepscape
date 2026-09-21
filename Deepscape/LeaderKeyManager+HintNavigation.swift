//
//  LeaderKeyManager+HintNavigation.swift
//  Deepscape
//
//  Keyboard hint navigation (leader `n`): the active browser tab paints letter
//  labels on its clickable targets, and the letters typed next (leader key still held) are
//  forwarded to the page until a label is uniquely matched and its target clicked. The
//  DOM/overlay side lives in the injected `window.__dsHints` script (see HintNavigation).
//
//  This is a plain `keyboard.json` layer — nothing here special-cases the leader event loop.
//  `n` (`hint.enter`) switches into the modal `hint` layer, which forwards every letter to the
//  page via a capture handler (`hint.key`), maps Backspace to `hint.back`, and removes the
//  overlay on teardown via its `cancel` (`hint.exit`). Esc and releasing the leader key end the
//  session — and with it the layer — exactly as for any other layer. Mirrors the other
//  `LeaderKeyManager+<Feature>` extensions, each owning its own commands and logic.
//

import WebKit

extension LeaderKeyManager {
    func registerHintNavigationCommands() {
        // `n` on the leader layer: paint the hints, then switch into the modal `hint` layer so
        // the letters typed next are captured. A non-browser surface or a page with no targets
        // is a no-op (the layer is popped straight back off).
        registerCommand("hint.enter") { [weak self] controller in
            guard let self,
                  AppSettings.shared.keyboardHintNavigation.boolValue,
                  let webView = self.activeBrowserWebView(in: controller) else { return }
            self.pushPersistentLayer(HintNavigation.layerName)
            self.eval(webView, "window.__dsHints ? window.__dsHints.enter(\(self.overlayOptsJSON(for: webView))) : 0") { [weak self] result in
                guard let self else { return }
                let count = (result as? NSNumber)?.intValue ?? 0
                if count <= 0 {
                    self.popTopLayer()   // nothing to hint — drop the layer, stay in leader mode
                    sessionLog("LeaderKeyManager: hint navigation — no targets")
                } else {
                    sessionLog("LeaderKeyManager: hint navigation — \(count) target(s)")
                }
            }
        }

        // Backspace inside the hint layer: delete the last typed letter.
        registerCommand("hint.back") { [weak self] controller in
            guard let self, let webView = self.activeBrowserWebView(in: controller) else { return }
            self.eval(webView, "window.__dsHints && window.__dsHints.back()")
        }

        // The hint layer's `cancel`: remove the overlay when the session ends (Esc, leader key
        // released). `__dsHints.exit()` is idempotent, so it's safe if the page already tore the
        // overlay down (e.g. right after a click).
        registerCommand("hint.exit") { [weak self] controller in
            guard let self, let webView = self.activeBrowserWebView(in: controller) else { return }
            self.eval(webView, "window.__dsHints && window.__dsHints.exit()")
        }

        // The hint layer's modal capture: every key the layer doesn't otherwise bind. A letter
        // is forwarded to the page; anything else is ignored (swallowed, keeping the layer modal).
        registerCapture("hint.key") { [weak self] controller, key in
            guard let self,
                  case let .code(code) = key,
                  let letter = Self.letter(forKeyCode: code),
                  let webView = self.activeBrowserWebView(in: controller) else { return }
            self.eval(webView, "window.__dsHints ? window.__dsHints.key('\(letter)') : 'dismiss'") { [weak self] result in
                if (result as? String) == "activated" {
                    // The page clicked a target and removed its overlay; the gesture is done —
                    // pop the hint layer back to the leader base. Leader mode itself ends on its
                    // own terms (leader key released / Esc), like every other layer.
                    self?.popTopLayer()
                }
            }
        }
    }

    // MARK: - Helpers

    /// The `WKWebView` of the controller's active tab, if it's a browser surface.
    private func activeBrowserWebView(in controller: WindowController) -> WKWebView? {
        guard let surfaceID = controller.selectedSurfaceID else { return nil }
        return SurfaceRegistry.shared.browserWebView(for: surfaceID)
    }

    /// Evaluate a `__dsHints` call in the isolated hint world. The completion (main thread) gets
    /// the call's return value, or nil on error.
    private func eval(_ webView: WKWebView, _ js: String, completion: ((Any?) -> Void)? = nil) {
        webView.evaluateJavaScript(js, in: nil, in: HintNavigation.world) { result in
            switch result {
            case .success(let value): completion?(value)
            case .failure: completion?(nil)
            }
        }
    }

    /// The overlay's badge style as a JS object literal for `enter`: the tab's find-match
    /// background/foreground (the same highlight the in-page find uses, so a hint reads as a
    /// marked target), the regular UI font, and a size 0.75× the body size. Colors resolve at the
    /// web view's scheme — `TabContentContainerView` keeps `webView.appearance` in sync with the
    /// tab's content theme, so the hints match whatever light/dark the page is themed as
    /// (window/tab overrides included), not just the global one. JSON-encoded so the font stack's
    /// quotes can't break the embedding.
    private func overlayOptsJSON(for webView: WKWebView) -> String {
        let dark = webView.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let suffix = dark ? "dark" : "light"
        let store = SettingsStore.shared
        let baseSize = store.integer(forKey: "typography.fontSizeRegular")
        let opts: [String: Any] = [
            "bg": cssHex(store.string(forKey: "colors.matchBg.\(suffix)")),
            "fg": cssHex(store.string(forKey: "colors.matchFg.\(suffix)")),
            "font": store.string(forKey: "typography.fontRegular"),
            "fontSize": max(1, Int((Double(baseSize) * 0.75).rounded())),
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: opts),
              let json = String(data: data, encoding: .utf8) else { return "{}" }
        return json
    }

    /// Reduce a stored color to a bare `#`+hex CSS literal, dropping anything else so the value
    /// can't break out of the JS string it's embedded in. Falls back to a visible color if the
    /// setting is empty or non-hex.
    private func cssHex(_ raw: String) -> String {
        let hex = raw.filter { $0.isHexDigit }
        return hex.count >= 3 ? "#" + hex : "#888888"
    }

    /// The lowercase letter a physical key types, for the hint alphabet. Derived from the
    /// keymap's own name→keycode table (`KeySpec.keyNameToCode`) so there are no keycode
    /// literals here — position-based, matching how every other leader binding resolves.
    private static let letterByKeyCode: [UInt16: String] = {
        var map: [UInt16: String] = [:]
        for (name, code) in KeySpec.keyNameToCode where name.count == 1 {
            if let scalar = name.unicodeScalars.first, ("a"..."z").contains(Character(scalar)) {
                map[UInt16(code)] = name
            }
        }
        return map
    }()

    private static func letter(forKeyCode code: UInt16) -> String? { letterByKeyCode[code] }
}
