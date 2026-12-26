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
        let answer: (PageDialog.Answer) -> Void = { [weak self, weak dialogs] answer in
            guard !isSettled else { return }
            isSettled = true
            dialogs?.remove(id)
            self?.openDialogs.removeAll { $0.id == id }
            switch answer {
            case .cancel: completion(false, nil)
            case .accept(let text, _): completion(true, text)
            }
        }
        let userAnswer: (PageDialog.Answer) -> Void = { [weak self] choice in
            answer(choice)
            // Returns keyboard focus to this surface, which makes its tab the active one and so
            // clears the ring.
            self?.onJavaScriptDialogDismissed?()
        }
        openDialogs.append(PageDialog(id: id, kind: kind, message: message, defaultText: defaultText, answer: answer))
        dialogs.show(.init(id: id, sheet: MessageSheet(
            title: "This page says", message: message, promptDefault: defaultText,
            cancelTitle: kind == .alert ? nil : "Cancel",
            onConfirm: { userAnswer(.accept(text: $0)) }, onCancel: { userAnswer(.cancel) }
        ), onPageClosed: { answer(.cancel) }))
    }

    // The web-standard file picker: <input type="file"> (or showOpenFilePicker). WebKit
    // renders nothing and silently drops the click unless the app presents the panel and
    // returns the chosen URLs — so surface an NSOpenPanel as a sheet, like the JS panels.
    func webView(_ webView: WKWebView,
                 runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping ([URL]?) -> Void) {
        if holdsFilePicker?() == true { return holdFilePicker(parameters, completionHandler) }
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

    /// Keeps a file picker a program opened for the program to answer, instead of showing a panel
    /// over the user's window.
    private func holdFilePicker(_ parameters: WKOpenPanelParameters, _ completion: @escaping ([URL]?) -> Void) {
        cancelHeldFilePicker()
        let id = UUID()
        openDialogs.append(PageDialog(
            id: id, kind: .file, allowsMultiple: parameters.allowsMultipleSelection,
            allowsFolders: parameters.allowsDirectories
        ) { [weak self] answer in
            self?.openDialogs.removeAll { $0.id == id }
            switch answer {
            case .cancel: completion(nil)
            case .accept(_, let files): completion(files)
            }
        })
    }

    /// Cancels a file picker nobody is left to answer: the page went on, or its program is gone.
    func cancelHeldFilePicker() {
        openDialogs.first { $0.kind == .file }?.answer(.cancel)
    }
}
