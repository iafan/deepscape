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

extension WindowController {

    // MARK: - Operations

    func addTab(to group: TabGroup) {
        // A blank tab has no committed profile yet; it inherits the window's default when the
        // selector turns it into a browser (see PaneTreeView). So nothing to stamp here.
        let tab = Tab.newTab()
        group.tabs.append(tab)
        group.selectedTabID = tab.id
    }

    /// Open `url` in a new selected browser tab in the active group. Used when another app
    /// hands us a link (default-browser routing), where there's no source tab to anchor to.
    func openURL(_ rawURL: URL) {
        let url = unwrappedForOpen(rawURL)
        let group = activeGroup
        let surface = Surface(content: .browser(.init(currentUrl: url)), profileKind: profile.kind)
        // Default-browser links have historically not been recorded in URL-bar history, so this
        // first load stays a non-user-initiated auto-open.
        openBrowserSurface(surface, url: url, injectScripts: [], profileKind: profile.kind,
                           in: group, at: group.tabs.count, background: false,
                           styleOverride: nil, recordInHistory: false)
    }

    /// Open `url` in a new browser tab next to the tab that currently owns `sourceSurfaceID`
    /// (see `openBrowserTabs`). When `background` is true the tab is inserted but left
    /// unselected; otherwise it's selected and its group made active.
    func openURLInNewTab(_ rawURL: URL, fromSurface sourceSurfaceID: UUID, background: Bool) {
        guard let (group, sourceIndex) = tabLocation(forSurface: sourceSurfaceID) else { return }
        openBrowserTabs([rawURL], in: group, at: sourceIndex + 1, from: group.tabs[sourceIndex],
                        background: background)
    }

    /// Open files dropped on the tab that owns `sourceSurfaceID` — its page, a cover over it, or
    /// a blank tab's selector — in new tabs right after it, selecting the first.
    func openFilesInNewTabs(_ files: [URL], fromSurface sourceSurfaceID: UUID) {
        guard let (group, sourceIndex) = tabLocation(forSurface: sourceSurfaceID) else { return }
        openBrowserTabs(files, in: group, at: sourceIndex + 1, from: group.tabs[sourceIndex],
                        background: false)
    }

    /// Open `urls` as browser tabs in `group` from `index` on, in order. Unless `background`,
    /// the first is selected and its group made active; the rest open behind it. They take
    /// `source`'s inject scripts and theme override, and its profile — so a private tab's links
    /// stay private — unless `source` is a blank tab, which has no profile of its own yet (see
    /// `chooseNewTab`). With no source (a drop on a tab bar) or a blank one, they take the
    /// window's profile.
    func openBrowserTabs(_ urls: [URL], in group: TabGroup, at index: Int, from source: Tab?,
                         background: Bool) {
        let injectScripts = source?.surface?.browser?.injectScripts ?? []
        let sourceProfile = source?.surface.flatMap { $0.app == .new ? nil : $0.profileKind }
        let profileKind = sourceProfile ?? profile.kind
        for (offset, rawURL) in urls.enumerated() {
            let url = unwrappedForOpen(rawURL)
            // Opening in a new tab is navigation, not an explicit seed — record it as the live
            // location so `initialUrl` stays unset (matches the tab type selector). With no
            // seed, auto-open doesn't apply, so the tab loads immediately (no open card).
            let surface = Surface(content: .browser(.init(currentUrl: url, injectScripts: injectScripts)),
                                  profileKind: profileKind)
            // An explicit open (like a same-tab link click), so its first load is recorded in
            // history — unlike a config seed or restored tab.
            openBrowserSurface(surface, url: url, injectScripts: injectScripts,
                               profileKind: profileKind, in: group, at: index + offset,
                               background: background || offset > 0,
                               styleOverride: source?.styleOverride, recordInHistory: true)
        }
    }

    /// Follow a link-wrapper's redirector to its real destination before opening, so the tab
    /// (and any silent-redirect probe) sees the real URL — see `TrackingURLUnwrapper`. Returns
    /// the input unchanged when it isn't a wrapper. Shared by `openURL` and `openBrowserTabs`.
    private func unwrappedForOpen(_ rawURL: URL) -> URL {
        let url = TrackingURLUnwrapper.unwrap(rawURL) ?? rawURL
        if url != rawURL {
            sessionLog("WindowController: unwrapped tracking URL \(rawURL.absoluteString) → \(url.absoluteString)")
        }
        return url
    }

