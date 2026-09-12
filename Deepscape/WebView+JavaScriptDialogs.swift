//
//  WebView+JavaScriptDialogs.swift
//  Deepscape
//
//  WKUIDelegate support for window.alert / confirm / prompt. WKWebView renders
//  nothing for these unless the app supplies the panels, so we present them as
//  SwiftUI MessageSheet sheets on the tab's window (see MessageSheet / SheetPresenter).
//  An unhosted view has no window to attach to, so the completion resolves to the
//  cancelled default rather than blocking.
//

import SwiftUI
import WebKit

extension WebView.Coordinator {

    func webView(_ webView: WKWebView,
                 runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping () -> Void) {
        guard let window = webView.window else { completionHandler(); return }
        SheetPresenter.present(on: window) { dismiss in
            MessageSheet(title: "This page says", message: message,
                         onConfirm: { _ in dismiss(); completionHandler() })
        }
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (Bool) -> Void) {
        guard let window = webView.window else { completionHandler(false); return }
        SheetPresenter.present(on: window) { dismiss in
            MessageSheet(title: "This page says", message: message, cancelTitle: "Cancel",
                         onConfirm: { _ in dismiss(); completionHandler(true) },
                         onCancel: { dismiss(); completionHandler(false) })
        }
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (String?) -> Void) {
        guard let window = webView.window else { completionHandler(nil); return }
        SheetPresenter.present(on: window) { dismiss in
            MessageSheet(title: "This page says", message: prompt,
                         promptDefault: defaultText ?? "", cancelTitle: "Cancel",
                         onConfirm: { text in dismiss(); completionHandler(text) },
                         onCancel: { dismiss(); completionHandler(nil) })
        }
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
