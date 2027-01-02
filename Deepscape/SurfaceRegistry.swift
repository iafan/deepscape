//
//  SurfaceRegistry.swift
//  Deepscape
//
//  The app-level heap of live surfaces, shared by every window. It owns the actual
//  view objects (WKWebView / terminal / plugin) keyed by the surface's stable id
//  (`Surface.id`), so a surface's live view survives its owning tab moving between
//  windows — the per-window `TabViewStore` facades all read and write this one store.
//
//  Responsibilities are split deliberately:
//    - SurfaceRegistry (this): storage + the *context-free* lifecycle — destroying a
//      view, tombstoning a closed surface, and garbage-collecting surfaces no window
//      references any more. None of this needs to know which window is involved.
//    - TabViewStore (per window): everything that needs per-window context — the
//      project directory, app overrides, and notification/search routing — plus the
//      create/update/search logic that reads and writes this registry's storage.
//

import AppKit
import WebKit

final class SurfaceRegistry {
    static let shared = SurfaceRegistry()
    private init() {}

    // MARK: - Storage

    /// Every surface's registry state, keyed by surface id (see `Entry`). Written only through
    /// `update`, which keeps an entry only while it holds something.
    private(set) var entries: [UUID: Entry] = [:]

    /// Mutate `id`'s entry — created empty if absent — and drop it when the mutation leaves it
    /// empty. The one write path into `entries`, so no caller can strand an empty record.
    @discardableResult
    func update<T>(_ id: UUID, _ body: (inout Entry) -> T) -> T {
        var entry = entries[id] ?? Entry()
        let result = body(&entry)
        entries[id] = entry.isEmpty ? nil : entry
        return result
    }

    /// The live coordinator of a browser or plugin tab's page.
    func coordinator(for id: UUID) -> WebView.Coordinator? { entries[id]?.coordinator }

    /// A surface's registered view.
    func view(for id: UUID) -> NSView? { entries[id]?.host?.view }

    /// The `Surface` a registered view was created or last updated from.
    func cachedSurface(for id: UUID) -> Surface? { entries[id]?.host?.surface }

    /// Remove and return a browser surface's stashed session state (`Entry.restoreState`).
    @discardableResult
    func takeRestoreState(for id: UUID) -> Any? {
        update(id) { entry in
            let state = entry.restoreState
            entry.restoreState = nil
            return state
        }
    }

    /// A browser surface's address field state (`Entry.addressField`), created on first use.
    func addressField(for id: UUID) -> AddressFieldModel {
        update(id) { entry in
            if let field = entry.addressField { return field }
            let field = AddressFieldModel(historyProvider: URLHistoryStore.shared)
            entry.addressField = field
            return field
        }
    }

    /// The ids of every surface with a registered view.
    var hostedIDs: [UUID] { entries.compactMap { $0.value.host == nil ? nil : $0.key } }

    /// Every open plugin app page — plugin tabs and toolbar wallpapers.
    var appPages: [AppPage] { entries.values.compactMap(\.appPage) }

    // MARK: Lifecycle state

    /// A surface's lifecycle beyond "live and referenced" (`Entry.lifecycle`): whether it is
    /// counting down to its reap. Separate from the entry's host and page, which stay the truth
    /// for what's actually materialized. A suspended tab isn't a lifecycle state: its tab
    /// records it (`Tab.suspension`), and the entry shows it as a host with no page.
    enum SurfaceLifecycle {
        /// Live and referenced by a tab — the default, which alone never keeps an entry.
        case open
        /// Closed by the user (`closeView`): rendered blank so a pane rendering one last time
        /// during teardown doesn't flash it; media suspended; reaped once `reapAt` passes —
        /// unless an undo re-references it first (revival to `.open`). `reapAt` folds the grace
        /// amount in: an ordinary close sets it a grace window out; an immediate close (a tab
        /// capturing mic/camera, whose capture must end at once) sets it to *now*, so the very
        /// next sweep reaps it — no separate teardown path.
        case closed(reapAt: Date)
        /// Unreferenced by any window (a moved surface's old home, a closing window): media
        /// suspended and reaped once `reapAt` passes, but still rendered — it may be re-homed
        /// live in another window. Immediate reap (`reapAt` = now) applies here too when a
        /// capturing surface is genuinely gone (its window closed), never on a re-home.
        case orphaned(reapAt: Date)
    }