    /// Insert a browser tab for `surface` at `index` in `group` — but first, if `url` matches a
    /// silent-redirect pattern, load it off-screen and hand off to its app scheme instead (see
    /// `SilentRedirectProber`). Only when the probe finds no app handoff does the tab appear,
    /// reusing the already-loaded surface. Shared by `openURL` and `openBrowserTabs`.
    private func openBrowserSurface(_ surface: Surface, url: URL, injectScripts: [URL],
                                    profileKind: ProfileKind, in group: TabGroup, at index: Int,
                                    background: Bool, styleOverride: String?, recordInHistory: Bool) {
        let groupID = group.id
        // Re-resolve the group at insert time: a probe may resolve after the tab tree changed
        // (window closed, group removed), in which case the link is dropped rather than crashing.
        let insert: () -> Void = { [weak self] in
            guard let self,
                  let group = self.rootPane.allGroups.first(where: { $0.id == groupID }) else { return }
            let title = url.isFileURL ? url.lastPathComponent
                : url.port.map { "\(url.host ?? "New Tab"):\($0)" } ?? url.host ?? "New Tab"
            let tab = Tab(title: title, surface: surface, styleOverride: styleOverride)
            group.tabs.insert(tab, at: min(index, group.tabs.count))
            guard !background else {
                if AppSettings.shared.loadBackgroundTabs.boolValue { self.loadPage(ofSurface: surface.id) }
                return
            }
            group.selectedTabID = tab.id
            self.activeGroupID = group.id
        }

        if SilentRedirectProber.shouldProbe(url) {
            let profile = ProfileManager.shared.profile(for: profileKind)
            tabViewStore?.silentRedirectProber.probe(surface: surface, injectScripts: injectScripts,
                                                     profile: profile, userInitiated: recordInHistory,
                                                     onNoHandoff: insert)
        } else {
            if recordInHistory { tabViewStore?.markUserInitiatedInitialLoad(surface.id) }
            insert()
        }
    }

    /// Adopt a popup's already-live tab (`window.open()`). With an explicit requested size it
    /// opens as its own window (auth dialogs, "open in new window"); otherwise it lands as a
    /// tab next to the opener, selected unless `background`. The tab keeps its surface id, so the
    /// shared registry reuses its live web view — no reload, `window.opener` stays wired.
    func adoptPopupTab(_ tab: Tab, fromSurface sourceSurfaceID: UUID, asNewWindow: Bool,
                       features: WKWindowFeatures, background: Bool) {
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
            // A JS popup window opens chrome-free by default — hide the tab bar so it reads
            // as a bare popup, not a full Deepscape window. It stays revealable from the
            // window menu, and grows back automatically if a second tab lands here.
            // Inherit the opener's profile so the popup window keeps the same one (a privacy
            // popup stays privacy): its web view already adopted the opener's store, and this
            // makes any further tabs, the badge, and restore-exclusion agree.
            let win = WindowManager.shared.createWindow(liveTab: tab, frame: initial,
                                                        toolbarHidden: true, profile: profile)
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
        if background {
            if let surfaceID = tab.surfaceID, let view = SurfaceRegistry.shared.view(for: surfaceID) {
                sizeHiddenPage(view, in: group)
            }
            return
        }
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
        guard let (group, index) = tabLocation(forSurface: surfaceID) else { return }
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
        guard let (group, i) = tabLocation(forSurface: surfaceID),
              group.tabs[i].autoTitle, group.tabs[i].title != title else { return }
        group.tabs[i].title = title
    }

    /// Save args a plugin app asked to keep for its surface's tab, just as the Edit dialog's
    /// submit does — so the app gets them echoed back as the stdin `args` event, confirming
    /// the save. Ignored unless the tab runs that app, so one app can't rewrite another's tab.
    func applyPluginArgs(_ args: [String: String], app: String, forSurface surfaceID: UUID) {
        guard let (group, i) = tabLocation(forSurface: surfaceID) else { return }
        guard case .plugin(let name) = group.tabs[i].surface?.app, name == app else {
            sessionLog("WindowController: args from \(app) ignored — surface \(surfaceID.uuidString.prefix(4)) isn't its tab")
            return
        }
        sessionLog("WindowController: save plugin tab [\(group.tabs[i].title)] args=\(args)")
        group.tabs[i].updateSurface { $0.args = args }
    }

