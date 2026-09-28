//
//  TabViewStore.swift
//  Deepscape
//

import AppKit
import WebKit

/// How a tab notification is routed beyond the defaults (`TabNotificationOptions()`).
struct TabNotificationOptions {
    /// Skip the active-tab check (`notifications.allowWhenActive`): the notification is about
    /// the tab in view — `MemoryGuard`'s memory-limit warning. Still honors
    /// `notifications.useSystem` and the macOS authorization.
    var urgent = false
    /// A `UNNotificationCategory` identifier giving the banner action buttons, handled in
    /// `SystemNotificationForwarder`.
    var category: String?
    /// Coalesces banners: a newer one with the same tag replaces the older (the web `tag`).
    var tag: String?
}

/// Per-window facade over the app-level `SurfaceRegistry`. Lazily creates persistent
/// tab views (WKWebView / terminal surfaces) so they survive tab switches without being
/// destroyed and recreated, and carries the per-window context — project directory, app
/// overrides, and notification routing — that surface creation and search need. One
/// instance per window, held as @State in ContentView; all instances share the one
/// `SurfaceRegistry.shared` heap, so a surface's live view is reachable from any window.
///
/// The facade operates on *surface* tabs — a `Tab` whose `pane` is `.surface`. A
/// subdivided tab (`.split`) has no surface of its own; its descendant leaf tabs each
/// own one. Everything is keyed by the **surface's stable id** (`Surface.id`), not the
/// owning tab's id: a surface keeps its id as it moves between tabs (split/collapse, and
/// later cross-window moves), so its live view is never recreated by the move.
/// See docs/internal/surface-registry-plan.md.
class TabViewStore {
    /// The shared heap. All storage lives here so surfaces outlive any one window.
    private let reg = SurfaceRegistry.shared

    /// Window-level state, kept in sync by ContentView.
    var projectDir: String?
    var appOverrides: [String: AppOverride]?

    /// Loads app-handoff links (Slack/Zoom/…) off-screen to open the target app directly,
    /// skipping the throwaway web page and prompt. Owns its probe surfaces (see the type).
    lazy var silentRedirectProber = SilentRedirectProber(store: self)

    var onTabNotification: ((_ surfaceID: UUID, _ title: String, _ body: String, _ transient: Bool,
                             _ web: WebNotificationMeta?, _ options: TabNotificationOptions) -> Void)?

    /// A surface raised a JS dialog (alert / confirm / prompt). The host rings the owning tab
    /// when it isn't the one in view (a background tab or a backgrounded window), so a waiting
    /// dialog is visible before you switch to it. Rings only — no system banner.
    var onTabDialog: ((_ surfaceID: UUID) -> Void)?

    /// A browser surface asked to open `url` in a new tab (new-window link, middle-/command-
    /// click). Routed through `SurfaceRegistry` so it reaches the window that currently hosts
    /// the source surface; the host installs this to insert the tab next to the source.
    /// `background` leaves the tab unselected (middle-/command-click).
    var onOpenNewTab: ((_ sourceSurfaceID: UUID, _ url: URL, _ background: Bool) -> Void)?

    /// A browser surface reported a new auto-title (page title, or URL sans scheme). Routed
    /// through `SurfaceRegistry` to the window currently hosting the surface, which relabels
    /// the owning tab — but only if that tab's title is still auto-managed.
    var onAutoTitle: ((_ surfaceID: UUID, _ title: String) -> Void)?

    /// A browser surface's live URL changed. Routed through `SurfaceRegistry` to the hosting
    /// window, which reveals the tab's URL bar when the page has navigated away from its
    /// initial (seed) URL.
    var onLiveURL: ((_ surfaceID: UUID, _ url: URL?) -> Void)?

    func view(for tab: Tab, projectDir: String?) -> NSView {
        // Only surface tabs have a view; a subdivided tab renders its sub-panes.
        guard case .surface(let surface) = tab.pane else { return NSView() }
        let key = surface.id
        // A closed surface must not be resurrected by a stale render of a pane being torn
        // down. Return a throwaway blank view without creating/caching a real surface.
        // Closed (don't flash during teardown) or suspended (torn down deliberately — a stale
        // reassert / transitional render must not rebuild it behind the open card): blank.
        if reg.isClosedOrSuspended(key) { return NSView() }
        if let cached = reg.cachedSurfaces[key] {
            // App type changed — destroy the stale view so we recreate below.
            if cached.app != surface.app {
                sessionLog("TabViewStore: app changed for \(tab.title) from \(cached.app) to \(surface.app), recreating view")
                reg.removeView(for: key)
            }
            // Browser gained a URL (address typed into a fresh tab's URL bar) — replace the bare NSView with a WKWebView.
            else if surface.app == .browser, cached.browserURL == nil, surface.browserURL != nil {
                sessionLog("TabViewStore: browser tab \(tab.title) gained URL, recreating view")
                reg.removeView(for: key)
            }
        }
        if let existing = reg.views[key] { return existing }
        let view = createView(surfaceID: key, title: tab.title, surface: surface, projectDir: projectDir)
        reg.views[key] = view
        reg.cachedSurfaces[key] = surface
        sessionLog("TabViewStore: view(for:) CREATE \(key.uuidString.prefix(4)) [\(tab.title)] app=\(surface.app) \(type(of: view)) — registry total \(reg.views.count)")
        return view
    }