    /// The surface's lifecycle state (`.open` when it has no entry).
    func lifecycle(for id: UUID) -> SurfaceLifecycle { entries[id]?.lifecycle ?? .open }

    /// Whether the surface's page has nothing left to recover: closed by the user and awaiting
    /// its reap, or with no live page (suspended). An orphan keeps its page — it may still be
    /// re-homed and rendered live.
    func isTornDown(_ id: UUID) -> Bool {
        isClosed(id) || webCoordinator(for: id) == nil
    }

    /// Whether the surface was closed by the user. `TabViewStore.view(for:)` renders it blank
    /// rather than rebuilding it, so a pane rendering once more during teardown can't revive it.
    func isClosed(_ id: UUID) -> Bool {
        if case .closed = lifecycle(for: id) { return true }
        return false
    }

    /// How long an unreferenced surface stays live before the sweep destroys it. Wide
    /// enough for an undo of a tab/window close to bring it back with full state.
    private static let graceInterval: TimeInterval = 60
    /// Periodic sweep so idle (render-less) surfaces still expire; runs only while
    /// something is stamped.
    private var sweepTimer: Timer?
    /// The referenced-surface union at the last GC. A pane switch, tab reorder, or config
    /// update fires the same SwiftUI change signals as a structural edit but leaves this
    /// set intact — so GC compares against it and skips its work when nothing changed,
    /// making GC effectively event-driven (it acts only when a reference appears or drops).
    private var lastReferenced: Set<UUID>?
    /// The surfaces the windows' tab trees held at the last GC, so the window-reference
    /// observers hear only of a change.
    private var lastWindowReferenced: Set<UUID> = []
    /// See `observeWindowReferences`.
    private var windowReferenceObservers: [(Set<UUID>) -> Void] = []
    /// Surfaces kept alive whether or not a window holds them, each mapped to the surface it's
    /// kept alive with (see `keepAlive`).
    private var keepAliveOwners: [UUID: UUID] = [:]
    /// Set while a coalesced GC is queued, so many change signals in one runloop turn
    /// (several windows syncing for one edit) collapse into a single sweep.
    private var gcScheduled = false

    // MARK: - Drag shield

    /// Install (or remove) the drag shield on the given surfaces' web views. During a window
    /// drag WebKit synthesizes spurious hover/highlight events on the page under the moving
    /// window; the shield (`window.deepscapeDragShield`, defined in WebView.dragShieldScript)
    /// covers the page with an inert, top-most, event-swallowing overlay for the duration of the
    /// drag. Scoped to the dragged window's visible surfaces (browser and plugin alike) so other
    /// windows' pages aren't touched. When the "Visualize draggable areas and drag overlays" debug
    /// setting is on, the overlay is tinted semitransparent red so its install/removal is
    /// observable.
    func setDragShield(_ active: Bool, surfaceIDs: [UUID]) {
        let verb = active ? "install" : "remove"
        // Pass the live debug-setting value into install() so the tint tracks the setting without
        // rebuilding the web views' user scripts.
        let args = active ? (AppSettings.shared.visualizeDragAreas.boolValue ? "true" : "false") : ""
        let call = "window.deepscapeDragShield && window.deepscapeDragShield.\(verb)(\(args))"
        let webViews = surfaceIDs.compactMap { webView(for: $0) }
        for webView in webViews {
            webView.evaluateJavaScript(call) { _, error in
                if let error {
                    sessionLog("SurfaceRegistry: drag shield \(verb) eval error: \(error.localizedDescription)")
                }
            }
        }
    }

    // MARK: - Plugin messaging

    func postPluginMessage(surfaceID: UUID, json: String) {
        guard let webView = entries[surfaceID]?.appPage?.coordinator.wkWebView else { return }
        webView.evaluateJavaScript("window.postMessage(\(json),'*')")
    }