    /// Auto-reveal a browser tab's URL bar when its live page has navigated away from the
    /// tab's initial (seed) URL — e.g. a login/redirect landed somewhere other than the
    /// configured URL — so the user can see and correct where they are. One-directional:
    /// it only shows the bar; the user hides it manually from the tab menu.
    func revealURLBarIfNavigatedAway(forSurface surfaceID: UUID, liveURL: URL?) {
        guard let liveURL, let (group, i) = tabLocation(forSurface: surfaceID),
              !group.tabs[i].showURLBar else { return }
        // No explicit seed → the tab has no "home" to match, so any live URL counts as
        // navigated-away. Otherwise show only on a meaningful difference from the seed.
        let initialUrl = group.tabs[i].surface?.browser?.initialUrl
        guard initialUrl == nil || liveURL != initialUrl else { return }
        group.tabs[i].showURLBar = true
    }

    func reloadTab(id tabID: UUID, in group: TabGroup) {
        guard let tab = group.tabs.first(where: { $0.id == tabID }) else { return }
        group.selectedTabID = tabID
        tabViewStore?.reloadView(for: tab, projectDir: initialDir)
    }

    func reloadFromOriginTab(id tabID: UUID, in group: TabGroup) {
        guard let tab = group.tabs.first(where: { $0.id == tabID }) else { return }
        group.selectedTabID = tabID
        tabViewStore?.reloadView(for: tab, projectDir: initialDir, fromOrigin: true)
    }

    func stopLoadingTab(id tabID: UUID, in group: TabGroup) {
        guard let tab = group.tabs.first(where: { $0.id == tabID }) else { return }
        tabViewStore?.stopLoading(for: tab)
    }

    /// Zoom the active pane's selected tab. Only the model changes here; the tab's sync puts
    /// the new factor on its live view (`TabViewStore.applyZoom`).
    func zoomSelectedTab(_ step: ZoomStep) {
        let group = activeGroup
        guard let i = group.tabs.firstIndex(where: { $0.id == group.selectedTabID }),
              let app = group.tabs[i].surface?.app, app.isZoomable else { return }
        group.tabs[i].updateSurface { $0.zoom = step.applied(to: $0.zoom, for: app) }
    }

    func recycleTab(id tabID: UUID, in group: TabGroup) {
        guard let tab = group.tabs.first(where: { $0.id == tabID }) else { return }
        group.selectedTabID = tabID
        tabViewStore?.recycleView(for: tab, projectDir: initialDir)
    }

    func suspendTab(id tabID: UUID, in group: TabGroup) {
        guard let index = group.tabs.firstIndex(where: { $0.id == tabID }) else { return }
        suspendTab(at: index, in: group, reason: .manual)
    }

    /// Suspend the tab owning `surfaceID` for `reason` — `MemoryGuard`'s entry point, which
    /// speaks surface ids. False when no tab here owns it or its web view couldn't be torn down.
    @discardableResult
    func suspendSurfaceTab(_ surfaceID: UUID, reason: TabSuspension) -> Bool {
        guard let (group, index) = tabLocation(forSurface: surfaceID) else { return false }
        return suspendTab(at: index, in: group, reason: reason)
    }

    /// Open the tab owning `surfaceID` from its "Enter to open" card — a browser tab with
    /// auto-open off, or a suspended tab — by clearing what holds it back (`Tab.awaitsOpen`).
    /// The page is built on the resulting sync (`TabViewStore.syncWebHost`), restoring a
    /// suspended browser tab's stashed session state.
    func openWaitingTab(_ surfaceID: UUID) {
        guard let (group, index) = tabLocation(forSurface: surfaceID) else { return }
        sessionLog("WindowController: opening waiting tab \(group.tabs[index].displayTitle)")
        group.tabs[index].suspension = nil
        group.tabs[index].updateSurface {
            $0.browser?.startOpened = true
            $0.needsApproval = false
        }
    }

