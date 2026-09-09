//
//  WebView+JavaScriptDialogs.swift
//  Deepscape
//
//  WKUIDelegate support for window.alert / confirm / prompt. WKWebView renders
//  nothing for these unless the app supplies the panels, so we present them as
//  NSAlert sheets on the tab's window, matching the native file-picker dialogs.
//

import WebKit

extension WebView.Coordinator {

    private func jsPanel(_ webView: WKWebView, _ configure: (NSAlert) -> Void,
                         completion: @escaping (NSApplication.ModalResponse) -> Void) {
        let alert = NSAlert()
        configure(alert)
        if let window = webView.window {
            alert.beginSheetModal(for: window, completionHandler: completion)
        } else {
            completion(alert.runModal())
        }
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping () -> Void) {
        jsPanel(webView, { alert in
            alert.messageText = message
            alert.addButton(withTitle: "OK")
        }, completion: { _ in completionHandler() })
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (Bool) -> Void) {
        jsPanel(webView, { alert in
            alert.messageText = message
            alert.addButton(withTitle: "OK")
            alert.addButton(withTitle: "Cancel")
        }, completion: { response in
            completionHandler(response == .alertFirstButtonReturn)
        })
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (String?) -> Void) {
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.stringValue = defaultText ?? ""
        jsPanel(webView, { alert in
            alert.messageText = prompt
            alert.accessoryView = field
            alert.addButton(withTitle: "OK")
            alert.addButton(withTitle: "Cancel")
            alert.window.initialFirstResponder = field
        }, completion: { response in
            completionHandler(response == .alertFirstButtonReturn ? field.stringValue : nil)
        })
    }

    // The web-standard file picker: <input type="file"> (or showOpenFilePicker). WebKit
    // renders nothing and silently drops the click unless the app presents the panel and
    // returns the chosen URLs — so surface an NSOpenPanel as a sheet, like the JS panels.
    func webView(_ webView: WKWebView,
                 runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        let finish: (NSApplication.ModalResponse) -> Void = { response in
            completionHandler(response == .OK ? panel.urls : nil)
        }
        if let window = webView.window {
            panel.beginSheetModal(for: window, completionHandler: finish)
        } else {
            finish(panel.runModal())
        }
    }
}