    /// Save args a plugin app sent for one of its surfaces (its stdout `args` event) on the
    /// tab in whichever window currently hosts it. Dropped if no window references it.
    func savePluginArgs(surfaceID: UUID, appName: String, args: [String: String]) {
        guard let host = hostController(forSurface: surfaceID) else {
            sessionLog("SurfaceRegistry: args from \(appName) for \(surfaceID.uuidString.prefix(4)) dropped — no host window")
            return
        }
        host.applyPluginArgs(args, app: appName, forSurface: surfaceID)
    }

    // MARK: - Routing

    /// The Ghostty terminal of a terminal surface. nil for any other kind of surface.
    func terminal(for surfaceID: UUID?) -> TerminalContainer? {
        terminalHost(for: surfaceID)?.terminal
    }

    /// A terminal surface's registered view — the one place that knows a terminal surface is
    /// registered as a `TerminalHostView`. nil for any other kind of surface.
    private func terminalHost(for surfaceID: UUID?) -> TerminalHostView? {
        guard let surfaceID else { return nil }
        return view(for: surfaceID) as? TerminalHostView
    }

    /// The surface whose registered view is `view` or one of its ancestors — the surface that
    /// owns a first responder deep inside it (a page's `WKWebView`, a terminal). nil for a view
    /// outside every surface, such as the window's root SwiftUI hosting view.
    func surfaceID(containing view: NSView) -> UUID? {
        var node: NSView? = view
        while let candidate = node {
            if let id = entries.first(where: { $0.value.host?.view === candidate })?.key { return id }
            node = candidate.superview
        }
        return nil
    }

    /// The window whose tab tree currently contains `surfaceID` — which may differ from the one
    /// that created it, since surfaces move between windows. nil when no window references it.
    func hostController(forSurface surfaceID: UUID) -> WindowController? {
        WindowController.allControllers.first { controller in
            controller.allTabs.contains { $0.surfaceID == surfaceID }
        }
    }

    /// Deliver a surface's notification to the window that *currently* hosts it (the one
    /// whose tab tree contains the surface), rather than the window that created it — so a
    /// surface that has been moved/attached notifies the right window. Each window installs
    /// its own delivery closure on its `TabViewStore` facade (suppression + EventBus post);
    /// we invoke the host's. Dropped if no window currently references the surface.
    func deliverNotification(surfaceID: UUID, title: String, body: String, transient: Bool,
                             web: WebNotificationMeta? = nil,
                             options: TabNotificationOptions = TabNotificationOptions()) {
        guard let host = hostController(forSurface: surfaceID) else {
            sessionLog("SurfaceRegistry: notification for \(surfaceID.uuidString.prefix(4)) dropped — no host window")
            return
        }
        host.tabViewStore?.onTabNotification?(surfaceID, title, body, transient, web, options)
    }

    /// Post a surface's event to the `EventBus`, attributed to the tab that currently hosts it
    /// (see `deliverNotification`), for subscribers such as plugin apps (`PluginManager`). It
    /// isn't persisted, so it never rings the tab.
    func postEvent(surfaceID: UUID, type: String, payload: [String: String]) {
        var payload = payload
        payload["surfaceID"] = surfaceID.uuidString
        EventBus.shared.post(type: type,
                             sourceTabID: hostController(forSurface: surfaceID)?.tabID(forSurface: surfaceID),
                             payload: payload, persist: false)
    }

    /// Deliver a JS-dialog attention cue to the window that currently hosts the surface (which
    /// may differ from the one that created it), mirroring `deliverNotification`'s routing. The
    /// host rings the owning tab unless it's the tab in view. Dropped if no window references it.
    func deliverDialogAttention(surfaceID: UUID) {
        guard let host = hostController(forSurface: surfaceID) else {
            sessionLog("SurfaceRegistry: dialog attention for \(surfaceID.uuidString.prefix(4)) dropped — no host window")
            return
        }
        host.tabViewStore?.onTabDialog?(surfaceID)
    }

    /// A surface's JS dialog was dismissed: return keyboard focus to it in whichever window now
    /// hosts it, without raising that window (see `WindowController.focusSurfaceInPlace`). Focus
    /// returning to the owning surface is what makes its tab the active one and clears its
    /// pending-dialog highlight. Dropped if no window references the surface.
    func focusDialogOwner(surfaceID: UUID) {
        guard let host = hostController(forSurface: surfaceID) else { return }
        host.focusSurfaceInPlace(surfaceID)
    }