    /// Load the page of the browser tab owning `surfaceID` without selecting the tab, which is
    /// what otherwise loads it: opens it from its card if it waits on one, and builds its page at
    /// its pane's size. No-op for a page that's loaded.
    func loadPage(ofSurface surfaceID: UUID) {
        guard let (group, index) = tabLocation(forSurface: surfaceID), let tabViewStore else { return }
        if group.tabs[index].awaitsOpen { openWaitingTab(surfaceID) }
        let tab = group.tabs[index]
        let view = tabViewStore.view(for: tab, projectDir: initialDir)
        sizeHiddenPage(view, in: group)
        tabViewStore.updateView(for: tab, projectDir: initialDir)
    }

    /// Build the page of a browser tab that has none, for a program to take to `url`. Returns whether
    /// it's on its way there: a tab with no address of its own starts at `url`, while any other
    /// starts where it would, which brings back a suspended tab's history.
    func startPage(ofSurface surfaceID: UUID, at url: URL) -> Bool {
        guard let (group, index) = tabLocation(forSurface: surfaceID) else { return false }
        let isBlank = group.tabs[index].surface?.browserURL == nil && group.tabs[index].suspension == nil
        if isBlank { group.tabs[index].updateSurface { $0.browser?.currentUrl = url } }
        loadPage(ofSurface: surfaceID)
        return isBlank
    }

    /// Give a page that was never shown its pane's size: without one it lays out at 0×0, where
    /// nothing can be drawn or clicked.
    private func sizeHiddenPage(_ view: NSView, in group: TabGroup) {
        guard view.window == nil, view.frame.isEmpty else { return }
        // A group that was never on screen has no measured pane; the window's size is close.
        let pane = group.contentFrameInWindow.size
        view.setFrameSize(pane == .zero ? window?.contentView?.bounds.size ?? pane : pane)
        view.layoutSubtreeIfNeeded()
    }

    /// Carry out a pick on the blank tab owning `surfaceID` (its selector, `NewTabHostView`).
    /// An auto-managed title ("New Tab") is cleared: the tab then shows the kind's default
    /// label via `Tab.displayTitle`, and a browser tab re-labels itself from its page as it
    /// navigates (see `applyAutoTitle`) instead of staying stuck on "Browser". A title the
    /// user gave the blank tab is kept. Choosing Browser, or pasting a URL or text, commits the
    /// tab to the window's default profile, so a browser tab born in a privacy window is private
    /// (and stays private if moved). An app with a required setting has nothing to show without
    /// it, so its Edit dialog opens right away; cancelling leaves the app tab as it is.
    func chooseNewTab(_ choice: NewTabChoice, forSurface surfaceID: UUID) {
        guard let (group, index) = tabLocation(forSurface: surfaceID) else { return }
        switch choice {
        case .browser:
            fillBlankTabWithBrowser(at: index, in: group)
        case .terminal:
            fillBlankTab(at: index, in: group) { $0.app = .terminal }
        case .app(let name):
            fillBlankTab(at: index, in: group) { $0.app = .plugin(name) }
            let properties = PluginManager.shared.properties(appName: name, projectDir: initialDir)
            if properties.contains(where: { $0.required == true }) {
                let tabID = group.tabs[index].id
                // Deferred past the search field's key or click handling that made the pick.
                DispatchQueue.main.async { [weak self] in self?.editTab(id: tabID, in: group) }
            }
        case .layout(let name):
            openReusableLayout(at: LayoutLibrary.file(named: name), in: group)
        case .loadLayout:
            importTabLayout(in: group)
        case .paste:
            let pasteboard = NSPasteboard.general
            if let url = pasteboard.browsableURL {
                // Like an address typed into a fresh tab (`BrowserURLBar.onCreateSurface`): the live
                // location rather than a seed, and a first load that belongs in history.
                tabViewStore?.markUserInitiatedInitialLoad(surfaceID)
                fillBlankTabWithBrowser(at: index, in: group, currentUrl: url)
            } else if pasteboard.looksLikeLayout {
                pasteTabLayout(in: group)
            } else if let text = pasteboard.searchText {
                // Left for the user to submit, since the paste may be a mistake.
                SurfaceRegistry.shared.addressField(for: surfaceID).prefill(text)
                fillBlankTabWithBrowser(at: index, in: group)
            } else {
                LayoutErrorDialog.showNothingToPaste(on: window)
            }
        }
    }

