//
//  DeepscapeBridge.swift
//  Deepscape
//

import WebKit

class DeepscapeBridge: NSObject, WKScriptMessageHandlerWithReply {
    static let userScript = WKUserScript(
        source: """
            (function() {
                if (window.location.protocol !== 'deepscape:') return;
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
                    setSettingValue(key, value) {
                        return window.webkit.messageHandlers.deepscape.postMessage(
                            { action: 'setSettingValue', key: key, value: value }
                        );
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

        case "setSettingValue":
            guard let key = body["key"] as? String else {
                replyHandler(nil, "Missing key")
                return
            }
            let value = body["value"]
            SettingsStore.shared.set(value as Any, forKey: key)
            replyHandler(value, nil)

        default:
            replyHandler(nil, "Unknown action: \(action)")
        }
    }
}