    /// Bring a surface to the foreground: focus its owning tab in whichever window currently
    /// hosts it, make that window key, and activate the app. Used when a system-notification
    /// banner is clicked, and by `AppMenuActions.showBuiltInPage` to reuse an open Settings /
    /// Theme Preview page. Dropped if no window references the surface.
    func revealSurface(surfaceID: UUID) {
        guard let host = hostController(forSurface: surfaceID) else {
            sessionLog("SurfaceRegistry: reveal for \(surfaceID.uuidString.prefix(4)) dropped — no host window")
            return
        }
        host.focusSurface(surfaceID)
    }

    /// The first browser surface, in any window, whose page satisfies `matches` — judged by its
    /// live URL when the web view exists, else by the tab's seed/restored URL (a restored tab
    /// that hasn't been opened yet has no web view). nil when no tab qualifies.
    func browserSurface(where matches: (URL) -> Bool) -> UUID? {
        for tab in WindowController.allControllers.flatMap(\.allTabs) {
            guard let surface = tab.surface, let browser = surface.browser else { continue }
            if let url = coordinator(for: surface.id)?.wkWebView?.url ?? browser.url, matches(url) {
                return surface.id
            }
        }
        return nil
    }

    /// Whether what a surface's page opens stays behind the selected tab: a program controls the
    /// page, and opened it through a command or while the user is elsewhere. A link the user
    /// clicks in a controlled tab opens as usual.
    func opensBehind(_ surfaceID: UUID, in host: WindowController) -> Bool {
        let control = SurfaceControlStore.shared
        return control.isControlled(surfaceID) && (control.isBusy(surfaceID) || !host.isInUse(surfaceID))
    }

    /// Open `url` in a new tab next to the source surface, in whichever window currently
    /// hosts it (surfaces can move between windows). Dropped if no window references it.
    /// `background` opens the tab without selecting it (middle-/command-click).
    func openNewTab(fromSurface surfaceID: UUID, url: URL, background: Bool) {
        guard let host = hostController(forSurface: surfaceID) else {
            sessionLog("SurfaceRegistry: new-tab request for \(surfaceID.uuidString.prefix(4)) dropped — no host window")
            return
        }
        host.tabViewStore?.onOpenNewTab?(surfaceID, url, background || opensBehind(surfaceID, in: host))
    }

    /// Open dropped `files` in new browser tabs next to the source surface, in whichever window
    /// currently hosts it, selecting the first. Dropped if no window references it.
    func openDroppedFiles(_ files: [URL], fromSurface surfaceID: UUID) {
        guard let host = hostController(forSurface: surfaceID) else {
            sessionLog("SurfaceRegistry: file drop on \(surfaceID.uuidString.prefix(4)) dropped — no host window")
            return
        }
        host.openFilesInNewTabs(files, fromSurface: surfaceID)
    }

    /// Make files dropped on `host` — a browser or blank tab's surface — open in new tabs
    /// beside it. The one place a host gets its drop route, whichever path built it
    /// (`TabViewStore.createView`, `registerLiveBrowserSurface`).
    func acceptFileDrops(on host: SurfaceHostView, surfaceID: UUID) {
        host.onDropFiles = { files in
            SurfaceRegistry.shared.openDroppedFiles(files, fromSurface: surfaceID)
        }
    }

    /// Adopt a popup's already-live tab (`window.open()`) into the window hosting the opener
    /// surface — next to it as a new tab, or as its own window when the page requested an
    /// explicit size and it needn't stay behind (`opensBehind`). Its surface is already registered
    /// here, so it reparents with no reload, keeping the opener link intact. Dropped if no window
    /// references the opener.
    func openPopup(fromSurface surfaceID: UUID, liveTab: Tab, asNewWindow: Bool, features: WKWindowFeatures) {
        guard let host = hostController(forSurface: surfaceID) else {
            sessionLog("SurfaceRegistry: popup request for \(surfaceID.uuidString.prefix(4)) dropped — no host window")
            return
        }
        let background = opensBehind(surfaceID, in: host)
        host.adoptPopupTab(liveTab, fromSurface: surfaceID, asNewWindow: asNewWindow && !background,
                           features: features, background: background)
    }