    /// Turn the blank tab at `index` into a browser of the window's default profile, showing
    /// `currentUrl` or, without one, the address field.
    private func fillBlankTabWithBrowser(at index: Int, in group: TabGroup, currentUrl: URL? = nil) {
        let profileKind = profile.kind
        fillBlankTab(at: index, in: group) {
            $0.profileKind = profileKind
            $0.app = .browser
            $0.browser?.currentUrl = currentUrl
        }
    }

    /// Turn the blank tab at `index` into the kind `change` sets, clearing its auto-managed title.
    private func fillBlankTab(at index: Int, in group: TabGroup, _ change: (inout Surface) -> Void) {
        if group.tabs[index].autoTitle { group.tabs[index].title = "" }
        group.tabs[index].updateSurface(change)
    }

    /// Recycle the tab owning `surfaceID` in place (the memory-limit banner's Recycle action),
    /// without selecting it — mirrors `suspendSurfaceTab`.
    func recycleSurfaceTab(_ surfaceID: UUID) {
        guard let (group, index) = tabLocation(forSurface: surfaceID) else { return }
        tabViewStore?.recycleView(for: group.tabs[index], projectDir: initialDir)
    }

    /// Suspend the tab at `index` where it sits (background tabs included) without pulling
    /// focus to its card, recording `reason` only if the web view was actually torn down.
    @discardableResult
    private func suspendTab(at index: Int, in group: TabGroup, reason: TabSuspension) -> Bool {
        guard tabViewStore?.suspendView(for: group.tabs[index], projectDir: initialDir) == true else { return false }
        group.tabs[index].suspension = reason
        return true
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
        sessionLog("detachTab: [\(tab.title)] surfaceID=\(tab.surfaceID?.uuidString.prefix(4) ?? "nil") into a new window")

        // Inherit this window's default profile, so detaching a privacy tab yields a privacy
        // window (matching badge, new-tab profile, and restore-exclusion).
        _ = WindowManager.shared.createWindow(liveTab: tab, frame: frame, profile: profile)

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
    /// a placeholder in its place. An already-detached tab does not detach again: on the
    /// placeholder side this just re-focuses the detached window, and on the detached content
    /// side (already its own window) it is a no-op — otherwise repeated presses would chain a
    /// series of proxy windows each pointing at the next. The detached tab and the placeholder
    /// share a `detachLinkID` token so the two sides can find each other for Show / Bring back
    /// (and so the link round-trips through the session). Content is never lost: the new window
    /// references the live surfaces before the source pane is swapped (mirrors `detachTab`).
    func focusDetachActiveTab() {
        // Drop any dangling link first (its counterpart may have been closed), so a stale
        // link on the active tab can't be mistaken for an active pairing and block detaching.
        Self.reconcileDetachLinks()
        let group = activeGroup
        guard let selectedID = group.selectedTabID,
              let index = group.tabs.firstIndex(where: { $0.id == selectedID }) else { return }
        let source = group.tabs[index]

        // Already part of a live detach pairing (either side) — don't detach again, or repeated
        // presses would chain a series of proxy windows each pointing at the next. Post-reconcile
        // only genuine links remain: on the placeholder re-focus the detached window; on the
        // detached content (already its own window) do nothing.
        if let link = source.detachLinkID {
            if source.isDetachedPlaceholder { showDetachedContent(linkID: link) }
            return
        }

        let link = UUID()
        sessionLog("focusDetachActiveTab: [\(source.title)] link=\(link.uuidString.prefix(4))")
        // The detached tab keeps the source's live content, title, and style.
        let detached = Tab(title: source.title, autoTitle: source.autoTitle,
                           styleOverride: source.styleOverride, detachLinkID: link,
                           claims: source.claims, pane: source.pane)
        // Open the detached window first (referencing the live surfaces) before swapping the
        // source pane, so the surfaces are never unreferenced in between. Centered at the
        // configured detached-window size (see `focusWindowFrame`).
        _ = WindowManager.shared.createWindow(liveTab: detached, frame: focusWindowFrame(), profile: profile)

        // Replace the source tab's content in place with the placeholder — same tab id,
        // position, and title, so only the content changes.
        var placeholder = source
        placeholder.pane = .surface(Surface(content: .detachedPlaceholder))
        placeholder.detachLinkID = link
        placeholder.claims = TabClaims()
        group.tabs[index] = placeholder

        commitLayoutChange()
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
        sessionLog("bringBackDetachedContent: link=\(linkID.uuidString.prefix(4)) [\(content.title)]")

        // Restore into the placeholder tab first (placeholder window now references surfaces).
        var restored = pGroup.tabs[pIndex]
        restored.pane = content.pane
        restored.title = content.title
        restored.autoTitle = content.autoTitle
        restored.styleOverride = content.styleOverride
        restored.claims = content.claims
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
            c.commitLayoutChange()
        }
        pController.activeGroupID = pGroup.id
        pGroup.selectedTabID = restored.id
        pController.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        SessionManager.shared.markDirty()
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
                restored.claims = tab.claims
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

    /// Clear detach links that no longer have a live counterpart. A `detachLinkID` is only
    /// meaningful as one half of a live pair (placeholder ⇄ detached content); if the other
    /// half is gone — its pane or window was closed, or the tab was moved back by hand — the
    /// survivor's link is dangling and must be dropped so it isn't treated as still-detached
    /// (which would block re-detaching it or chain proxy windows). A detached-content survivor
    /// simply becomes a normal tab; a placeholder survivor (its content destroyed) reverts to a
    /// blank tab, since a placeholder with no content is an inert dead-end card.
    ///
    /// Call only from user-driven restructures (close, detach) — never from config apply /
    /// session restore, where a cross-window counterpart may not be rebuilt yet and a valid
    /// link would be wrongly severed.
    static func reconcileDetachLinks() {
        for controller in WindowController.allControllers {
            for group in controller.rootPane.allGroups {
                var changed = false
                for i in group.tabs.indices {
                    guard let link = group.tabs[i].detachLinkID else { continue }
                    let isPlaceholder = group.tabs[i].isDetachedPlaceholder
                    // The counterpart is the opposite side of the pair.
                    if findDetachedTab(linkID: link, placeholder: !isPlaceholder) != nil { continue }
                    if isPlaceholder {
                        group.tabs[i].pane = .surface(Surface(content: .new))
                    }
                    group.tabs[i].detachLinkID = nil
                    changed = true
                }
                if changed {
                    controller.observeGroups()
                    controller.rootPaneToken = UUID()
                }
            }
        }
    }

    /// A centered frame sized at the configured percentage of the active screen (`zoomSize`,
    /// shown as Settings → Detached Window → Size) — the "focused" placement for a detached
    /// window.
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
    /// Moving a tab into a group nested inside it does nothing (see `Tab.contains`).
    func moveTab(id tabID: UUID, in group: TabGroup, toGroup destGroup: TabGroup,
                 in destination: WindowController, at destIndex: Int? = nil) {
        guard let index = group.tabs.firstIndex(where: { $0.id == tabID }),
              !group.tabs[index].contains(destGroup) else { return }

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
        sessionLog("moveTab: [\(tab.title)] surfaceID=\(tab.surfaceID?.uuidString.prefix(4) ?? "nil") into \(destination === self ? "same" : "another") window's group at \(destIndex.map(String.init) ?? "end") wasSelected=\(wasSelected)")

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

    /// `replacingLastTab: false` never leaves a New Tab behind, for a tab taken out of the window
    /// rather than closed by the user (an app's owned pane being hidden — see `OwnedPane`).
    func closeTab(id tabID: UUID, in group: TabGroup, replacingLastTab: Bool = true) {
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
        LayoutSync.shared.flush([closing])
        let wasSelected = tabID == group.selectedTabID
        SurfaceRegistry.shared.closeView(for: group.tabs[index].surfaceID)
        group.tabs.remove(at: index)
        if group.tabs.isEmpty {
            // Closing the last content tab drops back to a fresh New Tab when "keep the window
            // open on last tab close" is on; that New Tab can then be closed to close the
            // window. With the setting off — or when closing a New Tab itself, which never
            // spawns a replacement — the empty group collapses (a split pane) or, if it was the
            // only pane, the window closes. A group that is a container tab's own pane
            // always goes through `closeGroup`, which turns that tab into a New Tab — a New Tab
            // inside the group would leave a group level wrapping nothing but the selector.
            let keepOpen = replacingLastTab && !closing.isNewTab
                && AppSettings.shared.replaceLastTabWithNewTab.boolValue
                && !isTabPaneGroup(group)
            if keepOpen {
                addTab(to: group)
            } else if rootPane.allGroups.count > 1 {
                closeGroup(group)
            } else {
                window?.close()
            }
        } else if wasSelected {
            group.selectedTabID = group.tabs[max(index - 1, 0)].id
        }
        // Closing a placeholder just dissolves the pairing: the detached content stays put as
        // an ordinary standalone tab. Reconcile after removal so the now-orphaned content link
        // is dropped. (A detached-content tab was already handled by bringBack above.)
        if closing.isDetachedPlaceholder { Self.reconcileDetachLinks() }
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

        // A pane a page opened by name (see `NamedTarget`) can be released from that page, so
        // its links stop navigating it.
        if tab.surface?.target != nil {
            let unlinkItem = NSMenuItem(title: "Unlink from Opener", action: #selector(paneContextUnlinkTarget(_:)), keyEquivalent: "")
            unlinkItem.target = self
            unlinkItem.representedObject = info()
            unlinkItem.image = NSImage(systemSymbolName: "scissors", accessibilityDescription: nil)
            menu.addItem(unlinkItem)
        }

        menu.addItem(.separator())
        // Split the tab, or its group when the split needs no tab around it (see
        // `splitDividesGroup`). Only for a single-surface tab: an already-subdivided one is
        // split further via its sub-panes' own menus.
        if tab.surface != nil {
            let splitArea = splitDividesGroup(tab, in: group) ? "pane" : "content"
            let splitH = NSMenuItem(title: "Split Horizontally", action: #selector(paneContextSplitTabHorizontal(_:)), keyEquivalent: "")
            splitH.target = self
            splitH.representedObject = info(["previewArea": splitArea, "highlightMode": "splitHorizontal"])
            splitH.image = NSImage(systemSymbolName: "rectangle.split.2x1", accessibilityDescription: nil)
            menu.addItem(splitH)

            let splitV = NSMenuItem(title: "Split Vertically", action: #selector(paneContextSplitTabVertical(_:)), keyEquivalent: "")
            splitV.target = self
            splitV.representedObject = info(["previewArea": splitArea, "highlightMode": "splitVertical"])
            splitV.image = NSImage(systemSymbolName: "rectangle.split.1x2", accessibilityDescription: nil)
            menu.addItem(splitV)
        }
        menu.addItem(paneWrapTabItem(info(["previewArea": "content"])))
        if canUnwrapGroup(group) { menu.addItem(paneUnwrapItem(for: group)) }
        menu.addItem(.separator())

        let duplicateItem = NSMenuItem(title: "Duplicate", action: #selector(paneContextDuplicate(_:)), keyEquivalent: "")
        duplicateItem.target = self
        duplicateItem.representedObject = info()
        duplicateItem.image = NSImage(systemSymbolName: "rectangle.on.rectangle", accessibilityDescription: nil)
        menu.addItem(duplicateItem)
        menu.addItem(tabLayoutItem(for: tab, in: group, info()))

        let closeItem = NSMenuItem(title: "Close Tab", action: #selector(paneContextClose(_:)), keyEquivalent: "")
        closeItem.target = self
        closeItem.representedObject = info(["previewArea": "content"])
        closeItem.image = NSImage(systemSymbolName: "xmark.rectangle", accessibilityDescription: nil)
        closeItem.keyEquivalentModifierMask = []   // base item; Control reveals "Suspend Tab"
        menu.addItem(closeItem)

        let suspendItem = NSMenuItem(title: "Suspend Tab", action: #selector(paneContextSuspend(_:)), keyEquivalent: "")
        suspendItem.target = self
        suspendItem.representedObject = info()
        suspendItem.image = NSImage(systemSymbolName: "moon.zzz", accessibilityDescription: nil)
        suspendItem.isAlternate = true
        suspendItem.keyEquivalentModifierMask = .control
        // Only a live web-backed (browser or app) tab has a web view worth tearing down; a tab
        // already on the open card (or a terminal) has nothing to suspend.
        suspendItem.isEnabled = tabViewStore?.coordinator(for: tab.surfaceID)?.wkWebView != nil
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
    /// the current split's and tab's actions, new tab, and the split/close layout actions — all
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
                let item = NSMenuItem(title: tab.displayTitle, action: #selector(paneContextSelectTab(_:)), keyEquivalent: "")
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
        if let toggle = paneToolbarToggleItem(for: group) { menu.addItem(toggle) }

        let currentSplit = currentSplitItem(for: group)
        if currentSplit != nil || group.selectedTab != nil { menu.addItem(.separator()) }
        if let currentSplit { menu.addItem(currentSplit) }
        if let tab = group.selectedTab { menu.addItem(paneCurrentTabItem(for: tab, in: group)) }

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
        if let toggle = paneToolbarToggleItem(for: group) { menu.addItem(toggle) }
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

    /// Show / Hide toolbar. nil for a group that can be unwrapped instead: hiding its bar would
    /// leave a level nobody can see, with nothing to right-click to bring it back. One already
    /// hidden (saved that way) can still be shown.
    private func paneToolbarToggleItem(for group: TabGroup) -> NSMenuItem? {
        if canUnwrapGroup(group) && !paneToolbarHidden(group) { return nil }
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

    /// The tab menu's Wrap Content in Group: wraps the tab's content (a surface or a layout) into
    /// a nested group with one tab, giving the tab its own inner tab bar so it can hold several
    /// tabs of its own. `info` is the tab item's represented object.
    private func paneWrapTabItem(_ info: [String: Any]) -> NSMenuItem {
        let item = NSMenuItem(title: "Wrap Content in Group", action: #selector(paneContextWrapTab(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = info
        item.image = NSImage(systemSymbolName: "square.on.square", accessibilityDescription: nil)
        return item
    }

    /// Unwrap Group, for a group that is a removable level (see `canUnwrapGroup`).
    private func paneUnwrapItem(for group: TabGroup) -> NSMenuItem {
        let item = NSMenuItem(title: "Unwrap Group", action: #selector(paneContextUnwrapGroup(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = ["group": group, "previewArea": "pane"]
        item.image = NSImage(systemSymbolName: "arrow.up.forward.square", accessibilityDescription: nil)
        return item
    }

    /// Split Horizontally / Split Vertically / Wrap in Group / Unwrap Group (when it applies) /
    /// Close Group, targeting `group`.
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

        let unwrap = canUnwrapGroup(group) ? [paneUnwrapItem(for: group)] : []
        return [splitH, splitV, wrap] + unwrap + [.separator(), close]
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
        requestCloseGroup(group)
    }

    @objc private func paneContextWrapGroup(_ sender: NSMenuItem) {
        guard let group = group(from: sender) else { return }
        wrapGroup(group)
    }

    // MARK: - Handlers

    func group(from sender: NSMenuItem) -> TabGroup? {
        (sender.representedObject as? [String: Any])?["group"] as? TabGroup
    }

    func tabID(from sender: NSMenuItem) -> UUID? {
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

    @objc private func paneContextUnlinkTarget(_ sender: NSMenuItem) {
        guard let group = group(from: sender), let id = tabID(from: sender) else { return }
        unlinkTarget(tabID: id, in: group)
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
        requestCloseTab(id: id, in: group)
    }

    @objc private func paneContextSuspend(_ sender: NSMenuItem) {
        guard let group = group(from: sender), let id = tabID(from: sender) else { return }
        suspendTab(id: id, in: group)
    }

    @objc private func paneContextDuplicate(_ sender: NSMenuItem) {
        guard let group = group(from: sender), let id = tabID(from: sender) else { return }
        duplicateTab(id: id, in: group)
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
