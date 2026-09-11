//
//  WindowController+PaneTabMenu.swift
//  Deepscape
//
//  Group-scoped versions of the tab context menu and tab operations, so a tab
//  bar inside a split pane behaves identically to the window's own tab bar.
//  The window's legacy path uses `WindowController+TabContextMenu`; these mirror
//  it but act on a specific `TabGroup` rather than `self.tabs`.
//

import AppKit
import WebKit
import SwiftUI

extension WindowController {

    // MARK: - Operations

    func addTab(to group: TabGroup) {
        let tab = Tab.newTab()
        group.tabs.append(tab)
        group.selectedTabID = tab.id
    }

    /// Open `url` in a new selected browser tab in the active group. Used when another app
    /// hands us a link (default-browser routing), where there's no source tab to anchor to.
    func openURL(_ url: URL) {
        let group = activeGroup
        let title = url.port.map { "\(url.host ?? "New Tab"):\($0)" } ?? url.host ?? "New Tab"
        let surface = Surface(content: .browser(.init(currentUrl: url)))
        let tab = Tab(title: title, surface: surface)
        group.tabs.append(tab)
        group.selectedTabID = tab.id
        activeGroupID = group.id
    }

    /// Open `url` in a new browser tab next to the tab that currently owns `sourceSurfaceID`,
    /// inheriting its inject scripts and theme override. When `background` is true the tab is
    /// inserted but left unselected; otherwise it's selected and its group made active.
    func openURLInNewTab(_ url: URL, fromSurface sourceSurfaceID: UUID, background: Bool) {
        guard let group = rootPane.allGroups.first(where: { group in
                  group.tabs.contains { $0.surfaceID == sourceSurfaceID }
              }),
              let sourceIndex = group.tabs.firstIndex(where: { $0.surfaceID == sourceSurfaceID })
        else { return }

        let source = group.tabs[sourceIndex]
        let title = url.port.map { "\(url.host ?? "New Tab"):\($0)" } ?? url.host ?? "New Tab"
        // Opening a link in a new tab is navigation, not an explicit seed — record it as the
        // live location so `initialUrl` stays unset (matches the start-pane behavior). With no
        // seed, auto-open doesn't apply, so the tab loads immediately (no open card).
        let surface = Surface(content: .browser(.init(currentUrl: url,
                              injectScripts: source.surface?.browser?.injectScripts ?? [])))
        let tab = Tab(title: title, surface: surface, styleOverride: source.styleOverride)
        group.tabs.insert(tab, at: sourceIndex + 1)
        guard !background else { return }
        group.selectedTabID = tab.id
        activeGroupID = group.id
    }