    /// A surface's page called `window.close()`: close the tab that owns it (or its window,
    /// if that tab is the window's whole content). Dropped if no window references it.
    func closePopup(surfaceID: UUID) {
        guard let host = hostController(forSurface: surfaceID) else { return }
        host.closeSurfaceTab(surfaceID)
    }

    /// Relay a browser surface's new auto-title to the window that currently hosts it, which
    /// applies it to the owning tab (only if that tab's title is still auto-managed). Dropped
    /// if no window references the surface.
    func deliverAutoTitle(surfaceID: UUID, title: String) {
        guard let host = hostController(forSurface: surfaceID) else { return }
        host.tabViewStore?.onAutoTitle?(surfaceID, title)
    }

    /// Relay a browser surface's live URL change to the window that currently hosts it, so it
    /// can reveal the URL bar when the page has navigated away from its initial URL. Dropped
    /// if no window references the surface.
    func deliverLiveURL(surfaceID: UUID, url: URL?) {
        guard let host = hostController(forSurface: surfaceID) else { return }
        host.tabViewStore?.onLiveURL?(surfaceID, url)
        LayoutSync.shared.noteChange()
    }

    // MARK: - Keep-alive

    /// Keep `surfaceID` alive whether or not a window holds it: the GC never reaps it, and
    /// closing its tab or window only takes it out of the tree (`closeView` passes over it). Its
    /// media is suspended and resumed with `owner`'s. For a surface that lives in no window
    /// part of the time — an app's owned pane, hidden (see `OwnedPane`).
    func keepAlive(_ surfaceID: UUID, with owner: UUID) {
        keepAliveOwners[surfaceID] = owner
    }

    /// Return `surfaceID` to the ordinary rules: unreferenced by any window, it's reaped like
    /// any orphan.
    func endKeepAlive(_ surfaceID: UUID) {
        keepAliveOwners.removeValue(forKey: surfaceID)
    }

    func isKeptAlive(_ surfaceID: UUID) -> Bool { keepAliveOwners[surfaceID] != nil }

    /// Calls `observer` with the surfaces the windows' tab trees hold whenever that set changes —
    /// a tab added, closed or moved out of every window. Runs from GC, after the change settles,
    /// and leaves out a window that is closing.
    func observeWindowReferences(_ observer: @escaping (Set<UUID>) -> Void) {
        windowReferenceObservers.append(observer)
    }

    // MARK: - Lifecycle (context-free)

    /// Register a browser surface whose page was built before any tab showed it — a popup, a
    /// silent-redirect probe, an app's owned pane — so the tab that shows `surface` gets this
    /// live page from `TabViewStore.view(for:)` instead of building and loading another.
    /// `coordinator` is for a caller holding an unwired one (a probe's), which teardown must
    /// still find; wiring registers a coordinator itself (`TabViewStore.wireWebSurface`).
    func registerLiveBrowserSurface(_ surface: Surface, page: WebViewContainer,
                                    coordinator: WebView.Coordinator? = nil) {
        let host = WebHostView(page: page)
        if surface.app == .browser { acceptFileDrops(on: host, surfaceID: surface.id) }
        update(surface.id) {
            $0.host = Host(view: host, surface: surface)
            if let coordinator { $0.coordinator = coordinator }
        }
    }

    /// Destroy a surface's live view and drop all its bookkeeping. Transient teardown
    /// that may recreate (e.g. an app-type change); does NOT tombstone.
    func removeView(for surfaceID: UUID) {
        if let view = view(for: surfaceID) {
            sessionLog("SurfaceRegistry: removeView \(surfaceID.uuidString.prefix(4)) \(type(of: view))")
            terminal(for: surfaceID)?.destroySurface()
        }
        tearDownPage(for: surfaceID)
        update(surfaceID) { $0.host = nil }
        // Deliberately leaves the surface fields (lifecycle, restore state): the sweep and
        // wake clear them explicitly when a surface is truly gone or revived.
    }

