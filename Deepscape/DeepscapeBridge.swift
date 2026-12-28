//
//  DeepscapeBridge.swift
//  Deepscape
//

import WebKit

class DeepscapeBridge: NSObject, WKScriptMessageHandlerWithReply {
    weak var webView: WKWebView?

    private var colorPickerReplyHandler: ((Any?, String?) -> Void)?
    private var colorPickerCallbackId: String?
    private var themePresetsObserver: NSObjectProtocol?

    override init() {
        super.init()
        // Settings and the theme editor list presets, and may be open together: one page's save or
        // selection has to reach the other.
        themePresetsObserver = NotificationCenter.default.addObserver(
            forName: .themePresetsChanged, object: nil, queue: .main
        ) { [weak self] _ in
            guard let webView = self?.webView, webView.url?.scheme == "deepscape" else { return }
            webView.evaluateJavaScript(
                "window.dispatchEvent(new CustomEvent('deepscape-themes-changed'))", completionHandler: nil)
        }
    }

    deinit {
        if let themePresetsObserver { NotificationCenter.default.removeObserver(themePresetsObserver) }
    }

    static let userScript = WKUserScript(
        source: """
            (function() {
                if (window.location.protocol !== 'deepscape:') return;

                const colorCallbacks = {};
                const call = (action, args) => window.webkit.messageHandlers.deepscape.postMessage(
                    { ...args, action }
                );

                window.deepscape = {
                    getSettings() {
                        return window.webkit.messageHandlers.deepscape.postMessage(
                            { action: 'getSettings' }
                        );
                    },
                    getSettingValue(key) {
                        return window.webkit.messageHandlers.deepscape.postMessage(
                            { action: 'getSettingValue', key: key }
                        );
                    },
                    getDefaultUserAgent() {
                        return window.webkit.messageHandlers.deepscape.postMessage(
                            { action: 'getDefaultUserAgent' }
                        );
                    },
                    getAutomationSocket() {
                        return window.webkit.messageHandlers.deepscape.postMessage(
                            { action: 'getAutomationSocket' }
                        );
                    },
                    setSettingValue(key, value) {
                        return window.webkit.messageHandlers.deepscape.postMessage(
                            { action: 'setSettingValue', key: key, value: value }
                        );
                    },
                    openThemeEditor: () => call('openThemeEditor'),
                    getThemePresets: () => call('getThemePresets'),
                    loadThemePreset: (kind, id) => call('loadThemePreset', { kind, id }),
                    saveThemePreset: (kind, id, values) => call('saveThemePreset', { kind, id, values }),
                    // options: { name, values, sourceID, replacing }
                    saveThemePresetAs: (kind, options) => call('saveThemePresetAs', { ...options, kind }),
                    renderThemeStylesheet: (values) => call('renderThemeStylesheet', { values }),
                    showColorPicker(color, onChange) {
                        const id = 'cp_' + Date.now() + '_' + Math.random().toString(36).slice(2);
                        if (onChange) colorCallbacks[id] = onChange;
                        return window.webkit.messageHandlers.deepscape.postMessage(
                            { action: 'showColorPicker', color: color, callbackId: id }
                        ).finally(() => { delete colorCallbacks[id]; });
                    },
                    _onColorChange(id, color) {
                        const cb = colorCallbacks[id];
                        if (cb) cb(color);
                    }
                };
            })();
            """,
        injectionTime: .atDocumentStart,
        forMainFrameOnly: true
    )

    func userContentController(
        _ controller: WKUserContentController,
        didReceive message: WKScriptMessage,
        replyHandler: @escaping (Any?, String?) -> Void
    ) {
        guard let url = message.frameInfo.request.url,
              url.scheme == "deepscape" else {
            replyHandler(nil, "Access denied")
            return
        }

        guard message.frameInfo.isMainFrame else {
            replyHandler(nil, "Access denied")
            return
        }

        guard let body = message.body as? [String: Any],
              let action = body["action"] as? String else {
            replyHandler(nil, "Invalid message format")
            return
        }

        switch action {
        case "getSettings":
            replyHandler(SettingsStore.shared.allValues(), nil)

        case "getSettingValue":
            guard let key = body["key"] as? String else {
                replyHandler(nil, "Missing key")
                return
            }
            replyHandler(SettingsStore.shared.value(forKey: key), nil)

        case "getDefaultUserAgent":
            replyHandler(UserAgent.automatic, nil)

        case "getAutomationSocket":
            replyHandler((AppEnvironment.automationSocket.path as NSString).abbreviatingWithTildeInPath, nil)

        case "setSettingValue":
            guard let key = body["key"] as? String else {
                replyHandler(nil, "Missing key")
                return
            }
            let value = body["value"]
            SettingsStore.shared.set(value as Any, forKey: key)
            replyHandler(value, nil)

        case "showColorPicker":
            guard let callbackId = body["callbackId"] as? String else {
                replyHandler(nil, "Missing callbackId")
                return
            }
            let hexString = (body["color"] as? String ?? "#000000").lowercased()

            // If there's an existing session, resolve old replyHandler with nil
            if let oldReply = colorPickerReplyHandler {
                oldReply(nil, nil)
                cleanUpColorPicker()
            }

            let panel = NSColorPanel.shared
            if let color = NSColor(hex: hexString) {
                panel.color = color
            }
            panel.isContinuous = true
            panel.setTarget(self)
            panel.setAction(#selector(colorDidChange(_:)))

            colorPickerReplyHandler = replyHandler
            colorPickerCallbackId = callbackId

            NotificationCenter.default.addObserver(
                self,
                selector: #selector(colorPanelWillClose(_:)),
                name: NSWindow.willCloseNotification,
                object: panel
            )

            panel.orderFront(nil)

        case _ where handleThemeAction(action, body: body, reply: replyHandler):
            break

        default:
            replyHandler(nil, "Unknown action: \(action)")
        }
    }

    @objc private func colorDidChange(_ sender: NSColorPanel) {
        guard let callbackId = colorPickerCallbackId,
              let webView = webView else { return }
        let hex = sender.color.hexString
        let js = "window.deepscape._onColorChange('\(callbackId)','\(hex)')"
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    @objc private func colorPanelWillClose(_ notification: Notification) {
        let finalHex = NSColorPanel.shared.color.hexString
        colorPickerReplyHandler?(finalHex, nil)
        cleanUpColorPicker()
    }

    private func cleanUpColorPicker() {
        NotificationCenter.default.removeObserver(
            self,
            name: NSWindow.willCloseNotification,
            object: NSColorPanel.shared
        )
        NSColorPanel.shared.setTarget(nil)
        NSColorPanel.shared.setAction(nil)
        colorPickerReplyHandler = nil
        colorPickerCallbackId = nil
    }
}

private extension NSColor {
    var hexString: String {
        guard let c = usingColorSpace(.sRGB) else { return "#000000" }
        let r = Int(round(c.redComponent * 255))
        let g = Int(round(c.greenComponent * 255))
        let b = Int(round(c.blueComponent * 255))
        return String(format: "#%02x%02x%02x", r, g, b)
    }

    convenience init?(hex: String) {
        var h = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if h.hasPrefix("#") { h.removeFirst() }
        guard h.count == 6, let int = UInt64(h, radix: 16) else { return nil }
        let r = CGFloat((int >> 16) & 0xFF) / 255
        let g = CGFloat((int >> 8) & 0xFF) / 255
        let b = CGFloat(int & 0xFF) / 255
        self.init(srgbRed: r, green: g, blue: b, alpha: 1)
    }
}
