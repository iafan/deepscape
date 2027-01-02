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
/// tab views — a `SurfaceHostView` per surface, holding its page or terminal — so they
/// survive tab switches without being destroyed and recreated, and carries the per-window context — project directory, app
/// overrides, and notification routing — that surface creation and search need. One
/// instance per window, held as @State in ContentView; all instances share the one
/// `SurfaceRegistry.shared` heap, so a surface's live view is reachable from any window.
///
/// The facade operates on *surface* tabs — a `Tab` whose `pane` is `.surface`. A
/// subdivided tab (`.split`) has no surface of its own; its descendant leaf tabs each
/// own one. Everything is keyed by the **surface's stable id** (`Surface.id`), not the
/// owning tab's id: a surface keeps its id as it moves between tabs (split/collapse, and
/// later cross-window moves), so its live view is never recreated by the move.
class TabViewStore {
    /// The shared heap. All storage lives here so surfaces outlive any one window.
    let reg = SurfaceRegistry.shared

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
        // down (don't flash it during teardown). Return a throwaway blank view without
        // creating/caching a real surface.
        if reg.isClosed(key) { return NSView() }
        // App type changed — destroy the stale view so we recreate below.
        if let cached = reg.cachedSurface(for: key), cached.app != surface.app {
            sessionLog("TabViewStore: app changed for \(tab.displayTitle) from \(cached.app) to \(surface.app), recreating view")
            reg.removeView(for: key)
        }
        if let existing = reg.view(for: key) { return existing }
        let view = createView(for: tab, surface: surface, projectDir: projectDir)
        reg.update(key) { $0.host = SurfaceRegistry.Host(view: view, surface: surface) }
        sessionLog("TabViewStore: view(for:) CREATE \(key.uuidString.prefix(4)) [\(tab.displayTitle)] app=\(surface.app) \(type(of: view)) — registry total \(reg.hostedIDs.count)")
        return view
    }

    func coordinator(for surfaceID: UUID?) -> WebView.Coordinator? {
        guard let surfaceID else { return nil }
        return reg.coordinator(for: surfaceID)
    }

    /// The live terminal view for a surface, if it currently hosts one. Lets layout
    /// serialization read the shell's current working directory.
    func terminalContainer(for surfaceID: UUID?) -> TerminalContainer? {
        reg.terminal(for: surfaceID)
    }

    /// Whether a browser surface's web view is live (its coordinator exists) — so a copy of the
    /// tab, or the tab itself once its auto-open is turned off, is marked opened
    /// (`Surface.Browser.startOpened`) rather than dropping back to its open card.
    func hasBrowserView(for surfaceID: UUID?) -> Bool {
        guard let surfaceID else { return false }
        return reg.coordinator(for: surfaceID) != nil
    }

    /// Give a surface keyboard focus — its launch card or its content; its host view decides
    /// (`SurfaceHostView.focusContent`).
    func focusView(for surfaceID: UUID?) {
        guard let surfaceID, let view = reg.view(for: surfaceID) else { return }
        DispatchQueue.main.async {
            (view as? SurfaceHostView)?.focusContent()
        }
    }

    /// `focusView`, only when the surface's tab is the active pane's selected one: a tab edited in
    /// the background (the automation socket's `edit-tab`) must not take focus from the pane
    /// being typed in.
    private func focusViewIfActive(for surfaceID: UUID) {
        guard reg.hostController(forSurface: surfaceID)?.activeGroup.selectedTab?.surfaceID == surfaceID else { return }
        focusView(for: surfaceID)
    }

    func reloadView(for tab: Tab, projectDir: String?, fromOrigin: Bool = false) {
        guard case .surface(let surface) = tab.pane, reg.view(for: surface.id) != nil else { return }
        switch surface.app {
        case .new, .detachedPlaceholder:
            break

        case .browser:
            reloadWebView(for: surface.id, kind: "browser", title: tab.title, fromOrigin: fromOrigin)

        case .terminal:
            guard let container = reg.terminal(for: surface.id) else { return }
            TerminalApp.shared.reloadConfig()
            container.reloadSurface()
            sessionLog("TabViewStore: reloaded terminal tab \(tab.title)")

        case .plugin:
            reloadWebView(for: surface.id, kind: "plugin", title: tab.title, fromOrigin: fromOrigin)
        }
    }

    /// Reload a web-backed surface, logging whether a load actually started — a reload with
    /// nothing committed and nothing to retry is a no-op, and the trace should say so.
    private func reloadWebView(for surfaceID: UUID, kind: String, title: String, fromOrigin: Bool) {
        guard let coordinator = reg.coordinator(for: surfaceID),
              coordinator.wkWebView != nil else { return }
        let started = fromOrigin ? coordinator.reloadFromOrigin() : coordinator.reload()
        let verb = fromOrigin ? "reloaded-from-origin" : "reloaded"
        sessionLog("TabViewStore: \(started ? verb : "nothing to reload for") \(kind) tab \(title)")
    }

    /// Stop a web-backed tab's in-flight load (View → Stop Loading).
    func stopLoading(for tab: Tab) {
        guard case .surface(let surface) = tab.pane else { return }
        reg.coordinator(for: surface.id)?.stopLoading()
    }

    /// Whether a web-backed tab has a load in flight (enables View → Stop Loading).
    func isLoading(_ tab: Tab) -> Bool {
        guard case .surface(let surface) = tab.pane else { return false }
        return reg.coordinator(for: surface.id)?.wkWebView?.isLoading == true
    }

    /// Recycle a web-backed tab (browser or app): tear its `WKWebView` (and web content
    /// process) down and build a fresh page in the same host. Unlike reload, this returns the
    /// old process's resident memory to the OS. A browser tab gets its scroll/form/history back
    /// via `interactionState`; an app tab reloads from its args (see `tearDownPage`). Falls back
    /// to a plain reload for a tab that isn't a live web view or is capturing media (recycling
    /// would drop a call).
    func recycleView(for tab: Tab, projectDir: String?) {
        guard let (surface, host) = liveWebSurface(tab) else {
            reloadView(for: tab, projectDir: projectDir)
            return
        }
        if SurfaceMediaStateStore.shared.state(for: surface.id).isCapturing {
            sessionLog("TabViewStore: recycle skipped for \(tab.displayTitle) — media capture active; reloading instead")
            reloadView(for: tab, projectDir: projectDir)
            return
        }
        let addressBar = reg.coordinator(for: surface.id)?.addressBar
        tearDownPage(surface, in: host)
        host.setContent(makeWebPage(for: tab, surface: surface, projectDir: projectDir))
        // A shown URL bar is bound to the torn-down coordinator, and nothing it watches changes
        // (same surface, same stored URL) to make it re-attach — so rebind it to the new web view.
        addressBar?.attach(store: self, surfaceID: surface.id)
        sessionLog("TabViewStore: recycled \(surface.app) tab \(tab.displayTitle)")
    }

    /// Suspend a web-backed tab (browser or app): tear its `WKWebView` (and web content process)
    /// down to reclaim memory, stashing a browser tab's session state so opening it again
    /// restores it. Unlike recycle it does NOT rebuild — the host shows the "Enter to open" card
    /// until the tab is opened. Returns false (nothing suspended) for a tab that isn't a live web
    /// view or is capturing media. The caller records why on `Tab.suspension`, which captions
    /// the card on the next sync.
    @discardableResult
    func suspendView(for tab: Tab, projectDir: String?) -> Bool {
        guard let (surface, host) = liveWebSurface(tab) else { return false }
        if SurfaceMediaStateStore.shared.state(for: surface.id).isCapturing {
            sessionLog("TabViewStore: suspend skipped for \(tab.displayTitle) — media capture active")
            return false
        }
        tearDownPage(surface, in: host)
        showOpenCard(on: host, for: tab)
        sessionLog("TabViewStore: suspended \(surface.app) tab \(tab.displayTitle) — freed web content process")
        return true
    }

    /// The surface and host of a web-backed tab (browser or app) whose web view exists — the
    /// precondition for recycle and suspend. nil for any other tab.
    private func liveWebSurface(_ tab: Tab) -> (Surface, WebHostView)? {
        guard case .surface(let surface) = tab.pane, surface.app.isWebBacked,
              reg.coordinator(for: surface.id)?.wkWebView != nil,
              let host = reg.view(for: surface.id) as? WebHostView else { return nil }
        return (surface, host)
    }

    /// The teardown half shared by recycle and suspend: the page goes, its host stays. A
    /// browser tab's session state is stashed for `makeWebPage` to restore. An app tab's isn't:
    /// its URLs embed the plugin instance's port and token, which a restarted binary changes, so
    /// it rebuilds from its current args instead (`tearDownPage` ends its session with the app;
    /// the rebuilt page starts a new one).
    private func tearDownPage(_ surface: Surface, in host: WebHostView) {
        if surface.app == .browser, let state = reg.coordinator(for: surface.id)?.wkWebView?.interactionState {
            reg.update(surface.id) { $0.restoreState = state }
        }
        host.setContent(nil)
        reg.tearDownPage(for: surface.id)   // frees the web content process
    }

    /// Bring a web-backed tab's host in line with the tab: its open card while the tab awaits
    /// opening (`Tab.awaitsOpen`), otherwise its page — built now if the host has none (a tab
    /// just opened or woken, or a fresh tab that just got its first URL). Run when the host is
    /// created and on every sync of the tab (`updateView`), so opening is just a model change
    /// (`WindowController.openWaitingTab`).
    private func syncWebHost(_ host: WebHostView, for tab: Tab, surface: Surface, projectDir: String?) {
        if tab.awaitsOpen {
            // A live page stays up: `awaitsOpen` only describes a tab that has none (a live
            // tab whose auto-open is turned off is marked opened — see `Tab.awaitsOpen`).
            guard host.content == nil else { return }
            showOpenCard(on: host, for: tab)
        } else {
            var built = false
            if host.content == nil, let page = makeWebPage(for: tab, surface: surface, projectDir: projectDir) {
                host.setContent(page)
                applyZoom(surface)
                built = true
            }
            host.hideCard()
            // A page built for the tab shown in its window's active pane takes focus, as a
            // surface newly shown there does (`TabContentContainerView`) — so a fresh tab's first
            // address, typed into its URL bar, lands on the page. (A card that held focus has
            // already handed it over in `hideCard`.)
            if built, SurfaceRegistry.shared.hostController(forSurface: surface.id)?
                .activeGroup.selectedTab?.surfaceID == surface.id {
                focusView(for: surface.id)
            }
        }
    }

    /// Show (or refresh) the tab's open card on `host`: the URL it would load — or, for an app
    /// tab, its title — captioned with why it's suspended, if it is. Opening it goes through
    /// the tab's window (`WindowController.openWaitingTab`).
    private func showOpenCard(on host: WebHostView, for tab: Tab) {
        guard let surfaceID = tab.surfaceID else { return }
        let text: String
        if let url = tab.surface?.browserURL {
            // Inline `data:` URIs have no meaningful address to show.
            text = url.scheme == "data" ? "Inline content" : url.absoluteString
        } else {
            text = tab.displayTitle
        }
        host.showOpenCard(text: text, note: tab.suspension?.note) {
            SurfaceRegistry.shared.hostController(forSurface: surfaceID)?.openWaitingTab(surfaceID)
        }
    }

    /// Update an existing cached view in-place when its config changes.
    /// No-op for tabs without cached views or when nothing changed.
    func updateView(for tab: Tab, projectDir: String?) {
        guard case .surface(let surface) = tab.pane,
              reg.view(for: surface.id) != nil,
              let oldSurface = reg.cachedSurface(for: surface.id) else { return }
        let key = surface.id
        // Before the no-change check: opening or suspending a tab changes the tab, not its
        // surface.
        if let host = reg.view(for: key) as? WebHostView {
            syncWebHost(host, for: tab, surface: surface, projectDir: projectDir)
        }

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

        applyZoom(surface)

        // Same app type, config changed — update in-place.
        switch surface.app {
        case .new, .detachedPlaceholder:
            break

        case .browser:
            guard let coordinator = reg.coordinator(for: key),
                  let webView = coordinator.wkWebView else { return }
            // Reload when the seed changed — but skip if the page is already there (e.g.
            // the user adopted the live URL as the new initial URL), so it isn't refreshed.
            if oldSurface.browser?.initialUrl != surface.browser?.initialUrl,
               let newURL = surface.browser?.initialUrl,
               newURL != webView.url {
                sessionLog("TabViewStore: updating webview URL for \(tab.title): \(newURL.absoluteString)")
                coordinator.currentURL = newURL
                WebView.load(newURL, in: webView)
                focusViewIfActive(for: key)
            }

        case .terminal:
            // Command, autorun and initial directory describe how the terminal *starts*, so
            // an edit never tears down a running one — whatever it runs (a program the user
            // started by hand) keeps going, and the new spec takes effect on its next start:
            // its shell or command exiting, or Reload. An idle terminal (a manual command's
            // run card) has nothing to lose, so it re-launches now: an autorun command
            // starts, a manual one re-arms the card.
            if let host = reg.view(for: key) as? TerminalHostView {
                guard oldSurface.terminal?.command != surface.terminal?.command
                    || oldSurface.terminal?.autorun != surface.terminal?.autorun
                    || oldSurface.terminal?.initialDir != surface.terminal?.initialDir
                    || oldSurface.needsApproval != surface.needsApproval else { break }
                let spec = terminalLaunchSpec(surface, projectDir: projectDir)
                if host.terminal.hasSurface {
                    sessionLog("TabViewStore: updated launch spec of running terminal \(tab.title)")
                    host.updateLaunchSpec(spec)
                } else {
                    sessionLog("TabViewStore: relaunching idle terminal \(tab.title)")
                    host.launch(spec)
                    // Focus only a terminal that started; re-arming the run card shouldn't
                    // pull focus to the card.
                    if host.terminal.hasSurface { focusViewIfActive(for: key) }
                }
            }

        case .plugin:
            // The page keeps itself current: new args go to the app, and a restarted binary's
            // new instance reloads it (a plugin reload runs this for every tab). Both wait
            // while the app launches, which loads with the latest args.
            guard let page = reg.entries[key]?.appPage else { break }
            page.setArgs(surface.args)
            page.followInstance()
        }

        reg.update(key) { $0.host?.surface = surface }
    }

    /// Everything a terminal tab starts with — shared by creating its view and relaunching
    /// it after a command/auto-run edit, so both start it the same way.
    private func terminalLaunchSpec(_ surface: Surface, projectDir: String?) -> TerminalLaunchSpec {
        let portBase = reg.hostController(forSurface: surface.id)?.rootPane.portBase(forSurface: surface.id)
        return TerminalLaunchSpec(
            workingDirectory: Self.resolveWorkingDirectory(surface, projectDir: projectDir),
            command: surface.terminal?.command,
            autorun: surface.terminal?.autorun ?? false,
            envVars: Self.terminalEnvVars(projectDir: projectDir)
                + (portBase.map(PortMacros.environment) ?? []),
            sendSequence: surface.terminal?.sendSequence,
            needsApproval: surface.needsApproval
        )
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
            // Set whether or not automation is on: a running shell couldn't pick it up later.
            (key: "DS_SOCKET", value: AppEnvironment.automationSocket.path),
        ]
        // A program that opens a web link through BROWSER (gh, git web--browse, Python's
        // webbrowser, …) gets this build's own `ds`, which opens it as a tab here — rather than
        // the system's default browser, which may be another Deepscape build. A BROWSER Deepscape
        // was launched with is the user's choice and is kept; their shell startup can override
        // this one too.
        if ProcessInfo.processInfo.environment["BROWSER"] == nil {
            vars.append((key: "BROWSER", value: AppDelegate.bundledCLI.path))
        }
        // Ghostty sets TERM=xterm-ghostty; make that entry resolvable by pointing the
        // shell's terminfo search at our bundled copy first, then the system defaults
        // (trailing colon). Without this the child can't find xterm-ghostty and cursor
        // handling (e.g. backspace) breaks.
        if let terminfo = Bundle.main.resourceURL?
            .appendingPathComponent("resources/ghostty/terminfo", isDirectory: true).path {
            vars.append((key: "TERMINFO_DIRS", value: terminfo + ":"))
        }
        if let projectDir {
            vars += [
                (key: "DS_FOLDER_ID", value: FolderID.of(projectDir)),
                (key: "DS_PATH", value: projectDir),
            ]
        }
        return vars
    }

    // MARK: - Zoom

    /// Put a surface's zoom factor (`Surface.zoom`) on its live view. Run on every sync of the
    /// tab and when a web page is built for it; a terminal applies it itself once its Ghostty
    /// surface exists (`TerminalContainer.zoom`).
    private func applyZoom(_ surface: Surface) {
        switch surface.app {
        case .new, .detachedPlaceholder:
            break
        case .browser, .plugin:
            guard let webView = reg.coordinator(for: surface.id)?.wkWebView,
                  webView.pageZoom != surface.zoom else { return }
            webView.pageZoom = surface.zoom
        case .terminal:
            reg.terminal(for: surface.id)?.zoom = surface.zoom
        }
    }

    // MARK: - Find / Search (TabViewStore+Find.swift)

    /// Called whenever match info changes for a surface. Set by ContentView, which maps
    /// the surface id back to the owning tab for the (tab-keyed) find bar.
    var onSearchMatchInfo: ((_ surfaceID: UUID, _ matchInfo: String?) -> Void)?

    /// Wire a browser surface's coordinator: everything a page in a tab gets
    /// (`wireWebSurface`), plus what only a browser does — recording visits in the URL history
    /// and revealing its URL bar once it leaves its initial URL. `injectScripts` are inherited
    /// by any popup this surface opens.
    func wireBrowserCoordinator(_ coordinator: WebView.Coordinator, surfaceID: UUID,
                                injectScripts: [URL], profile: Profile) {
        coordinator.onLiveURLChanged = { url in
            SurfaceRegistry.shared.deliverLiveURL(surfaceID: surfaceID, url: url)
        }
        coordinator.onOpenDroppedFiles = { files in
            SurfaceRegistry.shared.openDroppedFiles(files, fromSurface: surfaceID)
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
        // A file picker a program opened is its own to answer, like the tabs it opens stay behind.
        coordinator.holdsFilePicker = {
            guard let host = SurfaceRegistry.shared.hostController(forSurface: surfaceID) else { return false }
            return SurfaceRegistry.shared.opensBehind(surfaceID, in: host)
        }
        // window.close(): dismiss the tab/window (e.g. an OAuth popup closing itself).
        coordinator.onClose = {
            SurfaceRegistry.shared.closePopup(surfaceID: surfaceID)
        }
        // "Open Link in New Window" (context menu): open a normal browser window on the link,
        // in this surface's profile, so a privacy tab's new window stays private.
        coordinator.onOpenLinkInNewWindow = { url, sourceFrame in
            WindowManager.shared.createBrowserWindow(url: url, title: url.host,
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
        reg.update(surfaceID) { $0.coordinator = coordinator }
        // Only for a controlled one: a popup shares its opener's preferences, so a page nobody
        // controls would slow the page that opened it.
        if SurfaceControlStore.shared.isControlled(surfaceID) {
            SurfaceControlStore.shared.applyTimerSpeed(to: surfaceID)
        }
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
        let profileKind = reg.cachedSurface(for: sourceSurfaceID)?.profileKind ?? .default
        let profile = ProfileManager.shared.profile(for: profileKind)
        // No URL: WebKit drives the adopted child `configuration`'s initial navigation.
        let (container, webView, _) = makeBrowserView(surfaceID: newID, url: nil,
                                                      injectScripts: injectScripts, profile: profile,
                                                      configuration: configuration)
        // The popup's live location isn't known yet (WebKit drives the navigation), so the
        // surface starts URL-less: pre-registered, its live view is shown as-is rather than
        // rebuilt from a (nonexistent) seed; the live URL is snapshotted into currentUrl at
        // save time (see LayoutIO.liveURL).
        let surface = Surface(id: newID, content: .browser(.init(injectScripts: injectScripts)),
                              profileKind: profileKind)
        reg.registerLiveBrowserSurface(surface, page: container)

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

    private func createView(for tab: Tab, surface: Surface, projectDir: String?) -> NSView {
        let surfaceID = surface.id
        switch surface.app {
        case .new:
            // A blank tab shows its selector; a pick goes through its window.
            let host = NewTabHostView()
            reg.acceptFileDrops(on: host, surfaceID: surfaceID)
            let isPrivacy = SurfaceRegistry.shared.hostController(forSurface: surfaceID)?.isPrivacy ?? false
            // The window is looked up on each use, since the tab may move to another one.
            let names = { (kind: NewTabSearchModel.Kind) -> [String] in
                switch kind {
                case .app:
                    let controller = SurfaceRegistry.shared.hostController(forSurface: surfaceID)
                    return PluginManager.shared.installedApps(projectDir: controller?.initialDir)
                case .layout:
                    return LayoutLibrary.names()
                }
            }
            host.showTabTypeSelector(privacyMode: isPrivacy, names: names) { choice in
                SurfaceRegistry.shared.hostController(forSurface: surfaceID)?
                    .chooseNewTab(choice, forSurface: surfaceID)
            }
            return host

        case .detachedPlaceholder:
            return NSView()

        case .browser, .plugin:
            // The host holds the page or, while the tab awaits opening, its open card.
            let host = WebHostView()
            if surface.app == .browser { reg.acceptFileDrops(on: host, surfaceID: surfaceID) }
            syncWebHost(host, for: tab, surface: surface, projectDir: projectDir)
            AutomationTabApproval.shared.attach(to: host, surfaceID: surfaceID)
            return host

        case .terminal:
            let host = TerminalHostView()
            host.terminal.zoom = surface.zoom
            host.onRun = { SurfaceRegistry.shared.hostController(forSurface: surfaceID)?.approve(surfaceID) }
            let spec = terminalLaunchSpec(surface, projectDir: projectDir)
            DispatchQueue.main.async {
                host.launch(spec)
            }
            // Route through the registry, which resolves the surface's *current* host
            // window at fire time — so a moved/attached surface notifies whichever window
            // now shows it, not the one that created it.
            host.terminal.onNotification = { notifTitle, body in
                SurfaceRegistry.shared.deliverNotification(surfaceID: surfaceID, title: notifTitle, body: body, transient: true)
            }
            host.terminal.onProgramStatus = { [weak terminal = host.terminal] report in
                var payload = report.eventPayload
                // The shell's folder says which project the program works on, which the
                // report itself doesn't.
                if let pwd = terminal?.currentPwd { payload["pwd"] = pwd }
                SurfaceRegistry.shared.postEvent(surfaceID: surfaceID, type: "programStatus",
                                                 payload: payload)
            }
            return host
        }
    }

    /// Build the page of a web-backed tab (browser or app) — its `WebViewContainer` — for its
    /// `WebHostView`. nil for a browser tab with nothing to load yet (a fresh tab, whose URL
    /// bar is where the first address is typed).
    private func makeWebPage(for tab: Tab, surface: Surface, projectDir: String?) -> NSView? {
        let surfaceID = surface.id
        switch surface.app {
        case .browser:
            // A recycle's or suspend's stashed session state restores the page on its own, so
            // it also rebuilds a tab with no stored URL — a popup, whose location WebKit drove.
            let restoreState = reg.takeRestoreState(for: surfaceID)
            guard surface.browserURL != nil || restoreState != nil else { return nil }
            // Record this first load in history only when the user typed it into a fresh tab —
            // never a config seed or a restored session (both are auto-opens).
            let userInitiated = userInitiatedInitialLoads.remove(surfaceID) != nil
            // The tab's own profile decides the browser data store — so a private tab stays
            // isolated wherever it lives, independent of the host window.
            let profile = ProfileManager.shared.profile(for: surface.profileKind)
            return makeBrowserView(surfaceID: surfaceID, url: surface.browserURL,
                                   injectScripts: surface.browser?.injectScripts ?? [],
                                   profile: profile, userInitiated: userInitiated,
                                   restoreState: restoreState).container

        case .plugin(let name):
            let page = AppPage(app: name, surfaceID: surfaceID, args: surface.args,
                               projectDir: projectDir, appOverrides: appOverrides)
            // An app's page records no history: its pages are the app's own, not sites visited.
            wireWebSurface(page.coordinator, surfaceID: surfaceID, injectScripts: [],
                           profile: ProfileManager.shared.profile(for: surface.profileKind),
                           recordsHistory: false)
            page.onLaunchFailure = { [weak container = page.container] error in
                container?.showError(message: error.localizedDescription, detail: tab.displayTitle)
            }
            page.enableOwnedPanes()
            page.start()
            return page.container

        case .new, .detachedPlaceholder, .terminal:
            return nil
        }
    }
}