    /// Destroy a web surface's page — its web view (and web content process), coordinator, app
    /// session and find state — while its registered host view stays, so the page can be
    /// rebuilt in place (recycle, wake). Part of `removeView` too. No-op without a page.
    func tearDownPage(for surfaceID: UUID) {
        if let coordinator = coordinator(for: surfaceID), let webView = coordinator.wkWebView {
            // Drop this surface's media state (mic/camera/audio), so a closed call tab can't
            // strand the display-sleep assertion or leave a stale tab icon (deinit is a
            // backstop, but WebKit may park the process warm, delaying it).
            coordinator.mediaObserver?.invalidate()
            // Unhook the URL bar first: `destroy` blanks the page, and a bar still bound to
            // this coordinator would otherwise pick up its `about:blank` as the tab's address.
            coordinator.onDisplayURLChanged = nil
            coordinator.addressBar = nil
            // A suspended or recycled page has left its container's host by now; the host is
            // reached by surface instead.
            (webView.superview as? WebViewContainer)?.closeDialogs()
            (view(for: surfaceID) as? WebHostView)?.dialogs.pageClosed()
            coordinator.cancelHeldFilePicker()
            WebView.destroy(webView)
            coordinator.wkWebView = nil
        }
        // `AppPage.close` drops its own `appPage` field.
        entries[surfaceID]?.appPage?.close()
        update(surfaceID) {
            $0.coordinator = nil
            $0.search = nil
        }
    }

    /// Close a surface for good (a tab/pane closed by the user). Ordinarily it is NOT destroyed
    /// now: its render is blanked (so a collapsing pane doesn't flash it) and it is stamped for
    /// deferred reaping, so an undo within the grace window can revive it with full state. The
    /// sweep destroys it once its deadline passes without a new reference.
    ///
    /// A surface actively capturing mic/camera (a live call) instead gets a *zero* grace window
    /// (`closeGrace`), so the sweep this call triggers reaps it at once: the grace window only
    /// suspends playback, which does not stop `getUserMedia` — the camera/mic would otherwise
    /// stay live for the whole grace window while WebKit parks the process warm. Privacy wins
    /// over undo; the reap fires the `_close` SPI, ending the web content process and its capture.
    func closeView(for surfaceID: UUID?) {
        guard let surfaceID else { return }
        // A kept-alive surface outlives its tab (see `keepAlive`).
        guard !isKeptAlive(surfaceID) else { return }
        beginGrace(surfaceID, blanked: true, grace: closeGrace(for: surfaceID), now: Date())
        sweepExpired()
    }