    /// Adopt a popup's already-live tab (`window.open()`). With an explicit requested size it
    /// opens as its own window (auth dialogs, "open in new window"); otherwise it lands as a
    /// selected tab next to the opener. The tab keeps its surface id, so the shared registry
    /// reuses its live web view — no reload, `window.opener` stays wired.
    func adoptPopupTab(_ tab: Tab, fromSurface sourceSurfaceID: UUID, asNewWindow: Bool, features: WKWindowFeatures) {
        if asNewWindow {
            let contentSize = Self.popupContentSize(features: features)
            let openerScreen = window?.screen
            let vis = openerScreen?.visibleFrame ?? NSScreen.main?.visibleFrame
                ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            // Start at the requested *content* size, centered on the opener's screen. Our chrome
            // (tab strip, titlebar) is then measured from the live layout and added on, so the
            // web content ends up exactly the size the page asked for — nothing hardcoded.
            let initial = NSRect(x: vis.midX - contentSize.width / 2, y: vis.midY - contentSize.height / 2,
                                 width: contentSize.width, height: contentSize.height)
            let win = WindowManager.shared.createWindow(liveTab: tab, frame: initial)
            WindowManager.shared.fitPopupWindowToContent(win, surfaceID: tab.surfaceID,
                                                         contentSize: contentSize, on: openerScreen)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        guard let group = rootPane.allGroups.first(where: { group in
                  group.tabs.contains { $0.surfaceID == sourceSurfaceID }
              }),
              let sourceIndex = group.tabs.firstIndex(where: { $0.surfaceID == sourceSurfaceID })
        else {
            // Opener not found (moved between the open and this hop) — fall back to appending
            // to the active group so the popup isn't lost.
            activeGroup.tabs.append(tab)
            activeGroup.selectedTabID = tab.id
            return
        }
        group.tabs.insert(tab, at: sourceIndex + 1)
        group.selectedTabID = tab.id
        activeGroupID = group.id
    }

    /// The web-content size a popup requested via `window.open(..., "width=…,height=…")`,
    /// falling back to a sensible auth-dialog default when the page omits a dimension.
    private static func popupContentSize(features: WKWindowFeatures) -> NSSize {
        NSSize(width: features.width?.doubleValue ?? 500, height: features.height?.doubleValue ?? 650)
    }

    /// Close the tab that owns `surfaceID`. When that tab is the window's entire content
    /// (one group, one tab), close the window outright rather than leaving an empty New Tab
    /// behind — a popup window that dismisses itself should just disappear.
    func closeSurfaceTab(_ surfaceID: UUID) {
        guard let group = rootPane.allGroups.first(where: { group in
                  group.tabs.contains { $0.surfaceID == surfaceID }
              }),
              let index = group.tabs.firstIndex(where: { $0.surfaceID == surfaceID })
        else { return }
        if rootPane.allGroups.count == 1 && group.tabs.count == 1 {
            window?.close()
            return
        }
        closeTab(id: group.tabs[index].id, in: group)
    }

    /// Apply an auto-title reported by a browser surface to the tab that owns it — but only
    /// while that tab's title is still auto-managed (a user rename makes it sticky). No-op if
    /// the title is unchanged, so navigation churn doesn't thrash the tab list.
    func applyAutoTitle(_ title: String, forSurface surfaceID: UUID) {
        for group in rootPane.allGroups {
            guard let i = group.tabs.firstIndex(where: { $0.surfaceID == surfaceID }) else { continue }
            guard group.tabs[i].autoTitle, group.tabs[i].title != title else { return }
            group.tabs[i].title = title
            return
        }
    }

    /// Auto-reveal a browser tab's URL bar when its live page has navigated away from the
    /// tab's initial (seed) URL — e.g. a login/redirect landed somewhere other than the
    /// configured URL — so the user can see and correct where they are. One-directional:
    /// it only shows the bar; the user hides it manually from the tab menu.
    func revealURLBarIfNavigatedAway(forSurface surfaceID: UUID, liveURL: URL?) {
        guard let liveURL else { return }
        for group in rootPane.allGroups {
            guard let i = group.tabs.firstIndex(where: { $0.surfaceID == surfaceID }) else { continue }
            guard !group.tabs[i].showURLBar else { return }
            // No explicit seed → the tab has no "home" to match, so any live URL counts as
            // navigated-away. Otherwise show only on a meaningful difference from the seed.
            let initialUrl = group.tabs[i].surface?.browser?.initialUrl
            guard initialUrl == nil || liveURL != initialUrl else { return }
            group.tabs[i].showURLBar = true
            return
        }
    }

    func reloadTab(id tabID: UUID, in group: TabGroup) {
        guard let tab = group.tabs.first(where: { $0.id == tabID }) else { return }
        group.selectedTabID = tabID
        tabViewStore?.reloadView(for: tab, projectDir: projectDir)
    }

    func reloadFromOriginTab(id tabID: UUID, in group: TabGroup) {
        guard let tab = group.tabs.first(where: { $0.id == tabID }) else { return }
        group.selectedTabID = tabID
        tabViewStore?.reloadView(for: tab, projectDir: projectDir, fromOrigin: true)
    }

    func recycleTab(id tabID: UUID, in group: TabGroup) {
        guard let tab = group.tabs.first(where: { $0.id == tabID }) else { return }
        group.selectedTabID = tabID
        tabViewStore?.recycleView(for: tab, projectDir: projectDir)
    }

    func suspendTab(id tabID: UUID, in group: TabGroup) {
        guard let index = group.tabs.firstIndex(where: { $0.id == tabID }) else { return }
        // Don't yank focus to the card: suspend where it sits (background tabs included), and
        // only flip the model gate if the web view was actually torn down.
        if tabViewStore?.suspendView(for: group.tabs[index], projectDir: projectDir) == true {
            group.tabs[index].suspended = true
        }
    }

    func editTab(id tabID: UUID, in group: TabGroup) {
        guard let window,
              let index = group.tabs.firstIndex(where: { $0.id == tabID }) else { return }
        let tab = group.tabs[index]
        group.selectedTabID = tabID

        // Browser tabs (which have a URL) edit both URL and title. Terminal tabs edit
        // title + command + auto-run. Split-container tabs only edit the title.
        if tab.surface?.app == .browser {
            // The dialog edits the tab's *initial* (seed) URL — the field shows that (blank
            // when the user never set one), not the live page. The live URL (or a failing
            // one) is offered separately via the "Use current URL" link so the user can adopt
            // where they've navigated as the new initial URL.
            let initialURL = tab.surface?.browser?.initialUrl
            let coordinator = tabViewStore?.coordinator(for: tab.surfaceID)
            let liveURL = coordinator?.displayURL
            let onBrowserSubmit: (URL?, String, Bool, Bool) -> Void = { [weak self, weak group] url, title, autoTitle, autoOpen in
                guard let group,
                      let i = group.tabs.firstIndex(where: { $0.id == tabID }) else { return }
                let surfaceID = group.tabs[i].surfaceID
                debugLog("WindowController: edit browser tab [\(title)] autoTitle=\(autoTitle) autoOpen=\(autoOpen)")
                group.tabs[i].title = title
                group.tabs[i].autoTitle = autoTitle
                group.tabs[i].updateSurface { $0.browser?.autoOpen = autoOpen }
                // Re-seed only when the initial URL actually changed, so editing just the
                // title doesn't reload. Setting a new seed also clears the saved live
                // location so the tab resets to it (TabViewStore.updateView reloads to the
                // seed); clearing the seed leaves the live page where it is.
                if url != initialURL {
                    group.tabs[i].updateSurface {
                        $0.browser?.initialUrl = url
                        if url != nil { $0.browser?.currentUrl = nil }
                    }
                }
                // The tab is now auto-managed but the page is already loaded, so no KVO
                // change will fire — pull the current page title in immediately.
                if autoTitle {
                    self?.tabViewStore?.coordinator(for: surfaceID)?.emitAutoTitle()
                }
            }
            SheetPresenter.present(on: window) { dismiss in
                TabEditSheet(
                    mode: .browser(initialURL: initialURL?.absoluteString ?? "",
                                   currentURL: liveURL?.absoluteString ?? "",
                                   autoOpen: tab.surface?.browser?.autoOpen ?? false),
                    title: tab.title, autoTitle: tab.autoTitle,
                    currentTitle: coordinator?.currentAutoTitle ?? "",
                    resolveURL: { InputResolver.resolve($0).map { ($0.url, $0.defaultTitle) } },
                    onBrowserSubmit: onBrowserSubmit,
                    dismiss: dismiss
                )
            }
        } else if tab.surface?.app == .terminal {
            let onTerminalSubmit: (String, String?, String?, Bool, Bool) -> Void = { [weak group] title, initialDirectory, command, autorun, autoTitle in
                guard let group,
                      let i = group.tabs.firstIndex(where: { $0.id == tabID }) else { return }
                group.tabs[i].title = title
                group.tabs[i].autoTitle = autoTitle
                group.tabs[i].updateSurface {
                    $0.terminal?.initialWorkingDirectory = initialDirectory
                    $0.terminal?.command = command
                    $0.terminal?.autorun = autorun
                }
            }
            SheetPresenter.present(on: window) { dismiss in
                TabEditSheet(
                    mode: .terminal(initialDirectory: tab.surface?.terminal?.initialWorkingDirectory ?? "",
                                    defaultDirectory: projectDir ?? "",
                                    // Live cwd when the terminal is running, else the directory
                                    // persisted from the last session (an inactive tab has no
                                    // live surface yet).
                                    currentDirectory: tabViewStore?.terminalContainer(for: tab.surfaceID)?.currentPwd
                                        ?? tab.surface?.terminal?.workingDirectory ?? "",
                                    command: tab.surface?.terminal?.command ?? "",
                                    autorun: tab.surface?.terminal?.autorun ?? false),
                    title: tab.title, autoTitle: tab.autoTitle,
                    currentTitle: PaneBuilder.defaultTitle(forKind: .terminal),
                    fallbackTitle: PaneBuilder.defaultTitle(forKind: .terminal),
                    onTerminalSubmit: onTerminalSubmit,
                    dismiss: dismiss
                )
            }
        } else {
            let onTitleSubmit: (String, Bool) -> Void = { [weak group] newTitle, autoTitle in
                guard let group,
                      let i = group.tabs.firstIndex(where: { $0.id == tabID }) else { return }
                group.tabs[i].title = newTitle
                group.tabs[i].autoTitle = autoTitle
            }
            // The label a cleared field reverts to: the surface kind's default name, or
            // "Group" for a container (split/group) tab.
            let fallbackTitle = tab.surface.map { PaneBuilder.defaultTitle(forKind: $0.app) } ?? "Group"
            SheetPresenter.present(on: window) { dismiss in
                TabEditSheet(
                    mode: .titleOnly, title: tab.title, autoTitle: tab.autoTitle,
                    currentTitle: fallbackTitle, fallbackTitle: fallbackTitle,
                    onTitleSubmit: onTitleSubmit,
                    dismiss: dismiss
                )
            }
        }
    }

    /// Detach a tab into its own new window, keeping its surface live. Creates the new
    /// window hosting the live tab first (so the shared registry sees it referenced there),
    /// then removes it from this group — the surface is never unreferenced in between, so
    /// it reparents into the new window with no reload. No-op if it's the window's only tab.
    /// `frame` (screen coords, optional) places the new window exactly there — used by the
    /// drag-to-detach preview so the window materializes where the frame was shown; `nil`
    /// (the context-menu detach) falls back to the default placement.
    func detachTab(id tabID: UUID, in group: TabGroup, frame: NSRect? = nil) {
        guard allTabs.count > 1,
              let index = group.tabs.firstIndex(where: { $0.id == tabID }) else { return }
        let tab = group.tabs[index]
        debugLog("detachTab: [\(tab.title)] surfaceID=\(tab.surfaceID?.uuidString.prefix(4) ?? "nil") into a new window")

        _ = WindowManager.shared.createWindow(liveTab: tab, frame: frame)

        let wasSelected = tabID == group.selectedTabID
        group.tabs.remove(at: index)
        if group.tabs.isEmpty {
            addTab(to: group)
        } else if wasSelected {
            group.selectedTabID = group.tabs[max(index - 1, 0)].id
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - Focus a tab (detach into its own window, leaving a placeholder)

    /// leader+Enter: detach the active tab's content into its own (focused) window and leave
    /// a placeholder in its place. On a tab that is already a placeholder, just re-focuses the
    /// detached window (no toggle-back from the key). The detached tab and the placeholder
    /// share a `detachLinkID` token so the two sides can find each other for Show / Bring back
    /// (and so the link round-trips through the session). Content is never lost: the new window
    /// references the live surfaces before the source pane is swapped (mirrors `detachTab`).
    func focusDetachActiveTab() {
        let group = activeGroup
        guard let selectedID = group.selectedTabID,
              let index = group.tabs.firstIndex(where: { $0.id == selectedID }) else { return }
        let source = group.tabs[index]

        if source.isDetachedPlaceholder {
            if let link = source.detachLinkID { showDetachedContent(linkID: link) }
            return
        }

        let link = UUID()
        debugLog("focusDetachActiveTab: [\(source.title)] link=\(link.uuidString.prefix(4))")
        // The detached tab keeps the source's live content, title, and style.
        let detached = Tab(title: source.title, autoTitle: source.autoTitle,
                           styleOverride: source.styleOverride, detachLinkID: link, pane: source.pane)
        // Open the detached window first (referencing the live surfaces) before swapping the
        // source pane, so the surfaces are never unreferenced in between. Centered at the
        // configured zoom size, matching the "focused mode" this replaces.
        _ = WindowManager.shared.createWindow(liveTab: detached, frame: focusWindowFrame())

        // Replace the source tab's content in place with the placeholder — same tab id,
        // position, and title, so only the content changes.
        var placeholder = source
        placeholder.pane = .surface(Surface(content: .detachedPlaceholder))
        placeholder.detachLinkID = link
        group.tabs[index] = placeholder

        markInteractiveLayoutChange()
        observeGroups()
        rootPaneToken = UUID()
        SessionManager.shared.markDirty()
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Raise and select the detached content tab linked to `linkID` (the placeholder's Show).
    func showDetachedContent(linkID: UUID) {
        guard let (controller, group, idx) = Self.findDetachedTab(linkID: linkID, placeholder: false) else { return }
        let tab = group.tabs[idx]
        controller.activeGroupID = group.id
        group.selectedTabID = tab.id
        controller.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        controller.tabViewStore?.focusView(for: tab.surfaceID)
    }

    /// Return the detached content to its placeholder tab in place and remove the detached
    /// tab from its window (closing that window if it becomes empty). The placeholder window
    /// references the live surfaces before the detached window drops them, so nothing is
    /// reaped in between. Invoked by the placeholder's "Bring it back" and by closing the
    /// detached tab/window.
    func bringBackDetachedContent(linkID: UUID) {
        guard let (pController, pGroup, pIndex) = Self.findDetachedTab(linkID: linkID, placeholder: true),
              let (cController, cGroup, cIndex) = Self.findDetachedTab(linkID: linkID, placeholder: false) else { return }
        let content = cGroup.tabs[cIndex]
        debugLog("bringBackDetachedContent: link=\(linkID.uuidString.prefix(4)) [\(content.title)]")

        // Restore into the placeholder tab first (placeholder window now references surfaces).
        var restored = pGroup.tabs[pIndex]
        restored.pane = content.pane
        restored.title = content.title
        restored.autoTitle = content.autoTitle
        restored.styleOverride = content.styleOverride
        restored.detachLinkID = nil
        pGroup.tabs[pIndex] = restored

        // Then drop the detached tab from its window.
        let wasSelected = content.id == cGroup.selectedTabID
        cGroup.tabs.remove(at: cIndex)
        if cController.allTabs.isEmpty {
            cController.window?.close()
        } else if cGroup.tabs.isEmpty {
            cController.addTab(to: cGroup)
        } else if wasSelected {
            cGroup.selectedTabID = cGroup.tabs[max(cIndex - 1, 0)].id
        }

        for c in [pController, cController] {
            c.markInteractiveLayoutChange()
            c.observeGroups()
            c.rootPaneToken = UUID()
        }
        pController.activeGroupID = pGroup.id
        pGroup.selectedTabID = restored.id
        pController.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        SessionManager.shared.markDirty()
    }

    /// Destroy the detached content linked to `linkID` (used when its placeholder tab is
    /// closed): remove the detached tab, blank its surfaces (GC reaps them after the grace
    /// window), and close its window if it becomes empty.
    func destroyDetachedContent(linkID: UUID) {
        guard let (cController, cGroup, cIndex) = Self.findDetachedTab(linkID: linkID, placeholder: false) else { return }
        let content = cGroup.tabs[cIndex]
        let wasSelected = content.id == cGroup.selectedTabID
        for id in content.pane.allSurfaceIDs {
            SurfaceRegistry.shared.closeView(for: id)
        }
        cGroup.tabs.remove(at: cIndex)
        if cController.allTabs.isEmpty {
            cController.window?.close()
        } else if cGroup.tabs.isEmpty {
            cController.addTab(to: cGroup)
        } else if wasSelected {
            cGroup.selectedTabID = cGroup.tabs[max(cIndex - 1, 0)].id
        }
        cController.observeGroups()
        cController.rootPaneToken = UUID()
    }

    /// On window close, return any detached-content tabs this window holds to their
    /// placeholders (placeholder-side restore only — this window is already closing, its
    /// tabs are cleared next). Skipped during app termination so the session persists both
    /// windows and their link for restore.
    func returnDetachedContentOnClose() {
        guard !SessionManager.shared.isTerminating else { return }
        for group in rootPane.allGroups {
            var kept: [Tab] = []
            for tab in group.tabs {
                guard !tab.isDetachedPlaceholder, let link = tab.detachLinkID,
                      let (pController, pGroup, pIndex) = Self.findDetachedTab(linkID: link, placeholder: true)
                else { kept.append(tab); continue }
                var restored = pGroup.tabs[pIndex]
                restored.pane = tab.pane
                restored.title = tab.title
                restored.autoTitle = tab.autoTitle
                restored.styleOverride = tab.styleOverride
                restored.detachLinkID = nil
                pGroup.tabs[pIndex] = restored
                pController.observeGroups()
                pController.rootPaneToken = UUID()
                // Drop this tab from the closing window (don't keep it): its subtree — the
                // re-homed nested groups — must leave this window's tree before the caller's
                // blanket "clear all groups' tabs" runs, or that clear would empty the very
                // groups we just handed to the placeholder (leaving empty panes behind).
            }
            if kept.count != group.tabs.count { group.tabs = kept }
        }
    }

    /// Find the (controller, group, index) of the tab carrying `linkID` on the requested
    /// side: `placeholder == true` for the placeholder tab, `false` for the detached content.
    static func findDetachedTab(linkID: UUID, placeholder: Bool) -> (WindowController, TabGroup, Int)? {
        for controller in WindowController.allControllers {
            for group in controller.rootPane.allGroups {
                if let idx = group.tabs.firstIndex(where: {
                    $0.detachLinkID == linkID && $0.isDetachedPlaceholder == placeholder
                }) {
                    return (controller, group, idx)
                }
            }
        }
        return nil
    }

    /// A centered frame sized at the configured zoom percentage of the active screen — the
    /// "focused" placement for a detached window (reuses the window-zoom size setting).
    private func focusWindowFrame() -> NSRect? {
        guard let visible = window?.screen?.visibleFrame ?? NSScreen.main?.visibleFrame else { return nil }
        let pct = CGFloat(AppSettings.shared.zoomSize.intValue) / 100.0
        let w = visible.width * pct
        let h = visible.height * pct
        return NSRect(x: visible.origin.x + (visible.width - w) / 2,
                      y: visible.origin.y + (visible.height - h) / 2,
                      width: w, height: h)
    }

    /// Move a tab into another tab group — in this or any other window — keeping its
    /// surface live. Adds it to the destination group first (so the shared registry sees it
    /// referenced there), then removes it from the source group — the surface is never
    /// unreferenced in between, so it reparents into the destination with no reload.
    /// `destIndex` inserts at that slot in the destination (drag-and-drop supplies a drop
    /// index; the menu-driven move passes `nil` to append). Moving into the tab's own group
    /// with a `destIndex` reorders it within that group (no surface re-reference); the
    /// menu never offers the same group, so its append-nil path stays a no-op there.
    func moveTab(id tabID: UUID, in group: TabGroup, toGroup destGroup: TabGroup,
                 in destination: WindowController, at destIndex: Int? = nil) {
        guard let index = group.tabs.firstIndex(where: { $0.id == tabID }) else { return }

        // Same-group reorder: move the value within the array — the surface stays
        // referenced by the same group throughout, so no GC hazard and no reload.
        if destGroup === group {
            guard let destIndex else { return }
            let tab = group.tabs.remove(at: index)
            // Removing the source shifts everything after it down one; adjust a target
            // that sat past the source so the tab lands where the user aimed.
            var target = destIndex > index ? destIndex - 1 : destIndex
            target = min(max(0, target), group.tabs.count)
            group.tabs.insert(tab, at: target)
            // Don't change what's selected: `selectedTabID` tracks the tab by id, so
            // reordering leaves an active tab active and an inactive tab inactive.
            return
        }

        let tab = group.tabs[index]
        // Carry the tab's active-state to the destination: an inactive tab lands quietly
        // (destination keeps its selection and focus); an active one keeps focus there.
        let wasSelected = tabID == group.selectedTabID
        debugLog("moveTab: [\(tab.title)] surfaceID=\(tab.surfaceID?.uuidString.prefix(4) ?? "nil") into \(destination === self ? "same" : "another") window's group at \(destIndex.map(String.init) ?? "end") wasSelected=\(wasSelected)")

        destination.receiveTab(tab, into: destGroup, at: destIndex, select: wasSelected)

        group.tabs.remove(at: index)
        if allTabs.isEmpty {
            // Moved the window's last tab out — close the now-empty window rather than
            // leaving a blank New Tab behind (the New-Tab fallback is for closing a tab,
            // not for moving one away). Its surfaces are already referenced by the
            // destination, so the close-time GC won't reap them.
            window?.close()
        } else if group.tabs.isEmpty {
            // A pane emptied but the window still has other panes — keep it non-empty.
            addTab(to: group)
        } else if wasSelected {
            group.selectedTabID = group.tabs[max(index - 1, 0)].id
        }
        // Only pull focus to the destination when the moved tab was active; dragging an
        // inactive tab across leaves the source window key.
        if wasSelected {
            destination.window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func closeTab(id tabID: UUID, in group: TabGroup) {
        guard let index = group.tabs.firstIndex(where: { $0.id == tabID }) else { return }
        let closing = group.tabs[index]
        // Detached content tab: closing it returns the content to its placeholder rather than
        // destroying it (the placeholder still points here). If the placeholder is gone, fall
        // through and close normally.
        if !closing.isDetachedPlaceholder, let link = closing.detachLinkID,
           Self.findDetachedTab(linkID: link, placeholder: true) != nil {
            bringBackDetachedContent(linkID: link)
            return
        }
        // Placeholder tab: closing it also destroys the detached content it stands for.
        if closing.isDetachedPlaceholder, let link = closing.detachLinkID {
            destroyDetachedContent(linkID: link)
        }
        // A lone New Tab can't be closed: doing so would only replace it with another
        // New Tab. The context menu disables Close Tab in this state (buildPaneTabMenu),
        // and this guard makes Cmd+W honor it too.
        if group.tabs.count == 1 && group.tabs[index].isNewTab { return }
        let wasSelected = tabID == group.selectedTabID
        SurfaceRegistry.shared.closeView(for: group.tabs[index].surfaceID)
        group.tabs.remove(at: index)
        if group.tabs.isEmpty {
            // Never leave a group without tabs — replace the closed last tab with a
            // fresh New Tab (mirrors a new window's single tab).
            addTab(to: group)
        } else if wasSelected {
            group.selectedTabID = group.tabs[max(index - 1, 0)].id
        }
    }

    // MARK: - Menus

    /// Builds Reload / Edit / Style / Close for a tab in a specific pane group.
    func buildPaneTabMenu(for tab: Tab, in group: TabGroup) -> NSMenu {
        let menu = NSMenu()
        // Honor each item's own `isEnabled` (e.g. Close Tab disabled on a lone New Tab)
        // instead of NSMenu auto-enabling any item whose action resolves.
        menu.autoenablesItems = false
        func info(_ extra: [String: Any] = [:]) -> [String: Any] {
            var d: [String: Any] = ["tabID": tab.id, "group": group]
            d.merge(extra) { _, new in new }
            return d
        }

        let reloadItem = NSMenuItem(title: "Reload", action: #selector(paneContextReload(_:)), keyEquivalent: "")
        reloadItem.target = self
        reloadItem.representedObject = info()
        reloadItem.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: nil)
        // Nothing to reload until a browser tab has a live web view — a tab still on the
        // start pane or showing the "click to open" card has no current URL.
        if tab.surface?.app == .browser {
            reloadItem.isEnabled = tabViewStore?.coordinator(for: tab.surfaceID)?.wkWebView != nil
        }
        // Base item shows with no modifier; Option reveals "Reload from Origin", Control
        // reveals "Recycle" (AppKit swaps the alternates live as the modifier is held).
        reloadItem.keyEquivalentModifierMask = []
        menu.addItem(reloadItem)

        let reloadFromOriginItem = NSMenuItem(title: "Reload from Origin", action: #selector(paneContextReloadFromOrigin(_:)), keyEquivalent: "")
        reloadFromOriginItem.target = self
        reloadFromOriginItem.representedObject = info()
        reloadFromOriginItem.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: nil)
        reloadFromOriginItem.isAlternate = true
        reloadFromOriginItem.keyEquivalentModifierMask = .option
        if tab.surface?.app == .browser {
            reloadFromOriginItem.isEnabled = tabViewStore?.coordinator(for: tab.surfaceID)?.wkWebView != nil
        }
        menu.addItem(reloadFromOriginItem)

        let recycleItem = NSMenuItem(title: "Recycle", action: #selector(paneContextRecycle(_:)), keyEquivalent: "")
        recycleItem.target = self
        recycleItem.representedObject = info()
        recycleItem.image = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: nil)
        recycleItem.isAlternate = true
        recycleItem.keyEquivalentModifierMask = .control
        if tab.surface?.app == .browser {
            recycleItem.isEnabled = tabViewStore?.coordinator(for: tab.surfaceID)?.wkWebView != nil
        }
        menu.addItem(recycleItem)

        let editItem = NSMenuItem(title: "Edit\u{2026}", action: #selector(paneContextEdit(_:)), keyEquivalent: "")
        editItem.target = self
        editItem.representedObject = info()
        editItem.image = NSImage(systemSymbolName: "character.textbox", accessibilityDescription: nil)
        menu.addItem(editItem)

        let styleItem = NSMenuItem(title: "Style", action: nil, keyEquivalent: "")
        styleItem.image = NSImage(systemSymbolName: "sun.righthalf.filled", accessibilityDescription: nil)
        let styleSub = NSMenu()
        for (title, value) in [("Inherit", "inherit"), ("Light", "light"), ("Dark", "dark")] {
            let mi = NSMenuItem(title: title, action: #selector(paneContextSetStyle(_:)), keyEquivalent: "")
            mi.target = self
            mi.representedObject = info(["value": value])
            mi.state = {
                if value == "inherit" { return tab.styleOverride == nil ? .on : .off }
                return tab.styleOverride == value ? .on : .off
            }()
            styleSub.addItem(mi)
        }
        styleItem.submenu = styleSub
        menu.addItem(styleItem)

        // Browser tabs can show an in-content URL bar (back/forward/reload/address) above
        // the web view; the toggle sits just below Style.
        if tab.surface?.app == .browser {
            let urlBarItem = NSMenuItem(title: tab.showURLBar ? "Hide URL Bar" : "Show URL Bar",
                                        action: #selector(paneContextToggleURLBar(_:)), keyEquivalent: "")
            urlBarItem.target = self
            urlBarItem.representedObject = info()
            urlBarItem.image = NSImage(systemSymbolName: "link", accessibilityDescription: nil)
            menu.addItem(urlBarItem)
        }

        // Split the tab's content into a nested layout (only for a single-surface tab;
        // an already-subdivided tab is split further via its sub-panes' own menus).
        if tab.surface != nil {
            menu.addItem(.separator())

            let splitH = NSMenuItem(title: "Split Horizontally", action: #selector(paneContextSplitTabHorizontal(_:)), keyEquivalent: "")
            splitH.target = self
            splitH.representedObject = info(["previewArea": "content", "highlightMode": "splitHorizontal"])
            splitH.image = NSImage(systemSymbolName: "rectangle.split.2x1", accessibilityDescription: nil)
            menu.addItem(splitH)

            let splitV = NSMenuItem(title: "Split Vertically", action: #selector(paneContextSplitTabVertical(_:)), keyEquivalent: "")
            splitV.target = self
            splitV.representedObject = info(["previewArea": "content", "highlightMode": "splitVertical"])
            splitV.image = NSImage(systemSymbolName: "rectangle.split.1x2", accessibilityDescription: nil)
            menu.addItem(splitV)

            // Wrap this tab's content into a nested group with one tab, giving the tab its
            // own inner tab bar (so it can hold several tabs of its own).
            let convert = NSMenuItem(title: "Wrap in Group", action: #selector(paneContextWrapTab(_:)), keyEquivalent: "")
            convert.target = self
            convert.representedObject = info(["previewArea": "content"])
            convert.image = NSImage(systemSymbolName: "square.on.square", accessibilityDescription: nil)
            menu.addItem(convert)

            menu.addItem(.separator())
        } else if group.tabs.count == 1 {
            // Inverse of the group menu's Wrap in Group: a lone container tab replaces its
            // parent group with its own content, removing the enclosing group level. Only
            // offered here — a surface tab has no container to promote, and a multi-tab
            // group has no single content to take the group's place.
            menu.addItem(.separator())

            let unwrap = NSMenuItem(title: "Unwrap Group", action: #selector(paneContextUnwrapGroup(_:)), keyEquivalent: "")
            unwrap.target = self
            unwrap.representedObject = info(["previewArea": "pane"])
            unwrap.image = NSImage(systemSymbolName: "arrow.up.forward.square", accessibilityDescription: nil)
            menu.addItem(unwrap)

            menu.addItem(.separator())
        }

        let detachItem = NSMenuItem(title: "Detach", action: #selector(paneContextDetach(_:)), keyEquivalent: "")
        detachItem.target = self
        detachItem.representedObject = info()
        detachItem.image = NSImage(systemSymbolName: "rectangle.on.rectangle", accessibilityDescription: nil)
        // Nothing to detach if this tab is the window's only tab.
        detachItem.isEnabled = allTabs.count > 1
        menu.addItem(detachItem)

        // Move this tab into another tab group — in this or any other window. Each window
        // is a section listing its visible panes (tab groups); the tab's own group is
        // excluded (moving into it is a no-op).
        let sub = NSMenu()
        sub.autoenablesItems = false
        var hasTarget = false
        for controller in WindowController.allControllers {
            let targets = controller.visibleLeafGroups.filter { $0 !== group }
            guard !targets.isEmpty else { continue }
            hasTarget = true
            let header = controller === self ? "\(controller.windowMenuLabel) (this window)" : controller.windowMenuLabel
            sub.addItem(.sectionHeader(title: header))
            for target in targets {
                let mi = NSMenuItem(title: Self.groupMoveLabel(target), action: #selector(paneContextMove(_:)), keyEquivalent: "")
                mi.target = self
                mi.representedObject = info(["destGroup": target, "destController": controller, "previewArea": "pane"])
                sub.addItem(mi)
            }
        }
        if hasTarget {
            let moveItem = NSMenuItem(title: "Move to", action: nil, keyEquivalent: "")
            moveItem.image = NSImage(systemSymbolName: "arrow.right.to.line", accessibilityDescription: nil)
            // Moving a lone New Tab is pointless (it would just leave another behind).
            moveItem.isEnabled = !(group.tabs.count == 1 && tab.isNewTab)
            moveItem.submenu = sub
            menu.addItem(moveItem)
        }

        let closeItem = NSMenuItem(title: "Close Tab", action: #selector(paneContextClose(_:)), keyEquivalent: "")
        closeItem.target = self
        closeItem.representedObject = info(["previewArea": "content"])
        closeItem.image = NSImage(systemSymbolName: "xmark.rectangle", accessibilityDescription: nil)
        // A lone New Tab is the group's fallback state — closing it would only recreate
        // it (see closeTab), so there's nothing to close.
        closeItem.isEnabled = !(group.tabs.count == 1 && tab.isNewTab)
        closeItem.keyEquivalentModifierMask = []   // base item; Control reveals "Suspend Tab"
        menu.addItem(closeItem)

        let suspendItem = NSMenuItem(title: "Suspend Tab", action: #selector(paneContextSuspend(_:)), keyEquivalent: "")
        suspendItem.target = self
        suspendItem.representedObject = info()
        suspendItem.image = NSImage(systemSymbolName: "moon.zzz", accessibilityDescription: nil)
        suspendItem.isAlternate = true
        suspendItem.keyEquivalentModifierMask = .control
        // Only a live browser tab has a web view worth tearing down; a tab already on the
        // open card (or non-browser) has nothing to suspend.
        suspendItem.isEnabled = tab.surface?.app == .browser
            && tabViewStore?.coordinator(for: tab.surfaceID)?.wkWebView != nil
        menu.addItem(suspendItem)

        return menu
    }

    func showPaneTabContextMenu(group: TabGroup, tabIndex: Int, from view: NSView, event: NSEvent) {
        guard tabIndex >= 0, tabIndex < group.tabs.count else { return }
        let tab = group.tabs[tabIndex]

        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addIdentityHeader(MenuIdentity.tab(tab))
        for item in buildPaneTabMenu(for: tab, in: group).items {
            menu.addItem(item.copy() as! NSMenuItem)
        }

        installMenuHoverHighlight(on: menu)
        group.accentedIndex = tabIndex
        NSMenu.popUpContextMenu(menu, with: event, for: view)
        group.accentedIndex = nil
    }

    /// Background (non-tab) right-click on a pane's tab bar. This is the pane's own
    /// menu: its tab list (when its tab bar is hidden), toolbar size / hide-toolbar,
    /// its current tab's actions, new tab, and the split/close layout actions — all
    /// scoped to this pane's `TabGroup`, so each pane behaves like its own window.
    func showPaneBackgroundMenu(group: TabGroup, from view: NSView, event: NSEvent) {
        let menu = NSMenu()
        // Honor each item's own `isEnabled` (e.g. Close Group disabled at one group);
        // otherwise NSMenu auto-enables any item whose action resolves.
        menu.autoenablesItems = false

        // Panes have no name, so a plain identity header.
        menu.addIdentityHeader(MenuIdentity.group)

        // Tab list, shown only when this pane's tab bar is hidden (mirrors the window
        // drag-strip menu, which surfaces tabs the hidden bar can't).
        if paneToolbarHidden(group) && !group.tabs.isEmpty {
            for (i, tab) in group.tabs.enumerated() {
                let item = NSMenuItem(title: tab.title, action: #selector(paneContextSelectTab(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = ["group": group, "index": i]
                let isSelected = tab.id == group.selectedTabID
                item.image = NSImage(systemSymbolName: isSelected ? "capsule.inset.filled" : "capsule", accessibilityDescription: nil)
                menu.addItem(item)
            }
            menu.addItem(.separator())
        }

        menu.addItem(paneAddTabItem(for: group))
        menu.addItem(.separator())
        menu.addItem(paneToolbarStyleItem(for: group))
        menu.addItem(paneToolbarPositionItem(for: group))
        menu.addItem(paneToolbarToggleItem(for: group))

        if let tab = group.selectedTab {
            menu.addItem(.separator())
            menu.addItem(paneCurrentTabItem(for: tab, in: group))
        }

        menu.addItem(.separator())
        for item in paneLayoutMenuItems(for: group) { menu.addItem(item) }

        installMenuHoverHighlight(on: menu)
        NSMenu.popUpContextMenu(menu, with: event, for: view)
    }

    /// The focused-pane action menu used by the window-level "Current Pane" submenu:
    /// new tab, this pane's toolbar size / visibility, and its split/close actions —
    /// all acting on `group` (the active pane). Kept in sync with the pane's own
    /// tab-bar menu by sharing the same item builders.
    func buildCurrentPaneMenu(for group: TabGroup) -> NSMenu {
        let menu = NSMenu()
        // Keep Close Group's own disabled state (one group left) instead of auto-enabling.
        menu.autoenablesItems = false
        // Panes have no name, so a plain identity header (matches showPaneBackgroundMenu).
        menu.addIdentityHeader(MenuIdentity.group)
        menu.addItem(paneAddTabItem(for: group))
        menu.addItem(.separator())
        menu.addItem(paneToolbarStyleItem(for: group))
        menu.addItem(paneToolbarPositionItem(for: group))
        menu.addItem(paneToolbarToggleItem(for: group))
        menu.addItem(.separator())
        for item in paneLayoutMenuItems(for: group) { menu.addItem(item) }
        return menu
    }

    private func paneAddTabItem(for group: TabGroup) -> NSMenuItem {
        let addItem = NSMenuItem(title: "New Tab", action: #selector(paneContextAddTab(_:)), keyEquivalent: "t")
        addItem.keyEquivalentModifierMask = .command
        addItem.target = self
        addItem.representedObject = ["group": group]
        addItem.image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)
        return addItem
    }

    // MARK: - Per-pane toolbar (chrome)

    /// A non-split window renders its single pane's tab bar in the native titlebar, so
    /// that pane's toolbar *is* the window's toolbar; split panes each own an in-content
    /// tab strip driven by their `TabGroup`. These route a pane's toolbar menu actions to
    /// whichever backing store actually drives that pane's chrome.
    private func paneToolbarHidden(_ group: TabGroup) -> Bool { group.toolbarHidden }

    private func paneToolbarStyle(_ group: TabGroup) -> ToolbarStyle { group.toolbarStyle }

    private func paneToolbarPosition(_ group: TabGroup) -> ToolbarPosition { group.toolbarPosition }

    private func paneToolbarStyleItem(for group: TabGroup) -> NSMenuItem {
        let item = NSMenuItem(title: "Toolbar size", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        let current = paneToolbarStyle(group)
        for style in ToolbarStyle.allCases {
            let mi = NSMenuItem(title: style.rawValue.capitalized, action: #selector(paneContextSetToolbarStyle(_:)), keyEquivalent: "")
            mi.target = self
            mi.representedObject = ["group": group, "value": style.rawValue]
            mi.state = style == current ? .on : .off
            sub.addItem(mi)
        }
        item.submenu = sub
        return item
    }

    private func paneToolbarPositionItem(for group: TabGroup) -> NSMenuItem {
        let item = NSMenuItem(title: "Toolbar position", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        let current = paneToolbarPosition(group)
        // Ordered to mirror the edges going around the pane: left, top, right, bottom.
        let orderedPositions: [ToolbarPosition] = [.left, .top, .right, .bottom]
        for position in orderedPositions {
            let mi = NSMenuItem(title: position.rawValue.capitalized, action: #selector(paneContextSetToolbarPosition(_:)), keyEquivalent: "")
            mi.target = self
            mi.representedObject = ["group": group, "value": position.rawValue]
            mi.state = position == current ? .on : .off
            sub.addItem(mi)
        }
        item.submenu = sub
        return item
    }

    private func paneToolbarToggleItem(for group: TabGroup) -> NSMenuItem {
        let item = NSMenuItem(title: paneToolbarHidden(group) ? "Show toolbar" : "Hide toolbar",
                              action: #selector(paneContextToggleToolbar(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = ["group": group]
        // A pane with two or more tabs must keep its tab bar — hiding it would leave no
        // way to see or switch tabs — so the toggle is unavailable there.
        item.isEnabled = group.tabs.count < 2
        return item
    }

    private func paneCurrentTabItem(for tab: Tab, in group: TabGroup) -> NSMenuItem {
        let item = NSMenuItem(title: "Current tab", action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: "capsule", accessibilityDescription: nil)
        let sub = NSMenu()
        sub.autoenablesItems = false
        sub.addIdentityHeader(MenuIdentity.tab(tab))
        for menuItem in buildPaneTabMenu(for: tab, in: group).items {
            sub.addItem(menuItem.copy() as! NSMenuItem)
        }
        item.submenu = sub
        return item
    }

    /// Split Horizontally / Split Vertically / Wrap in Group / Close Group, targeting `group`.
    func paneLayoutMenuItems(for group: TabGroup) -> [NSMenuItem] {
        let splitH = NSMenuItem(title: "Split Horizontally", action: #selector(paneContextSplitHorizontal(_:)), keyEquivalent: "")
        splitH.target = self
        splitH.representedObject = ["group": group, "previewArea": "pane", "highlightMode": "splitHorizontal"]
        splitH.image = NSImage(systemSymbolName: "rectangle.split.2x1", accessibilityDescription: nil)

        let splitV = NSMenuItem(title: "Split Vertically", action: #selector(paneContextSplitVertical(_:)), keyEquivalent: "")
        splitV.target = self
        splitV.representedObject = ["group": group, "previewArea": "pane", "highlightMode": "splitVertical"]
        splitV.image = NSImage(systemSymbolName: "rectangle.split.1x2", accessibilityDescription: nil)

        // Wrap this whole group inside a new outer group holding it as a single tab, so
        // sibling tabs can be added at the enclosing level.
        let wrap = NSMenuItem(title: "Wrap in Group", action: #selector(paneContextWrapGroup(_:)), keyEquivalent: "")
        wrap.target = self
        wrap.representedObject = ["group": group, "previewArea": "pane"]
        wrap.image = NSImage(systemSymbolName: "square.on.square", accessibilityDescription: nil)

        let close = NSMenuItem(title: "Close Group", action: #selector(paneContextClosePane(_:)), keyEquivalent: "")
        close.target = self
        close.representedObject = ["group": group, "previewArea": "pane"]
        close.image = NSImage(systemSymbolName: "xmark.square", accessibilityDescription: nil)
        close.isEnabled = rootPane.allGroups.count > 1

        return [splitH, splitV, wrap, .separator(), close]
    }

    @objc private func paneContextSplitHorizontal(_ sender: NSMenuItem) {
        guard let group = group(from: sender) else { return }
        splitGroup(group, orientation: .horizontal)
    }

    @objc private func paneContextSplitVertical(_ sender: NSMenuItem) {
        guard let group = group(from: sender) else { return }
        splitGroup(group, orientation: .vertical)
    }

    @objc private func paneContextClosePane(_ sender: NSMenuItem) {
        guard let group = group(from: sender) else { return }
        closeGroup(group)
    }

    @objc private func paneContextWrapGroup(_ sender: NSMenuItem) {
        guard let group = group(from: sender) else { return }
        wrapGroup(group)
    }

    // MARK: - Handlers

    private func group(from sender: NSMenuItem) -> TabGroup? {
        (sender.representedObject as? [String: Any])?["group"] as? TabGroup
    }

    private func tabID(from sender: NSMenuItem) -> UUID? {
        (sender.representedObject as? [String: Any])?["tabID"] as? UUID
    }

    @objc private func paneContextReload(_ sender: NSMenuItem) {
        guard let group = group(from: sender), let id = tabID(from: sender) else { return }
        reloadTab(id: id, in: group)
    }

    @objc private func paneContextReloadFromOrigin(_ sender: NSMenuItem) {
        guard let group = group(from: sender), let id = tabID(from: sender) else { return }
        reloadFromOriginTab(id: id, in: group)
    }

    @objc private func paneContextRecycle(_ sender: NSMenuItem) {
        guard let group = group(from: sender), let id = tabID(from: sender) else { return }
        recycleTab(id: id, in: group)
    }

    @objc private func paneContextEdit(_ sender: NSMenuItem) {
        guard let group = group(from: sender), let id = tabID(from: sender) else { return }
        editTab(id: id, in: group)
    }

    @objc private func paneContextToggleURLBar(_ sender: NSMenuItem) {
        guard let group = group(from: sender), let id = tabID(from: sender),
              let index = group.tabs.firstIndex(where: { $0.id == id }) else { return }
        group.tabs[index].showURLBar.toggle()
    }

    @objc private func paneContextSetStyle(_ sender: NSMenuItem) {
        guard let info = sender.representedObject as? [String: Any],
              let group = info["group"] as? TabGroup,
              let id = info["tabID"] as? UUID,
              let value = info["value"] as? String,
              let index = group.tabs.firstIndex(where: { $0.id == id }) else { return }
        group.tabs[index].styleOverride = value == "inherit" ? nil : value
    }

    @objc private func paneContextClose(_ sender: NSMenuItem) {
        guard let group = group(from: sender), let id = tabID(from: sender) else { return }
        closeTab(id: id, in: group)
    }

    @objc private func paneContextSuspend(_ sender: NSMenuItem) {
        guard let group = group(from: sender), let id = tabID(from: sender) else { return }
        suspendTab(id: id, in: group)
    }

    @objc private func paneContextDetach(_ sender: NSMenuItem) {
        guard let group = group(from: sender), let id = tabID(from: sender) else { return }
        detachTab(id: id, in: group)
    }

    @objc private func paneContextMove(_ sender: NSMenuItem) {
        guard let group = group(from: sender), let id = tabID(from: sender),
              let info = sender.representedObject as? [String: Any],
              let destGroup = info["destGroup"] as? TabGroup,
              let dest = info["destController"] as? WindowController else { return }
        moveTab(id: id, in: group, toGroup: destGroup, in: dest)
    }

    /// A tab group's label in the "Move to ▸" menu: "{N} tabs ({name}, {name}, …)", the
    /// first two tab titles (each trimmed to 30 chars) followed by an ellipsis when more.
    /// The count phrase is localized with proper plural rules (see Localizable.xcstrings).
    static func groupMoveLabel(_ group: TabGroup) -> String {
        let n = group.tabs.count
        let countPhrase = String(localized: "\(n) tabs")
        var names = group.tabs.prefix(2).map { Tab.truncatedTitle($0.title) }.joined(separator: ", ")
        if n > 2 { names += ", …" }
        return names.isEmpty ? countPhrase : "\(countPhrase) (\(names))"
    }

    @objc private func paneContextSplitTabHorizontal(_ sender: NSMenuItem) {
        guard let group = group(from: sender), let id = tabID(from: sender) else { return }
        splitTab(id: id, in: group, orientation: .horizontal)
    }

    @objc private func paneContextSplitTabVertical(_ sender: NSMenuItem) {
        guard let group = group(from: sender), let id = tabID(from: sender) else { return }
        splitTab(id: id, in: group, orientation: .vertical)
    }

    @objc private func paneContextWrapTab(_ sender: NSMenuItem) {
        guard let group = group(from: sender), let id = tabID(from: sender) else { return }
        wrapTab(id: id, in: group)
    }

    @objc private func paneContextUnwrapGroup(_ sender: NSMenuItem) {
        guard let group = group(from: sender) else { return }
        unwrapGroup(group)
    }

    @objc private func paneContextAddTab(_ sender: NSMenuItem) {
        guard let group = group(from: sender) else { return }
        addTab(to: group)
    }

    @objc private func paneContextSelectTab(_ sender: NSMenuItem) {
        guard let info = sender.representedObject as? [String: Any],
              let group = info["group"] as? TabGroup,
              let index = info["index"] as? Int,
              group.tabs.indices.contains(index) else { return }
        activeGroupID = group.id
        group.select(group.tabs[index].id)
    }

    @objc private func paneContextToggleToolbar(_ sender: NSMenuItem) {
        guard let group = group(from: sender) else { return }
        // Never hide the tab bar of a multi-tab pane (see paneToolbarToggleItem).
        guard group.tabs.count < 2 else { return }
        group.toolbarHidden.toggle()
    }

    @objc private func paneContextSetToolbarStyle(_ sender: NSMenuItem) {
        guard let info = sender.representedObject as? [String: Any],
              let group = info["group"] as? TabGroup,
              let raw = info["value"] as? String,
              let style = ToolbarStyle(rawValue: raw) else { return }
        group.toolbarStyle = style
    }

    @objc private func paneContextSetToolbarPosition(_ sender: NSMenuItem) {
        guard let info = sender.representedObject as? [String: Any],
              let group = info["group"] as? TabGroup,
              let raw = info["value"] as? String,
              let position = ToolbarPosition(rawValue: raw) else { return }
        group.toolbarPosition = position
    }
}
