//
//  WebView+JavaScriptDialogs.swift
//  Deepscape
//
//  WKUIDelegate support for window.alert / confirm / prompt. WKWebView renders
//  nothing for these unless the app supplies the panels, so each becomes a MessageSheet card
//  over the originating pane (`PaneDialogs`). That makes the dialog modal to just its tab — other
//  tabs and split panes in the same window stay usable. A view with no container to attach to
//  resolves the completion to the cancelled default rather than blocking.
//

import SwiftUI
import WebKit

extension WebView.Coordinator {

    func webView(_ webView: WKWebView,
                 runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping () -> Void) {
        showDialog(over: webView, cancelled: (), completionHandler) { answer in
            MessageSheet(title: "This page says", message: message, onConfirm: { _ in answer(()) })
        }
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (Bool) -> Void) {
        showDialog(over: webView, cancelled: false, completionHandler) { answer in
            MessageSheet(title: "This page says", message: message, cancelTitle: "Cancel",
                         onConfirm: { _ in answer(true) }, onCancel: { answer(false) })
        }
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (String?) -> Void) {
        showDialog(over: webView, cancelled: nil, completionHandler) { answer in
            MessageSheet(title: "This page says", message: prompt,
                         promptDefault: defaultText ?? "", cancelTitle: "Cancel",
                         onConfirm: { answer($0) }, onCancel: { answer(nil) })
        }
    }

    /// Shows the sheet `makeSheet` builds over the page and passes the answer it's given to WebKit,
    /// which must get exactly one: only the first counts, and a page torn down with its dialog open
    /// counts as `cancelled`.
    private func showDialog<Answer>(over webView: WKWebView, cancelled: Answer,
                                    _ completion: @escaping (Answer) -> Void,
                                    _ makeSheet: (_ answer: @escaping (Answer) -> Void) -> MessageSheet) {
        guard let container = webView.superview as? WebViewContainer else { return completion(cancelled) }
        // Rings the pane's tab when it isn't the one in view: its dialog shows only once the tab
        // does, so the ring is the only cue that one is waiting.
        onJavaScriptDialogPresented?()
        let id = UUID()
        let dialogs = container.dialogs
        var isSettled = false
        let settle: (Answer) -> Void = { answer in
            guard !isSettled else { return }
            isSettled = true
            completion(answer)
        }
        let sheet = makeSheet { [weak self, weak dialogs] answer in
            dialogs?.remove(id)
            // Returns keyboard focus to this surface, which makes its tab the active one and so
            // clears the ring.
            self?.onJavaScriptDialogDismissed?()
            settle(answer)
        }
        dialogs.show(.init(id: id, sheet: sheet, onPageClosed: { settle(cancelled) }))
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