    func coordinator(for surfaceID: UUID?) -> WebView.Coordinator? {
        guard let surfaceID else { return nil }
        return reg.coordinators[surfaceID]
    }

    /// The live terminal view for a surface, if it currently hosts one. Lets layout
    /// serialization read the shell's current working directory.
    func terminalContainer(for surfaceID: UUID?) -> TerminalContainer? {
        guard let surfaceID else { return nil }
        return reg.views[surfaceID] as? TerminalContainer
    }

    /// Whether a browser surface's web view has already been created (its coordinator
    /// exists). Used to seed the "open card" gate so a tab that was already opened — or
    /// auto-opens — shows the live web view rather than the card.
    func hasBrowserView(for surfaceID: UUID?) -> Bool {
        guard let surfaceID else { return false }
        return reg.coordinators[surfaceID] != nil
    }

    /// Start a manual terminal's command on demand (from the run card). No-op if the
    /// surface isn't a terminal or is already running.
    func startTerminal(for surfaceID: UUID?) {
        guard let surfaceID, let container = reg.views[surfaceID] as? TerminalContainer,
              !container.hasSurface else { return }
        container.start()
    }

    /// Make the appropriate responder (WKWebView or TerminalContainer) first responder.
    func focusView(for surfaceID: UUID?) {
        guard let surfaceID, let view = reg.views[surfaceID] else { return }
        DispatchQueue.main.async {
            if let terminal = view as? TerminalContainer {
                view.window?.makeFirstResponder(terminal)
            } else if let webView = view.subviews.first(where: { $0 is WKWebView }) {
                view.window?.makeFirstResponder(webView)
            }
        }
    }

    func reloadView(for tab: Tab, projectDir: String?, fromOrigin: Bool = false) {
        guard case .surface(let surface) = tab.pane, reg.views[surface.id] != nil else { return }
        switch surface.app {
        case .new, .detachedPlaceholder:
            break

        case .browser:
            guard let coordinator = reg.coordinators[surface.id],
                  coordinator.wkWebView != nil else { return }
            if fromOrigin { coordinator.reloadFromOrigin() } else { coordinator.reload() }
            sessionLog("TabViewStore: \(fromOrigin ? "reloaded-from-origin" : "reloaded") browser tab \(tab.title)")

        case .terminal:
            guard let container = reg.views[surface.id] as? TerminalContainer else { return }
            TerminalApp.shared.reloadConfig()
            container.reloadSurface()
            sessionLog("TabViewStore: reloaded terminal tab \(tab.title)")

        case .plugin:
            guard let coordinator = reg.coordinators[surface.id],
                  coordinator.wkWebView != nil else { return }
            if fromOrigin { coordinator.reloadFromOrigin() } else { coordinator.reload() }
            sessionLog("TabViewStore: \(fromOrigin ? "reloaded-from-origin" : "reloaded") plugin tab \(tab.title)")
        }
    }

    /// Recycle a web-backed tab (browser or app): tear its `WKWebView` (and web content
    /// process) down and rebuild a fresh one in place. Unlike reload, this returns the old
    /// process's resident memory to the OS. A browser tab gets its scroll/form/history back via
    /// `interactionState`; an app tab reloads from its args (see `tearDownWebView`). Falls back
    /// to a plain reload for a tab that isn't a live web view or is capturing media (recycling
    /// would drop a call).
    func recycleView(for tab: Tab, projectDir: String?) {
        guard let (surface, oldContainer) = liveWebSurface(tab) else {
            reloadView(for: tab, projectDir: projectDir)
            return
        }
        if SurfaceMediaStateStore.shared.state(for: surface.id).isCapturing {
            sessionLog("TabViewStore: recycle skipped for \(tab.title) — media capture active; reloading instead")
            reloadView(for: tab, projectDir: projectDir)
            return
        }
        let parent = oldContainer.superview
        tearDownWebView(surface, container: oldContainer)
        let newView = view(for: tab, projectDir: projectDir)  // rebuilds via createView, restoring state
        if let parent {
            newView.frame = parent.bounds
            newView.autoresizingMask = [.width, .height]
            parent.addSubview(newView)
        }
        sessionLog("TabViewStore: recycled \(surface.app) tab \(tab.title)")
    }

