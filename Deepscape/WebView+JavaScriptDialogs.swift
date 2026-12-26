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
        showDialog(.alert, message, over: webView) { _, _ in completionHandler() }
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (Bool) -> Void) {
        showDialog(.confirm, message, over: webView) { accept, _ in completionHandler(accept) }
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (String?) -> Void) {
        let defaultText = defaultText ?? ""
        showDialog(.prompt, prompt, defaultText: defaultText, over: webView) { accept, text in
            completionHandler(accept ? text ?? defaultText : nil)
        }
    }

    /// Opens a dialog over the page, and passes its answer to `completion`, which WebKit needs
    /// called exactly once: only the first answer counts, and a page torn down with its dialog open
    /// counts as cancelled.
    private func showDialog(_ kind: PageDialog.Kind, _ message: String, defaultText: String? = nil,
                            over webView: WKWebView, _ completion: @escaping (_ accept: Bool, _ text: String?) -> Void) {
        guard let container = webView.superview as? WebViewContainer else { return completion(false, nil) }
        // Rings the pane's tab when it isn't the one in view: its dialog shows only once the tab
        // does, so the ring is the only cue that one is waiting.
        onJavaScriptDialogPresented?()
        let id = UUID()
        let dialogs = container.dialogs
        var isSettled = false
        let answer: (Bool, String?) -> Void = { [weak self, weak dialogs] accept, text in
            guard !isSettled else { return }
            isSettled = true
            dialogs?.remove(id)
            self?.openDialogs.removeAll { $0.id == id }
            completion(accept, text)
        }
        let userAnswer: (Bool, String?) -> Void = { [weak self] accept, text in
            answer(accept, text)
            // Returns keyboard focus to this surface, which makes its tab the active one and so
            // clears the ring.
            self?.onJavaScriptDialogDismissed?()
        }
        openDialogs.append(PageDialog(id: id, kind: kind, message: message, defaultText: defaultText, answer: answer))
        dialogs.show(.init(id: id, sheet: MessageSheet(
            title: "This page says", message: message, promptDefault: defaultText,
            cancelTitle: kind == .alert ? nil : "Cancel",
            onConfirm: { userAnswer(true, $0) }, onCancel: { userAnswer(false, nil) }
        ), onPageClosed: { answer(false, nil) }))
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
