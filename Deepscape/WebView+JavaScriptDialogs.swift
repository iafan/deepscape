//
//  WebView+JavaScriptDialogs.swift
//  Deepscape
//
//  WKUIDelegate support for window.alert / confirm / prompt. WKWebView renders
//  nothing for these unless the app supplies the panels, so we hand them to the
//  originating WebViewContainer, which shows a MessageSheet card in a child window over
//  its pane (see WebViewContainer.presentJavaScriptDialog / JavaScriptDialogCard). That
//  makes the dialog modal to just its tab — other tabs and split panes in the same window
//  stay usable — rather than the whole-window sheet these used to be. A view with no
//  container to attach to resolves the completion to the cancelled default rather than blocking.
//

import SwiftUI
import WebKit

extension WebView.Coordinator {

    func webView(_ webView: WKWebView,
                 runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping () -> Void) {
        guard let container = webView.superview as? WebViewContainer else { completionHandler(); return }
        container.presentJavaScriptDialog(
            MessageSheet(title: "This page says", message: message,
                         onConfirm: { _ in container.dismissJavaScriptDialog(); completionHandler() })
        )
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (Bool) -> Void) {
        guard let container = webView.superview as? WebViewContainer else { completionHandler(false); return }
        container.presentJavaScriptDialog(
            MessageSheet(title: "This page says", message: message, cancelTitle: "Cancel",
                         onConfirm: { _ in container.dismissJavaScriptDialog(); completionHandler(true) },
                         onCancel: { container.dismissJavaScriptDialog(); completionHandler(false) })
        )
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (String?) -> Void) {
        guard let container = webView.superview as? WebViewContainer else { completionHandler(nil); return }
        container.presentJavaScriptDialog(
            MessageSheet(title: "This page says", message: prompt,
                         promptDefault: defaultText ?? "", cancelTitle: "Cancel",
                         onConfirm: { text in container.dismissJavaScriptDialog(); completionHandler(text) },
                         onCancel: { container.dismissJavaScriptDialog(); completionHandler(nil) })
        )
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