    /// Suspend a web-backed tab (browser or app): tear its `WKWebView` (and web content process)
    /// down to reclaim memory, stashing a browser tab's session state so a later wake restores
    /// it. Unlike recycle it does NOT rebuild — the tab drops back to the "Enter to open" card
    /// until woken. Returns false (nothing suspended) for a tab that isn't a live web view or is
    /// capturing media. The caller records why on `Tab.suspension`.
    @discardableResult
    func suspendView(for tab: Tab, projectDir: String?) -> Bool {
        guard let (surface, oldContainer) = liveWebSurface(tab) else { return false }
        if SurfaceMediaStateStore.shared.state(for: surface.id).isCapturing {
            sessionLog("TabViewStore: suspend skipped for \(tab.title) — media capture active")
            return false
        }
        // Mark suspended *before* teardown so any reassert racing the teardown sees it and
        // returns a blank view instead of rebuilding the process.
        reg.markSuspended(surface.id)
        tearDownWebView(surface, container: oldContainer)
        sessionLog("TabViewStore: suspended \(surface.app) tab \(tab.title) — freed web content process")
        return true
    }

    /// The surface and live view of a web-backed tab (browser or app) whose web view exists —
    /// the precondition for recycle and suspend. nil for any other tab.
    private func liveWebSurface(_ tab: Tab) -> (Surface, NSView)? {
        guard case .surface(let surface) = tab.pane, surface.app.isWebBacked,
              reg.coordinators[surface.id]?.wkWebView != nil,
              let container = reg.views[surface.id] else { return nil }
        return (surface, container)
    }

    /// The teardown half shared by recycle and suspend. A browser tab's session state is stashed
    /// for `createView` to restore. An app tab's isn't: its URLs embed the plugin instance's port
    /// and token, which a restarted binary changes, so it rebuilds from its current args instead
    /// (`removeView` ends its session with the app; the rebuilt page starts a new one).
    private func tearDownWebView(_ surface: Surface, container: NSView) {
        if surface.app == .browser, let state = reg.coordinators[surface.id]?.wkWebView?.interactionState {
            reg.restoreStates[surface.id] = state
        }
        container.removeFromSuperview()
        reg.removeView(for: surface.id)   // frees the web content process
    }

    /// Wake a suspended surface so `view(for:)` rebuilds its web view (restoring the stashed
    /// session state) on the next render. Called from the open card.
    func wake(surfaceID: UUID?) {
        guard let surfaceID else { return }
        reg.wake(surfaceID)
    }

    /// Update an existing cached view in-place when its config changes.
    /// No-op for tabs without cached views or when nothing changed.
    func updateView(for tab: Tab, projectDir: String?) {
        guard case .surface(let surface) = tab.pane,
              reg.views[surface.id] != nil,
              let oldSurface = reg.cachedSurfaces[surface.id] else { return }
        let key = surface.id

        // Nothing changed — skip.
        // Plugin tabs are an exception: their URL includes a port and auth token
        // assigned at runtime by PluginManager, which change on every binary restart.
        // The Surface doesn't capture these, so two equal Surface values can map to
        // different URLs. Let the .plugin case below have its page follow the app's
        // current instance, which reloads only if the instance changed.
        if oldSurface == surface {
            switch surface.app {
            case .plugin: break
            case .new, .browser, .terminal, .detachedPlaceholder: return
            }
        }

        // App type changed — remove stale view; view(for:) will recreate when displayed.
        if oldSurface.app != surface.app {
            reg.removeView(for: key)
            return
        }

        // Same app type, config changed — update in-place.
        switch surface.app {
        case .new, .detachedPlaceholder:
            break

        case .browser:
            guard let coordinator = reg.coordinators[key],
                  let webView = coordinator.wkWebView else { return }
            // Reload when the seed changed — but skip if the page is already there (e.g.
            // the user adopted the live URL as the new initial URL), so it isn't refreshed.
            if oldSurface.browser?.initialUrl != surface.browser?.initialUrl,
               let newURL = surface.browser?.initialUrl,
               newURL != webView.url {
                sessionLog("TabViewStore: updating webview URL for \(tab.title): \(newURL.absoluteString)")
                coordinator.currentURL = newURL
                WebView.load(newURL, in: webView)
                focusView(for: key)
            }

        case .terminal:
            // A command/autorun change relaunches (a running shell is torn down and
            // restarted). An initial-directory change affects only new sessions, so it
            // re-arms the spec when the terminal is still idle (a manual command's run
            // card, not yet started) and otherwise leaves a running shell untouched.
            if let container = reg.views[key] as? TerminalContainer {
                let relaunch = oldSurface.terminal?.command != surface.terminal?.command
                    || oldSurface.terminal?.autorun != surface.terminal?.autorun
                let rearmIdle = oldSurface.terminal?.initialDir != surface.terminal?.initialDir
                    && !container.hasSurface
                guard relaunch || rearmIdle else { break }
                sessionLog("TabViewStore: relaunching terminal surface for \(tab.title)")
                container.destroySurface()
                // Re-arm exit handling for the new command/autorun (manual ⇒ no restart).
                let manual = surface.terminal?.command != nil && !(surface.terminal?.autorun ?? false)
                container.onSurfaceClosed = { [weak container] in
                    guard let container else { return }
                    container.destroySurface()
                    if !manual { container.start() }
                }
                // launch() runs it now for interactive/autorun, or stays idle for a manual
                // command (TerminalPane shows its card and starts it on click).
                container.launch(TerminalLaunchSpec(
                    workingDirectory: Self.resolveWorkingDirectory(surface, projectDir: projectDir),
                    command: surface.terminal?.command,
                    autorun: surface.terminal?.autorun ?? false,
                    envVars: Self.terminalEnvVars(projectDir: projectDir),
                    sendSequence: surface.terminal?.sendSequence
                ))
                // Only steal focus for a real relaunch; re-arming an idle run card
                // shouldn't pull focus to the card.
                if relaunch { focusView(for: key) }
            }

        case .plugin:
            // The page keeps itself current: new args go to the app, and a restarted binary's
            // new instance reloads it (a plugin reload runs this for every tab). Both wait
            // while the app launches, which loads with the latest args.
            guard let page = reg.appPages[key] else { break }
            page.setArgs(surface.args)
            page.followInstance()
        }

        reg.cachedSurfaces[key] = surface
    }

