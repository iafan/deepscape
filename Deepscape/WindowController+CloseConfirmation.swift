//
//  WindowController+CloseConfirmation.swift
//  Deepscape
//
//  The user-facing entry points that can close several tabs at once — the window close button,
//  closing a tab, closing a group, quitting — and the confirmation they ask for first, per
//  Settings → Tab Management → "Ask before closing several tabs at once" (`confirmMultiTabClose`).
//  The close itself runs through the ordinary paths (`closeTab`, `closeGroup`, `NSWindow.close`),
//  which programmatic closes call directly.
//

import AppKit
import SwiftUI

extension WindowController {

    // MARK: - Counting

    /// Tabs in `node` whose closing loses something: a browser with a URL, a terminal, or a
    /// plugin app. A blank New Tab, a browser without a URL and a detached placeholder
    /// hold nothing. A tab holding a layout counts the tabs inside it, not itself.
    func contentTabCount(in node: PaneNode) -> Int {
        switch node {
        case .surface(let surface): return hasContent(surface) ? 1 : 0
        case .split(let split): return split.children.reduce(0) { $0 + contentTabCount(in: $1) }
        case .group(let group): return group.tabs.reduce(0) { $0 + contentTabCount(of: $1) }
        }
    }

    func contentTabCount(of tab: Tab) -> Int {
        // Detached content goes back to its placeholder when closed (see `closeTab`), so
        // nothing of it is lost while that placeholder exists.
        if !tab.isDetachedPlaceholder, let link = tab.detachLinkID,
           Self.findDetachedTab(linkID: link, placeholder: true) != nil {
            return 0
        }
        return contentTabCount(in: tab.pane)
    }

    private func hasContent(_ surface: Surface) -> Bool {
        switch surface.content {
        case .new, .detachedPlaceholder: return false
        case .browser: return liveURL(of: surface) != nil
        case .terminal, .plugin: return true
        }
    }

    // MARK: - Confirmation

    /// Whether closing `contentTabs` tabs with content in one action needs a confirmation. A
    /// single tab never does, so ⌘W on a window's last tab and its close button agree.
    static func asksBeforeClosing(contentTabs: Int) -> Bool {
        contentTabs >= 2 && AppSettings.shared.confirmMultiTabClose.boolValue
    }

    /// Run `close` straight away, or once the user confirms it: when `asksBeforeClosing`, or when the
    /// latest layout of one of `tabs` isn't in the file it's kept in, and would be lost.
    private func confirmClosing(_ tabs: [Tab], contentTabs: Int, close: @escaping () -> Void) {
        if askAboutUnsavedSync(in: tabs, close: close) { return }
        guard Self.asksBeforeClosing(contentTabs: contentTabs), let window else {
            return close()
        }
        // A second close request while the sheet is up (a repeated ⌘W, say) is dropped; the
        // open sheet already decides the first.
        guard window.attachedSheet == nil else { return }
        SheetPresenter.present(on: window) { dismiss in
            MessageSheet(
                title: "Close \(contentTabs) tabs?",
                // The leader key glyph, as in the Layout menu's "Undo (􀪗 Z)".
                message: "You can undo this with 􀪗 Z.",
                kind: .warning, confirmTitle: "Close Tabs", cancelTitle: "Cancel",
                onConfirm: { _ in dismiss(); close() },
                onCancel: { dismiss() }
            )
        }
    }

    // MARK: - Entry points

    /// The window close button. With "Keep the window open on last tab close" on, the window
    /// is cleared down to a New Tab rather than closed — unless it holds nothing worth keeping
    /// open for, such as a lone New Tab or only detached content (which the close returns home).
    func requestWindowClose() {
        let contentTabs = contentTabCount(in: rootPane)
        let keepOpen = contentTabs > 0 && AppSettings.shared.replaceLastTabWithNewTab.boolValue
        sessionLog("WindowController: close button — \(contentTabs) content tab(s), keepOpen=\(keepOpen)")
        confirmClosing(rootPane.allGroups.flatMap(\.tabs), contentTabs: contentTabs) { [weak self] in
            guard let self else { return }
            if keepOpen { self.clearAllTabs() } else { self.window?.close() }
        }
    }

    /// Close a tab as the user asked to (its close button, ⌘W, the context menu). Only a tab
    /// holding a layout can take several tabs with it, so only that one may ask first.
    func requestCloseTab(id tabID: UUID, in group: TabGroup) {
        guard let tab = group.tabs.first(where: { $0.id == tabID }) else { return }
        confirmClosing([tab], contentTabs: contentTabCount(of: tab)) { [weak self, weak group] in
            guard let self, let group else { return }
            self.closeTab(id: tabID, in: group)
        }
    }

    /// Close a group with its tab bar (leader X, the "Close Group" menu item).
    func requestCloseGroup(_ group: TabGroup) {
        guard canCloseGroup(group) else { return }
        confirmClosing(group.tabs, contentTabs: contentTabCount(in: .group(group))) { [weak self, weak group] in
            guard let self, let group else { return }
            self.closeGroup(group)
        }
    }

    func requestCloseActiveGroup() {
        requestCloseGroup(activeGroup)
    }

    // MARK: - Quit

    /// Tabs with content that quitting would lose. Only privacy windows lose theirs: every
    /// other window is restored at the next launch (see `SessionManager`). A program's private
    /// windows aren't the user's to lose, so they don't count.
    static var contentTabsLostOnQuit: Int {
        allControllers
            // A closed window's controller can outlive it briefly; only open windows count.
            .filter { $0.profile.kind == .privacy && ($0.window.map { $0.isVisible || $0.isMiniaturized } ?? false) }
            .reduce(0) { $0 + $1.contentTabCount(in: $1.rootPane) }
    }

    /// Ask whether to quit anyway, losing `contentTabs` privacy tabs. A standalone dialog,
    /// since the question covers every window rather than one.
    @MainActor
    static func confirmQuit(losing contentTabs: Int) async -> Bool {
        await SheetPresenter.present(on: nil) { (finish: @escaping (Bool) -> Void) in
            MessageSheet(
                title: "Quit Deepscape?",
                message: "Privacy windows aren’t restored at the next launch. Quitting closes \(contentTabs) privacy tabs.",
                kind: .warning, confirmTitle: "Quit", cancelTitle: "Cancel",
                onConfirm: { _ in finish(true) },
                onCancel: { finish(false) }
            )
        }
    }
}