    /// Request a garbage-collection pass, coalesced to the end of the current runloop turn.
    /// Callers that fire on any tab-tree change (`syncStore`) use this so redundant signals
    /// collapse into one sweep; the `gcUnreferenced` union guard then skips it entirely when
    /// nothing actually became unreferenced. Immediate variants (`gcUnreferenced(excluding:)`
    /// on window close) stay synchronous.
    func setNeedsGC() {
        guard !gcScheduled else { return }
        gcScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.gcScheduled = false
            self?.gcUnreferenced()
        }
    }

    /// Garbage-collect surfaces no longer referenced by any window's tabs — the global
    /// union across `WindowController.allControllers`, so one window's GC never reaps a
    /// surface another window still shows. Unreferenced surfaces are **stamped**, not
    /// destroyed (deferred GC): they stay live through the grace window and a sweep reaps
    /// them, unless re-referenced first (which revives them). `excluding` drops a window
    /// that is closing but has not yet left the controller registry, so its surfaces are
    /// stamped promptly. Being referenced clears any pending stamp/blank (revival).
    ///
    /// `destroyingCapturers` (set on window close) destroys a newly-orphaned surface that is
    /// actively capturing mic/camera at once rather than stamping it: an orphan's grace window
    /// only suspends playback, not `getUserMedia`, so a call in a closed window would keep the
    /// camera/mic live for the whole grace window. Off for the ordinary path, where an orphan
    /// may be re-homed live in another window (a drag-move) and must not lose its capture.
    func gcUnreferenced(excluding excluded: WindowController? = nil, destroyingCapturers: Bool = false) {
        var referenced = Set<UUID>()
        for controller in WindowController.allControllers where controller !== excluded {
            referenced.formUnion(controller.allTabs.compactMap(\.surfaceID))
        }
        if referenced != lastWindowReferenced {
            lastWindowReferenced = referenced
            for observer in windowReferenceObservers { observer(referenced) }
        }
        referenced.formUnion(keepAliveOwners.keys)
        // Skip the sweep when the referenced union is unchanged since the last GC: a new
        // orphan can only appear by an id *leaving* the union, so an unchanged set means
        // there is nothing new to stamp and nothing to revive. This is what turns a
        // per-change trigger into effectively per-structural-change work.
        if referenced == lastReferenced { return }
        lastReferenced = referenced
        let now = Date()
        for id in hostedIDs {
            if referenced.contains(id) {
                // Revive a surface that was counting down but is referenced again (undo, a move
                // between windows).
                switch lifecycle(for: id) {
                case .closed, .orphaned:
                    update(id) { $0.lifecycle = .open }
                    unsuspendMedia(id)
                case .open:
                    break
                }
            } else {
                // Unreferenced: start the reap countdown — but never downgrade a user-closed
                // surface (which stays blanked) to a plain orphan.
                if case .closed = lifecycle(for: id) { continue }
                // A capturing surface that is genuinely gone (window close) gets a zero grace
                // window so the sweep below reaps it at once, ending its camera/mic; a re-home
                // (`destroyingCapturers` off) keeps the full grace window so it survives.
                let grace = destroyingCapturers ? closeGrace(for: id) : Self.graceInterval
                beginGrace(id, blanked: false, grace: grace, now: now)
            }
        }
        // A suspended tab's stashed session state outlives its host when that is removed
        // (`removeView` keeps it, e.g. on an app-type change), and the loop above sees only
        // hosted surfaces. Once no window references the surface, nothing can restore it: drop
        // it rather than keeping it for the life of the app. Keyed on the stash, not on "no
        // host": a toolbar wallpaper's page has no host and no tab either.
        for (id, entry) in entries where !referenced.contains(id) && entry.host == nil
            && entry.restoreState != nil {
            update(id) { $0.restoreState = nil }
        }
        sweepExpired(now: now)
    }

    /// Begin (or tighten) a surface's grace-window countdown — `.closed` (blanked; user-closed)
    /// or `.orphaned` (still rendered; unreferenced) — to reap `grace` seconds from `now`. The
    /// stored `reapAt` is the *earliest* of any pending deadline and this one, so a repeat with
    /// the ordinary window preserves the original clock (never pushing the reap later), while an
    /// immediate close (`grace` == 0) always pulls an already-pending reap forward to now. On
    /// first entry it suspends the surface's media and starts the sweep timer.
    private func beginGrace(_ surfaceID: UUID, blanked: Bool, grace: TimeInterval = SurfaceRegistry.graceInterval, now: Date) {
        let existing = reapDeadline(surfaceID)
        let reapAt = min(now.addingTimeInterval(grace), existing ?? .distantFuture)
        update(surfaceID) { $0.lifecycle = blanked ? .closed(reapAt: reapAt) : .orphaned(reapAt: reapAt) }
        if existing == nil {
            suspendMedia(surfaceID)
            scheduleSweepIfNeeded()
        }
    }

    /// The grace window for closing a surface: zero (reap at once) when it is capturing
    /// mic/camera, so its `getUserMedia` ends immediately instead of outliving the tab; the full
    /// `graceInterval` otherwise. The single place the immediate-reap rule is decided.
    private func closeGrace(for surfaceID: UUID) -> TimeInterval {
        SurfaceMediaStateStore.shared.state(for: surfaceID).isCapturing ? 0 : Self.graceInterval
    }

    /// The deadline at which a surface counting down (`.closed`/`.orphaned`) is reaped, else nil.
    private func reapDeadline(_ surfaceID: UUID) -> Date? {
        switch lifecycle(for: surfaceID) {
        case .closed(let reapAt), .orphaned(let reapAt): return reapAt
        case .open: return nil
        }
    }

    // MARK: - Media suspension of grace-window surfaces

    /// Suspend a just-stamped (grace-window) surface's media so a closed tab stops being
    /// audible or active while it waits to be reaped or revived. Terminals intentionally keep
    /// running — an undo should restore the live shell and any running command — so only web
    /// surfaces are affected: all media playback is suspended (stopping audio, pausing video),
    /// and WebKit throttles a windowless view's timers on its own. Idempotent per stamp (only
    /// ever called when a surface newly begins its grace window).
    /// The surfaces kept alive with it go quiet too (see `keepAlive`).
    private func suspendMedia(_ surfaceID: UUID) {
        for id in [surfaceID] + keptAlive(with: surfaceID) {
            webView(for: id)?.setAllMediaPlaybackSuspended(true)
        }
    }

    /// Resume a surface revived within its grace window (referenced again), undoing `suspendMedia`.
    private func unsuspendMedia(_ surfaceID: UUID) {
        for id in [surfaceID] + keptAlive(with: surfaceID) {
            webView(for: id)?.setAllMediaPlaybackSuspended(false)
        }
    }

    private func keptAlive(with owner: UUID) -> [UUID] {
        keepAliveOwners.filter { $0.value == owner }.map(\.key)
    }

    /// The `WKWebView` backing a surface, whether it's a browser tab or a plugin.
    private func webView(for surfaceID: UUID) -> WKWebView? {
        webCoordinator(for: surfaceID)?.wkWebView
    }

    /// The coordinator of a web-backed surface, whether it's a browser tab or a plugin.
    private func webCoordinator(for surfaceID: UUID) -> WebView.Coordinator? {
        coordinator(for: surfaceID) ?? entries[surfaceID]?.appPage?.coordinator
    }

    /// The hint navigator of a surface, for the leader `n` command to drive (see `HintNavigating`):
    /// a browser tab's `HintNavigationController` or a terminal's `TerminalHintController`. Plugin
    /// surfaces are excluded, as they carry neither the hint content script nor its per-tab
    /// coordinator.
    func hintController(forSurface surfaceID: UUID) -> (any HintNavigating)? {
        coordinator(for: surfaceID)?.hintController ?? terminalHost(for: surfaceID)?.hintController
    }

    /// Open a surface's context menu from the keyboard (leader `/`), where a right-click at the
    /// pointer would (at the content's center when the pointer is elsewhere). A page's menu comes
    /// from WebKit, which builds it from what lies under a click (see KeyboardContextMenu); a
    /// terminal's menu is popped directly, because a click would also reach the program running
    /// in it as a mouse press.
    func showContextMenu(forSurface surfaceID: UUID) {
        if let terminal = terminal(for: surfaceID) {
            terminal.showContextMenu()
        } else {
            webCoordinator(for: surfaceID)?.keyboardContextMenu.open()
        }
    }

    /// Destroy surfaces whose reap deadline has passed. Called after every GC/close (so a
    /// zero-grace immediate close is reaped in the same turn) and by the periodic timer.
    func sweepExpired(now: Date = Date()) {
        let expired = entries.keys.filter { id in
            guard let reapAt = reapDeadline(id) else { return false }
            return now >= reapAt
        }
        if !expired.isEmpty {
            sessionLog("SurfaceRegistry: sweeping \(expired.count) expired surface(s): \(expired.map { $0.uuidString.prefix(4) })")
        }
        for id in expired { reap(id) }
        scheduleSweepIfNeeded()
    }

    /// Destroy a surface that is gone for good — its view and page — and drop its whole entry,
    /// surface fields included (a suspended tab's stash among them).
    private func reap(_ id: UUID) {
        removeView(for: id)
        entries.removeValue(forKey: id)
    }

    private func scheduleSweepIfNeeded() {
        let counting = entries.keys.contains { reapDeadline($0) != nil }
        if !counting {
            sweepTimer?.invalidate()
            sweepTimer = nil
        } else if sweepTimer == nil {
            sweepTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
                self?.sweepExpired()
            }
        }
    }
}