    /// The directory a terminal should start in. The user's explicit `initialDir`
    /// always wins when set; otherwise a restored session uses its live (persisted)
    /// `currentDir`. Either falls back to the project directory (then Ghostty's shell
    /// default). Guards against a saved dir that has since been removed.
    private static func resolveWorkingDirectory(_ surface: Surface, projectDir: String?) -> String? {
        guard let dir = surface.terminal?.initialDir ?? surface.terminal?.currentDir else { return projectDir }
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: dir, isDirectory: &isDir), isDir.boolValue {
            return dir
        }
        sessionLog("TabViewStore: saved working directory no longer exists, falling back: \(dir)")
        return projectDir
    }

    private static func terminalEnvVars(projectDir: String?) -> [(key: String, value: String)] {
        var vars: [(key: String, value: String)] = [
            (key: "TERM_HOST", value: "Deepscape"),
        ]
        // Ghostty sets TERM=xterm-ghostty; make that entry resolvable by pointing the
        // shell's terminfo search at our bundled copy first, then the system defaults
        // (trailing colon). Without this the child can't find xterm-ghostty and cursor
        // handling (e.g. backspace) breaks.
        if let terminfo = Bundle.main.resourceURL?
            .appendingPathComponent("resources/ghostty/terminfo", isDirectory: true).path {
            vars.append((key: "TERMINFO_DIRS", value: terminfo + ":"))
        }
        if let projectDir {
            let info = FolderRegistry.shared.register(projectDir)
            vars += [
                (key: "DS_FOLDER_ID", value: info.id),
                (key: "DS_PORT_BASE", value: String(info.portBase)),
                (key: "DS_PATH", value: projectDir),
            ]
        }
        return vars
    }

    // MARK: - Zoom

    func zoomIn(for tab: Tab) {
        guard case .surface(let surface) = tab.pane else { return }
        switch surface.app {
        case .new, .detachedPlaceholder:
            break
        case .browser, .plugin:
            guard let coordinator = reg.coordinators[surface.id],
                  let webView = coordinator.wkWebView else { return }
            webView.pageZoom = min(webView.pageZoom + 0.1, 5.0)
        case .terminal:
            guard let container = reg.views[surface.id] as? TerminalContainer else { return }
            container.sendBindingAction("increase_font_size:1")
        }
    }

    func zoomOut(for tab: Tab) {
        guard case .surface(let surface) = tab.pane else { return }
        switch surface.app {
        case .new, .detachedPlaceholder:
            break
        case .browser, .plugin:
            guard let coordinator = reg.coordinators[surface.id],
                  let webView = coordinator.wkWebView else { return }
            webView.pageZoom = max(webView.pageZoom - 0.1, 0.3)
        case .terminal:
            guard let container = reg.views[surface.id] as? TerminalContainer else { return }
            container.sendBindingAction("decrease_font_size:1")
        }
    }

    func resetZoom(for tab: Tab) {
        guard case .surface(let surface) = tab.pane else { return }
        switch surface.app {
        case .new, .detachedPlaceholder:
            break
        case .browser, .plugin:
            guard let coordinator = reg.coordinators[surface.id],
                  let webView = coordinator.wkWebView else { return }
            webView.pageZoom = 1.0
        case .terminal:
            guard let container = reg.views[surface.id] as? TerminalContainer else { return }
            container.sendBindingAction("reset_font_size")
        }
    }

    // MARK: - Find / Search

    /// Called whenever match info changes for a surface. Set by ContentView, which maps
    /// the surface id back to the owning tab for the (tab-keyed) find bar.
    var onSearchMatchInfo: ((_ surfaceID: UUID, _ matchInfo: String?) -> Void)?

    func startSearch(for tab: Tab) {
        guard case .surface(let surface) = tab.pane else { return }
        let tabID = surface.id  // the store keys everything by surface id
        reg.searchStates[tabID] = SurfaceRegistry.SearchState()

        if surface.app == .terminal {
            guard let container = reg.views[tabID] as? TerminalContainer else { return }
            container.sendBindingAction("start_search")
            container.onSearchTotal = { [weak self] total in
                guard let self else { return }
                reg.searchStates[tabID]?.total = total
                self.emitMatchInfo(for: tabID)
            }
            container.onSearchSelected = { [weak self] selected in
                guard let self else { return }
                reg.searchStates[tabID]?.selected = selected
                self.emitMatchInfo(for: tabID)
            }
        }
    }

    func updateSearchQuery(for tab: Tab, query: String) {
        guard case .surface(let surface) = tab.pane else { return }
        let tabID = surface.id  // the store keys everything by surface id
        reg.searchStates[tabID] = SurfaceRegistry.SearchState()

        guard !query.isEmpty else {
            emitMatchInfo(for: tabID)
            return
        }

        switch surface.app {
        case .new, .detachedPlaceholder:
            break
        case .browser, .plugin:
            guard let coordinator = reg.coordinators[tabID],
                  let webView = coordinator.wkWebView else { return }
            let escaped = query
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "'", with: "\\'")
                .replacingOccurrences(of: "\n", with: "\\n")
            webView.evaluateJavaScript("window.deepscapeFindProvider.find('\(escaped)')") { [weak self] result, _ in
                guard let self else { return }
                let dict = result as? [String: Any]
                let total = dict?["total"] as? Int ?? 0
                let selected = dict?["selected"] as? Int
                reg.searchStates[tabID] = SurfaceRegistry.SearchState(total: total, selected: total > 0 ? selected : nil)
                self.emitMatchInfo(for: tabID)
            }
        case .terminal:
            guard let container = reg.views[tabID] as? TerminalContainer else { return }
            container.sendBindingAction("search:\(query)")
        }
    }

    func findNext(for tab: Tab, query: String) {
        guard case .surface(let surface) = tab.pane, !query.isEmpty else { return }
        let tabID = surface.id  // the store keys everything by surface id
        switch surface.app {
        case .new, .detachedPlaceholder:
            break
        case .browser, .plugin:
            guard let coordinator = reg.coordinators[tabID],
                  let webView = coordinator.wkWebView else { return }
            webView.evaluateJavaScript("window.deepscapeFindProvider.findNext()") { [weak self] result, _ in
                guard let self else { return }
                let dict = result as? [String: Any]
                let total = dict?["total"] as? Int ?? 0
                let selected = dict?["selected"] as? Int
                reg.searchStates[tabID] = SurfaceRegistry.SearchState(total: total, selected: total > 0 ? selected : nil)
                self.emitMatchInfo(for: tabID)
            }
        case .terminal:
            guard let container = reg.views[tabID] as? TerminalContainer else { return }
            container.sendBindingAction("navigate_search:next")
        }
    }

    func findPrevious(for tab: Tab, query: String) {
        guard case .surface(let surface) = tab.pane, !query.isEmpty else { return }
        let tabID = surface.id  // the store keys everything by surface id
        switch surface.app {
        case .new, .detachedPlaceholder:
            break
        case .browser, .plugin:
            guard let coordinator = reg.coordinators[tabID],
                  let webView = coordinator.wkWebView else { return }
            webView.evaluateJavaScript("window.deepscapeFindProvider.findPrev()") { [weak self] result, _ in
                guard let self else { return }
                let dict = result as? [String: Any]
                let total = dict?["total"] as? Int ?? 0
                let selected = dict?["selected"] as? Int
                reg.searchStates[tabID] = SurfaceRegistry.SearchState(total: total, selected: total > 0 ? selected : nil)
                self.emitMatchInfo(for: tabID)
            }
        case .terminal:
            guard let container = reg.views[tabID] as? TerminalContainer else { return }
            container.sendBindingAction("navigate_search:previous")
        }
    }

    func endSearch(for tab: Tab) {
        guard case .surface(let surface) = tab.pane else { return }
        let tabID = surface.id  // the store keys everything by surface id
        reg.searchStates.removeValue(forKey: tabID)

        switch surface.app {
        case .new, .detachedPlaceholder:
            break
        case .browser, .plugin:
            guard let coordinator = reg.coordinators[tabID],
                  let webView = coordinator.wkWebView else { return }
            webView.evaluateJavaScript("window.deepscapeFindProvider.clear()")
        case .terminal:
            guard let container = reg.views[tabID] as? TerminalContainer else { return }
            container.sendBindingAction("end_search")
            container.onSearchTotal = nil
            container.onSearchSelected = nil
        }
    }

    func useSelectionForFind(for tab: Tab, completion: @escaping (String?) -> Void) {
        guard case .surface(let surface) = tab.pane else {
            completion(nil)
            return
        }
        switch surface.app {
        case .new, .detachedPlaceholder:
            completion(nil)
        case .browser, .plugin:
            guard let coordinator = reg.coordinators[surface.id],
                  let webView = coordinator.wkWebView else {
                completion(nil)
                return
            }
            webView.evaluateJavaScript("window.getSelection().toString()") { result, _ in
                completion(result as? String)
            }
        case .terminal:
            guard let container = reg.views[surface.id] as? TerminalContainer else {
                completion(nil)
                return
            }
            let previousCallback = container.onSearchStart
            container.onSearchStart = { needle in
                container.onSearchStart = previousCallback
                completion(needle.isEmpty ? nil : needle)
            }
            container.sendBindingAction("search_selection")
        }
    }

    private func emitMatchInfo(for surfaceID: UUID) {
        guard let state = reg.searchStates[surfaceID] else {
            onSearchMatchInfo?(surfaceID, nil)
            return
        }
        guard let total = state.total else {
            onSearchMatchInfo?(surfaceID, nil)
            return
        }
        if total == 0 {
            onSearchMatchInfo?(surfaceID, "Not found")
        } else if let selected = state.selected {
            let isTerminal = reg.cachedSurfaces[surfaceID]?.app == .terminal
            let display = isTerminal ? total - selected : selected + 1
            onSearchMatchInfo?(surfaceID, "\(display) of \(total)")
        } else {
            onSearchMatchInfo?(surfaceID, "\(total) found")
        }
    }

    /// Wire a browser surface's coordinator: everything a page in a tab gets
    /// (`wireWebSurface`), plus what only a browser does — recording visits in the URL history
    /// and revealing its URL bar once it leaves its initial URL. `injectScripts` are inherited
    /// by any popup this surface opens.
    func wireBrowserCoordinator(_ coordinator: WebView.Coordinator, surfaceID: UUID,
                                injectScripts: [URL], profile: Profile) {
        coordinator.onLiveURLChanged = { url in
            SurfaceRegistry.shared.deliverLiveURL(surfaceID: surfaceID, url: url)
        }
        // A privacy (ephemeral) profile must leave no trace on disk, so it records no history.
        wireWebSurface(coordinator, surfaceID: surfaceID, injectScripts: injectScripts,
                       profile: profile, recordsHistory: !profile.isEphemeral)
    }

    /// Wire what every web page in a tab gets, browser and plugin app alike, and register its
    /// coordinator: its links and popups open new tabs and windows, `window.close()` closes the
    /// tab, its notifications and dialogs reach the tab, an auto-titled tab follows its title,
    /// its media activity is published (`SurfaceMediaStateStore`, torn down in
    /// `SurfaceRegistry.removeView`), `MemoryGuard` handles its web content process dying, and
    /// its named-target opens are routed. Every hop goes through `SurfaceRegistry` keyed by
    /// `surfaceID`, so it reaches whichever window currently hosts the surface (it may have
    /// moved). `recordsHistory` also records the pages the user visits, and their titles, in
    /// the URL history; it's decided here from the surface's profile, so it holds wherever the
    /// tab moves.
    private func wireWebSurface(_ coordinator: WebView.Coordinator, surfaceID: UUID,
                                injectScripts: [URL], profile: Profile, recordsHistory: Bool) {
        coordinator.onOpenNewTab = { url, background in
            SurfaceRegistry.shared.openNewTab(fromSurface: surfaceID, url: url, background: background)
        }
        // window.open()/target=_blank: build a live web view from WebKit's child config
        // (preserving window.opener) and adopt it as a new tab or window.
        coordinator.onOpenPopup = { [weak self] config, features in
            self?.buildPopup(fromSurface: surfaceID, injectScripts: injectScripts,
                             configuration: config, features: features)
        }
        // window.close(): dismiss the tab/window (e.g. an OAuth popup closing itself).
        coordinator.onClose = {
            SurfaceRegistry.shared.closePopup(surfaceID: surfaceID)
        }
        // "Open Link in New Window" (context menu): open a normal browser window on the link,
        // in this surface's profile, so a privacy tab's new window stays private.
        coordinator.onOpenLinkInNewWindow = { url, sourceFrame in
            WindowManager.shared.createBrowserWindow(url: url, title: url.host ?? "Browser",
                                                     profile: profile, matchingFrame: sourceFrame)
        }
        // A consent-granted web Notification: emit into the same pipeline a terminal uses,
        // so it highlights the tab and the system forwarder mirrors it to Notification Center.
        coordinator.onWebNotification = { title, body, meta in
            SurfaceRegistry.shared.deliverNotification(
                surfaceID: surfaceID, title: title, body: body,
                transient: true, web: meta)
        }
        // A page raised a JS dialog: route through the same host-resolving path a notification
        // uses so whichever window currently shows this surface can ring its tab (only when it
        // isn't the tab in view).
        coordinator.onJavaScriptDialogPresented = {
            SurfaceRegistry.shared.deliverDialogAttention(surfaceID: surfaceID)
        }
        // The dialog was dismissed: refocus its surface in place so its tab goes active and the
        // pending-dialog highlight clears, without raising the window.
        coordinator.onJavaScriptDialogDismissed = {
            SurfaceRegistry.shared.focusDialogOwner(surfaceID: surfaceID)
        }
        // Relay page title changes so an auto-titled tab re-labels itself, and keep the stored
        // history title fresh: a real page title updates the entry recorded for its URL (a
        // no-op if that URL was never explicitly visited, so a redirect/auto-open page's title
        // can't create an entry). The auto-title fallback is a URL string, so read the web
        // view's actual title rather than the relayed value.
        coordinator.onAutoTitle = { [weak coordinator] title in
            SurfaceRegistry.shared.deliverAutoTitle(surfaceID: surfaceID, title: title)
            if recordsHistory,
               let url = coordinator?.wkWebView?.url,
               let pageTitle = coordinator?.wkWebView?.title, !pageTitle.isEmpty {
                URLHistoryStore.shared.updateTitle(url: url, title: pageTitle)
            }
        }
        // Grow the URL bar's history — but only for pages the user navigated to explicitly (an
        // address-bar / Home / suggestion load, a link click or form submit), never a page-driven
        // redirect or an auto-opened / restored tab. Fired at commit with the URL landed on.
        if recordsHistory {
            coordinator.onExplicitNavigation = { [weak coordinator] url in
                URLHistoryStore.shared.recordVisit(url: url, title: coordinator?.wkWebView?.title)
            }
        }
        coordinator.namedTargetBridge.onOpen = { url, name, features in
            SurfaceRegistry.shared.openInTarget(fromSurface: surfaceID, url: url, name: name, features: features)
        }
        coordinator.onWebContentProcessTerminated = {
            MemoryGuard.shared.webContentProcessTerminated(surfaceID: surfaceID)
        }
        if let webView = coordinator.wkWebView {
            coordinator.mediaObserver = SurfaceMediaObserver(webView: webView, surfaceID: surfaceID)
        }
        coordinator.observeAutoTitle()
        reg.coordinators[surfaceID] = coordinator
    }

    /// Build a live web view for a `window.open()` popup from the child `configuration`
    /// WebKit supplies, register it as a new browser surface, and adopt it into a new tab
    /// (no requested size) or a new window (explicit size — e.g. Google's auth popup).
    /// Returns the web view for WebKit to drive; nil if the source window can't be found.
    private func buildPopup(fromSurface sourceSurfaceID: UUID, injectScripts: [URL],
                            configuration: WKWebViewConfiguration, features: WKWindowFeatures) -> WKWebView? {
        let newID = UUID()
        // The popup inherits the opener's profile: its web view already adopted the opener's
        // store (via the child `configuration`), so stamp the surface to match and keep them
        // consistent (badge, isolation, restore-exclusion).
        let profileKind = reg.cachedSurfaces[sourceSurfaceID]?.profileKind ?? .default
        let profile = ProfileManager.shared.profile(for: profileKind)
        // No URL: WebKit drives the adopted child `configuration`'s initial navigation.
        let (container, webView, _) = makeBrowserView(surfaceID: newID, url: nil,
                                                      injectScripts: injectScripts, profile: profile,
                                                      configuration: configuration)
        // The popup's live location isn't known yet (WebKit drives the navigation), so the
        // surface starts URL-less. Pre-registering its live view means view(for:) returns it
        // as-is rather than trying to rebuild one from a (nonexistent) seed; the live URL is
        // snapshotted into currentUrl at save time (see LayoutIO.liveURL).
        let surface = Surface(id: newID, content: .browser(.init(injectScripts: injectScripts)),
                              profileKind: profileKind)
        reg.views[newID] = container
        reg.cachedSurfaces[newID] = surface

        let tab = Tab(title: "New Tab", surface: surface)
        // An explicit width/height means a genuine popup window (auth dialogs); otherwise a
        // plain new tab next to the opener.
        let asNewWindow = features.width != nil || features.height != nil
        SurfaceRegistry.shared.openPopup(fromSurface: sourceSurfaceID, liveTab: tab,
                                         asNewWindow: asNewWindow, features: features)
        return webView
    }

    /// Surface IDs whose initial browser load is user-initiated (a URL typed into a fresh tab).
    /// Consumed once when the web view is built, so that first load is recorded in history while
    /// config-seeded and session-restored auto-opens are not.
    private var userInitiatedInitialLoads: Set<UUID> = []

    /// Mark a fresh tab's first browser load as user-initiated (called when the user submits a
    /// URL into a URL-less tab), so it's recorded in history once its web view loads.
    func markUserInitiatedInitialLoad(_ surfaceID: UUID) {
        userInitiatedInitialLoads.insert(surfaceID)
    }

    /// Build and wire a live browser web view for `surfaceID`, the single place that assembles
    /// the scheme handler, `WebView.createWebView`, and `wireBrowserCoordinator`. Shared by the
    /// tab path (`createView`), popups (`buildPopup`), and off-screen redirect probing
    /// (`SilentRedirectProber`), so every browser surface is configured identically.
    ///
    /// Pass `configuration` to adopt a `window.open()` child config (its `url` is nil — WebKit
    /// drives the load, and the config already carries the opener's data store). `restoreState`
    /// re-seeds a recycled session in place of an initial load; `userInitiated` records the
    /// first load in history. `wire: false` leaves the coordinator unwired — for a probe that
    /// installs its own capture hook and wires only if it's promoted to a real tab.
    func makeBrowserView(surfaceID: UUID, url: URL?, injectScripts: [URL], profile: Profile,
                         userInitiated: Bool = false, restoreState: Any? = nil,
                         configuration: WKWebViewConfiguration? = nil, wire: Bool = true,
                         extraUserScripts: [WKUserScript] = [])
        -> (container: WebViewContainer, webView: WKWebView, coordinator: WebView.Coordinator) {
        let schemeHandler = DeepscapeSchemeHandler()
        schemeHandler.projectDir = projectDir
        schemeHandler.appOverrides = appOverrides
        // A recycle stashed the prior webview's session state; rebuild without an initial load
        // and restore it instead, so the fresh process lands where the old one was.
        let (container, webView, coordinator) = WebView.createWebView(
            url: restoreState == nil ? url : nil, injectScripts: injectScripts,
            schemeHandler: schemeHandler, enableAdBlock: true, userInitiatedLoad: userInitiated,
            dataStore: profile.browser.websiteDataStore, configuration: configuration,
            extraUserScripts: extraUserScripts
        )
        if let restoreState { webView.interactionState = restoreState }
        if wire {
            wireBrowserCoordinator(coordinator, surfaceID: surfaceID, injectScripts: injectScripts, profile: profile)
        }
        return (container, webView, coordinator)
    }

    private func createView(surfaceID: UUID, title: String, surface: Surface, projectDir: String?) -> NSView {
        switch surface.app {
        case .new, .detachedPlaceholder:
            return NSView()

        case .browser:
            // Prefer the restored live location; fall back to the user's seed.
            guard let url = surface.browserURL else {
                sessionLog("TabViewStore: browser tab has no URL")
                return NSView()
            }
            // Record this first load in history only when the user typed it into a fresh tab —
            // never a config seed or a restored session (both are auto-opens).
            let userInitiated = userInitiatedInitialLoads.remove(surfaceID) != nil
            // The tab's own profile decides the browser data store — so a private tab stays
            // isolated wherever it lives, independent of the host window.
            let profile = ProfileManager.shared.profile(for: surface.profileKind)
            return makeBrowserView(surfaceID: surfaceID, url: url,
                                   injectScripts: surface.browser?.injectScripts ?? [],
                                   profile: profile, userInitiated: userInitiated,
                                   restoreState: reg.restoreStates.removeValue(forKey: surfaceID)).container

        case .terminal:
            let container = TerminalContainer(frame: .zero)
            let spec = TerminalLaunchSpec(
                workingDirectory: Self.resolveWorkingDirectory(surface, projectDir: projectDir),
                command: surface.terminal?.command,
                autorun: surface.terminal?.autorun ?? false,
                envVars: Self.terminalEnvVars(projectDir: projectDir),
                sendSequence: surface.terminal?.sendSequence
            )
            // On process exit: an interactive shell / autorun command restarts; a manual
            // command just tears down (destroySurface fires onRunningChanged(false), so
            // TerminalPane shows its "click to run" card again).
            let manual = surface.terminal?.command != nil && !(surface.terminal?.autorun ?? false)
            container.onSurfaceClosed = { [weak container] in
                guard let container else { return }
                container.destroySurface()
                if !manual { container.start() }
            }
            DispatchQueue.main.async {
                container.launch(spec)
            }
            // Route through the registry, which resolves the surface's *current* host
            // window at fire time — so a moved/attached surface notifies whichever window
            // now shows it, not the one that created it.
            container.onNotification = { notifTitle, body in
                SurfaceRegistry.shared.deliverNotification(surfaceID: surfaceID, title: notifTitle, body: body, transient: true)
            }
            return container

        case .plugin(let name):
            let page = AppPage(app: name, surfaceID: surfaceID, args: surface.args,
                               projectDir: projectDir, appOverrides: appOverrides)
            // An app's page records no history: its pages are the app's own, not sites visited.
            wireWebSurface(page.coordinator, surfaceID: surfaceID, injectScripts: [],
                           profile: ProfileManager.shared.profile(for: surface.profileKind),
                           recordsHistory: false)
            page.onLaunchFailure = { [weak container = page.container] error in
                container?.showError(message: error.localizedDescription, detail: title)
            }
            page.start()
            return page.container
        }
    }
}
