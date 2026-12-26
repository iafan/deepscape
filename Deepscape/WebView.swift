//
//  WebView.swift
//  Deepscape
//
//  Created by Igor Afanasyev on 2/12/26.
//

import WebKit
import AppKit
import SwiftUI

enum WebView {
    /// When true, every page's `console.*` output and uncaught errors are forwarded to the host
    /// and written to the debug log (see `consoleLoggerScript` + the `logger` message handler).
    /// Off by default; enable by launching with the environment variable
    /// `DEBUG_SEND_CONSOLE_MESSAGES_TO_HOST=1` (e.g. via the Xcode scheme's Run → Arguments).
    static let sendConsoleMessagesToHost: Bool = {
        guard let value = ProcessInfo.processInfo.environment["DEBUG_SEND_CONSOLE_MESSAGES_TO_HOST"] else {
            return false
        }
        return ["1", "true", "yes"].contains(value.lowercased())
    }()

    private static let consoleLoggerScript = WKUserScript(
        source: """
            (function() {
                const levels = ['log', 'warn', 'error', 'info', 'debug'];
                levels.forEach(function(level) {
                    const original = console[level];
                    console[level] = function() {
                        const args = Array.from(arguments).map(function(a) {
                            try { return typeof a === 'object' ? JSON.stringify(a) : String(a); }
                            catch(e) { return String(a); }
                        });
                        window.webkit.messageHandlers.logger.postMessage(level + ': ' + args.join(' '));
                        original.apply(console, arguments);
                    };
                });
                window.addEventListener('error', function(e) {
                    window.webkit.messageHandlers.logger.postMessage(
                        'uncaught: ' + e.message + ' at ' + e.filename + ':' + e.lineno + ':' + e.colno
                    );
                });
                window.addEventListener('unhandledrejection', function(e) {
                    window.webkit.messageHandlers.logger.postMessage(
                        'unhandledrejection: ' + String(e.reason)
                    );
                });
            })();
            """,
        injectionTime: .atDocumentStart,
        forMainFrameOnly: false
    )

    /// Defines `window.deepscapeDragShield` with `install()` / `remove()`. The host installs
    /// the shield for the duration of a window drag (see `WindowDragView`) and removes it after.
    /// The shield is a fixed, full-viewport, top-most div that captures and swallows every
    /// pointer event, so WebKit's spurious hover/highlight events generated while the window
    /// moves land on an inert overlay instead of the page's real elements.
    ///
    /// When the "Visualize draggable areas and drag overlays" debug setting is on, the overlay is
    /// painted semitransparent red so its install/removal is visible; otherwise it's fully
    /// transparent. `install(debug)` reads the flag at each drag start (the host passes the live
    /// setting value), so toggling the setting takes effect without rebuilding the web views.
    private static let dragShieldScript: WKUserScript = {
        return WKUserScript(
            source: """
                (function() {
                    if (window.deepscapeDragShield) return;
                    var el = null;
                    window.deepscapeDragShield = {
                        install: function(debug) {
                            if (el) return;
                            el = document.createElement('div');
                            el.setAttribute('data-deepscape-drag-shield', '');
                            var s = el.style;
                            s.position = 'fixed';
                            s.left = '0'; s.top = '0'; s.right = '0'; s.bottom = '0';
                            s.width = '100vw'; s.height = '100vh';
                            s.margin = '0'; s.padding = '0'; s.border = '0';
                            s.zIndex = '2147483647';
                            s.cursor = 'default';
                            s.pointerEvents = 'auto';
                            // DEBUG: tint the shield red so its install/removal is observable.
                            if (debug) { s.background = 'rgba(255,0,0,0.25)'; }
                            (document.body || document.documentElement).appendChild(el);
                        },
                        remove: function() {
                            if (!el) return;
                            el.remove();
                            el = null;
                        }
                    };
                })();
                """,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        )
    }()

    private static func userScript(for scriptURL: URL) -> WKUserScript {
        if scriptURL.scheme == nil || scriptURL.scheme == "file" {
            let contents = (try? String(contentsOf: scriptURL, encoding: .utf8)) ?? ""
            return WKUserScript(source: contents, injectionTime: .atDocumentStart, forMainFrameOnly: false)
        } else {
            let escaped = scriptURL.absoluteString
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "'", with: "\\'")
            let js = """
                (function() {
                    var s = document.createElement('script');
                    s.src = '\(escaped)';
                    (document.head || document.documentElement).appendChild(s);
                })();
                """
            return WKUserScript(source: js, injectionTime: .atDocumentStart, forMainFrameOnly: false)
        }
    }

    /// `appPage` picks the plugin-app variant of scripts that trust an app's own page (see
    /// `NamedTargetBridge`, `FileSystemAPIBridge`).
    private static func addAllScripts(to controller: WKUserContentController, injectScripts: [URL],
                                      extraUserScripts: [WKUserScript], appPage: Bool) {
        if sendConsoleMessagesToHost {
            controller.addUserScript(consoleLoggerScript)
        }
        controller.addUserScript(PageFind.userScript)
        controller.addUserScript(dragShieldScript)
        controller.addUserScript(DeepscapeBridge.userScript)
        controller.addUserScript(appPage ? FileSystemAPIBridge.appPageUserScript : FileSystemAPIBridge.userScript)
        controller.addUserScript(NotificationAPIBridge.userScript)
        // Opt-in Bluetooth-buzz workaround: force browser-side echo cancellation / noise
        // suppression off so WebKit stays off macOS's VoiceProcessingIO path (see
        // MediaCaptureShim). Read live, so a fresh tab reflects the current setting.
        if AppSettings.shared.downgradeAudioCapabilities.boolValue {
            controller.addUserScript(MediaCaptureShim.userScript)
        }
        // Read live, so a fresh page reflects the current setting (mirrors MediaCaptureShim).
        if AppSettings.shared.showLinkURLOnHover.boolValue {
            controller.addUserScript(LinkHoverBridge.userScript)
        }
        // Keyboard hint navigation: injects a dormant `window.__dsHints` the
        // leader `n` command drives on demand (see HintNavigation). Read live, like the shims above.
        if AppSettings.shared.keyboardHintNavigation.boolValue {
            controller.addUserScript(HintNavigation.userScript)
        }
        controller.addUserScript(PrintPageSizeProbe.userScript)
        controller.addUserScript(FileAccessBridge.userScript)
        controller.addUserScript(ThemeStylesheet.userScript)
        controller.addUserScript(KeyboardContextMenu.userScript)
        controller.addUserScript(appPage ? NamedTargetBridge.appPageUserScript : NamedTargetBridge.userScript)
        for scriptURL in injectScripts {
            controller.addUserScript(userScript(for: scriptURL))
        }
        // Caller-supplied scripts (e.g. a probe's document-visibility spoof) — added last so
        // they run after the standard injects.
        for script in extraUserScripts { controller.addUserScript(script) }
    }

    /// Rebuild a live web view's entire user-script set: drop every script and re-add the ones
    /// it was created with (`Coordinator.scriptSetup`; message handlers are untouched —
    /// `removeAllUserScripts` only clears scripts). Used by `AdBlockManager` when toggling ad
    /// blocking, which must be able to *remove* the tier-2 engine scripts — WebKit has no
    /// single-script removal, so the only way is to clear all and reinstall the ones that
    /// should stay. The caller re-adds the tier-2 scripts afterwards when ad blocking is on.
    /// Only affects the next navigation; scripts already executed on the live page are
    /// unaffected.
    static func reinstallUserScripts(for coordinator: Coordinator) {
        guard let controller = coordinator.contentController else { return }
        let setup = coordinator.scriptSetup
        controller.removeAllUserScripts()
        addAllScripts(to: controller, injectScripts: setup.injectScripts,
                      extraUserScripts: setup.extraUserScripts, appPage: setup.appPage)
    }

    /// Load `url` in `webView`. A local file may read the folder `readAccess` names, else the
    /// widest folder granted to its pages (see `FileAccessGrants`), else its own folder.
    static func load(_ url: URL, in webView: WKWebView, readAccess: URL? = nil) {
        sessionLog("WebView: loading \(url.absoluteString)")
        if url.isFileURL {
            let folder = readAccess ?? FileAccessGrants.shared.readAccessFolder(
                forPage: url, store: webView.configuration.websiteDataStore)
            (webView.navigationDelegate as? Coordinator)?.fileReadAccess = folder
            webView.loadFileURL(url, allowingReadAccessTo: folder)
        } else {
            webView.load(URLRequest(url: url))
        }
    }

    /// Tear a web view down for good: stop and blank its page, take it out of the view tree,
    /// and close it (private `_close` SPI) so WebKit releases the web content process now,
    /// instead of parking it warm in its process cache. The `_close` call is guarded — a
    /// harmless no-op if the selector ever disappears.
    static func destroy(_ webView: WKWebView) {
        webView.stopLoading()
        webView.loadHTMLString("", baseURL: nil)
        webView.removeFromSuperview()
        let closeSelector = NSSelectorFromString("_close")
        if webView.responds(to: closeSelector) {
            webView.perform(closeSelector)
        }
    }

    /// Create a WKWebView with optional URL and inject scripts, hosted in a WebViewContainer.
    /// Returns the container, the webview, and the coordinator that manages navigation/downloads.
    /// Pass a `schemeHandler` to register the `deepscape://` URL scheme (e.g. `deepscape://app/<name>/…`, `deepscape://resources/…`).
    /// Pass `configuration` to adopt the child config WebKit hands to `createWebViewWith`
    /// for a `window.open()` popup — reusing it (not a fresh one) is what preserves the
    /// `window.opener` link back to the page that opened it. In that case `url` is left nil:
    /// WebKit drives the popup's initial navigation itself once the web view is returned.
    /// Pass `dataStore` to isolate this tab's storage in a specific browsing session (e.g.
    /// a privacy window's ephemeral, in-memory store). `nil` uses WebKit's default persistent
    /// store. Ignored when adopting a popup `configuration`, which already carries the
    /// opener's store (see `createWebViewWith`).
    static func createWebView(
        url: URL? = nil,
        injectScripts: [URL] = [],
        schemeHandler: WKURLSchemeHandler? = nil,
        enableAdBlock: Bool = false,
        userInitiatedLoad: Bool = false,
        dataStore: WKWebsiteDataStore? = nil,
        configuration: WKWebViewConfiguration? = nil,
        extraUserScripts: [WKUserScript] = [],
        appPage: Bool = false
    ) -> (WebViewContainer, WKWebView, Coordinator) {
        let coordinator = Coordinator()

        let config = configuration ?? WKWebViewConfiguration()
        if configuration != nil {
            // An adopted popup config shares the opener's user content controller, which
            // already holds the opener's message handlers, scripts and content rules. Adding
            // a handler name twice raises an uncatchable NSException that terminates the app,
            // and clearing the shared controller would unhook the opener's bridges, so the
            // popup gets a controller of its own for the setup below. The `window.opener` link
            // lives in the configuration itself, which is kept.
            config.userContentController = WKUserContentController()
        }
        // Browsing-session isolation: a non-default store (e.g. a privacy window's ephemeral
        // in-memory store) keeps this tab's cookies/storage/cache out of normal browsing. A
        // popup adopts its opener's `configuration`, which already carries the right store, so
        // never override that. Record whether the resulting store is ephemeral, so credential
        // handling below can avoid writing to disk.
        if let dataStore, configuration == nil {
            config.websiteDataStore = dataStore
        }
        coordinator.usesEphemeralStore = !config.websiteDataStore.isPersistent
        config.preferences.isElementFullscreenEnabled = true
        config.preferences.setValue(true, forKey: "developerExtrasEnabled")
        // WebKit navigates back on Backspace when no editable element has focus (legacy Safari
        // behavior, on by default for WKWebView), so a stray Backspace after clicking page
        // background would silently leave the page.
        config.preferences.setValue(false, forKey: "backspaceKeyNavigationEnabled")
        BrowserSettingsSync.applyPreferences(to: config.preferences)
        // Expose getDisplayMedia (screen sharing). WKWebView hides screen capture behind an
        // off-by-default WebKit feature flag, so pages like Google Meet feature-detect it as
        // missing and disable their Share button. Turning it on lets WebKit drive the native
        // ScreenCaptureKit window/screen picker, matching Safari. The actual capture is still
        // gated by the macOS Screen Recording TCC prompt on first use. Camera/mic capture is
        // additionally gated by our requestMediaCapturePermission delegate below.
        config.preferences.setValue(true, forKey: "screenCaptureEnabled")
        if sendConsoleMessagesToHost {
            config.userContentController.add(coordinator, name: "logger")
        }
        config.userContentController.addScriptMessageHandler(coordinator.bridge, contentWorld: .page, name: "deepscape")
        config.userContentController.addScriptMessageHandler(coordinator.fileSystemBridge, contentWorld: .page, name: "fileSystemAPI")
        config.userContentController.addScriptMessageHandler(coordinator.notificationBridge, contentWorld: .page, name: "notificationAPI")
        coordinator.linkHoverBridge.onHover = { [weak coordinator] href in
            coordinator?.setStatus(LinkHoverBridge.statusText(for: href), from: .linkHover)
        }
        config.userContentController.add(coordinator.linkHoverBridge, contentWorld: .page, name: LinkHoverBridge.handlerName)
        coordinator.isAppPage = appPage
        coordinator.namedTargetBridge.trustsAppPage = appPage
        config.userContentController.add(coordinator.namedTargetBridge, contentWorld: .page, name: NamedTargetBridge.handlerName)
        // Hint navigation (all frames): the handler lives in the isolated hint world so the page
        // world can't reach it. Frames post `register`/`scroll` here; native drives them back via
        // evaluateJavaScript(in: frame, in: world). See HintNavigationController.
        config.userContentController.add(coordinator.hintController, contentWorld: HintNavigation.world, name: HintNavigation.handlerName)
        // Frames linking `deepscape://theme.css` register here, in the theme stylesheet's
        // isolated world, so a theme color change reaches them live (see ThemeStylesheet).
        config.userContentController.add(coordinator.themeStylesheetController, contentWorld: ThemeStylesheet.world, name: ThemeStylesheet.handlerName)
        // Every frame registers here, in the keyboard context menu's isolated world, so leader `/`
        // can arm whichever frame its click lands in (see KeyboardContextMenu).
        config.userContentController.add(coordinator.keyboardContextMenu, contentWorld: KeyboardContextMenu.world, name: KeyboardContextMenu.handlerName)
        config.userContentController.add(coordinator, contentWorld: .page, name: PrintPageSizeProbe.handlerName)
        coordinator.fileAccessBridge.onBlockedFiles = { [weak coordinator] files in
            coordinator?.handleBlockedFiles(files)
        }
        coordinator.fileAccessBridge.onOutsideLink = { [weak coordinator] url in
            coordinator?.followOutsideLink(url)
        }
        config.userContentController.add(coordinator.fileAccessBridge, contentWorld: FileAccessBridge.world,
                                          name: FileAccessBridge.handlerName)
        addAllScripts(to: config.userContentController, injectScripts: injectScripts,
                      extraUserScripts: extraUserScripts, appPage: appPage)

        // Every web view, so a later Settings change reaches it (see BrowserSettingsSync).
        BrowserSettingsSync.shared.register(coordinator)

        // Ad blocking (browser tabs only): register the coordinator so the manager can add
        // the compiled lists / tier-2 scripts and keep this tab in sync when the rules folder
        // changes or the user toggles ad blocking in Settings. The controller and script setup
        // are stashed on the coordinator first so a live toggle can rebuild them.
        coordinator.contentController = config.userContentController
        coordinator.scriptSetup = .init(injectScripts: injectScripts, extraUserScripts: extraUserScripts,
                                        appPage: appPage)
        if enableAdBlock {
            AdBlockManager.shared.register(coordinator: coordinator)
        }

        if let schemeHandler, config.urlSchemeHandler(forURLScheme: "deepscape") == nil {
            config.setURLSchemeHandler(schemeHandler, forURLScheme: "deepscape")
        }

        let webView = DeepscapeWebView(frame: .zero, configuration: config)
        // Observe the link context menu so `createWebViewWith` can tell an explicit
        // "Open Link in New Window" (open while the menu is up) from a page-driven popup.
        webView.onLinkContextMenu = { [weak coordinator] open in
            coordinator?.contextMenuCanOpenWindow = open
        }
        webView.onStopLoading = { [weak coordinator] in coordinator?.stopLoading() }
        webView.fileDropHandler = { [weak coordinator] in coordinator?.onOpenDroppedFiles }
        webView.isInspectable = true
        webView.customUserAgent = UserAgent.current
        webView.setValue(false, forKey: "drawsBackground")
        webView.appearance = AppSettings.shared.globalTheme.appearance
        webView.navigationDelegate = coordinator
        webView.uiDelegate = coordinator
        if let url {
            // A user-typed fresh tab's first load is explicit (recorded in history); a config
            // seed or a restored session is an auto-open and isn't.
            coordinator.explicitLoadPending = userInitiatedLoad
            // Until ad blocking is ready, the navigation policy holds this load (see
            // `AdBlockManager.holdsNavigation`).
            load(url, in: webView)
        }

        let container = WebViewContainer()
        container.addSubview(webView)
        container.coordinator = coordinator
        coordinator.wkWebView = webView
        coordinator.bridge.webView = webView
        coordinator.fileSystemBridge.webView = webView
        coordinator.notificationBridge.webView = webView
        coordinator.notificationBridge.coordinator = coordinator
        coordinator.linkHoverBridge.webView = webView
        coordinator.hintController.webView = webView
        coordinator.themeStylesheetController.webView = webView
        coordinator.keyboardContextMenu.webView = webView
        coordinator.currentURL = url
        return (container, webView, coordinator)
    }

    /// A pending HTTP authentication challenge awaiting user-supplied credentials.
    /// The overlay UI resolves it by calling `submit`/`cancel`, which forward the
    /// disposition back to WebKit's completion handler.
    struct AuthChallenge {
        let host: String
        let realm: String?
        /// True when a prior credential was rejected, so the prompt can say so.
        let failed: Bool
        /// True for a tab in an ephemeral (privacy) session. Its credential is kept only
        /// in memory (`.forSession`) rather than written to the shared, persistent
        /// credential storage, which would otherwise outlive and leak past the session.
        let ephemeral: Bool
        private let completion: (URLSession.AuthChallengeDisposition, URLCredential?) -> Void

        init(host: String, realm: String?, failed: Bool, ephemeral: Bool,
             completion: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
            self.host = host
            self.realm = realm
            self.failed = failed
            self.ephemeral = ephemeral
            self.completion = completion
        }

        func submit(username: String, password: String) {
            let persistence: URLCredential.Persistence = ephemeral ? .forSession : .permanent
            completion(.useCredential, URLCredential(user: username, password: password, persistence: persistence))
        }

        func cancel() {
            completion(.cancelAuthenticationChallenge, nil)
        }
    }

    struct NavigationError {
        let message: String
        let detail: String?
        /// True when the navigation failed before committing (didFailProvisionalNavigation).
        /// The previous page is still loaded in the webview.
        let isProvisional: Bool
        /// The URL whose load failed, so a retry can re-issue it directly. On a
        /// provisional failure `webView.url` is nil or still the previous page, so
        /// `webView.reload()` cannot recover the failing URL on its own.
        let failingURL: URL?
        /// How the error page offers to get past the failure.
        var recovery: Recovery = .retry

        enum Recovery {
            /// Retry the failing URL ("Reload").
            case retry
            /// Trust the rejected server certificate and retry ("Continue Anyway"; see
            /// `CertificateExceptions`). A retry alone fails the same way.
            case acceptCertificate(SecTrust)
            /// Ask to let the page's folder read one holding the file, and open it on Allow
            /// ("Allow Access…"; see `Coordinator.requestFileAccess`). A retry alone fails the
            /// same way.
            case allowFileAccess
            /// Nothing gets past it: a file outside the page's sandbox whose folder would be too
            /// wide to ask for (see `FileAccessGrants.folderToRequest`).
            case unavailable
        }
    }

    class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
        weak var wkWebView: WKWebView?
        /// The URL bar showing above this tab's page, registered while it's on screen, so Tab
        /// leaving the page can land in its address field (see WebView+FocusCycle.swift).
        weak var addressBar: BrowserNavState?
        var currentURL: URL?
        /// The user scripts the web view was created with (`createWebView`'s arguments), kept so
        /// a rebuild of its script set (`reinstallUserScripts`) restores exactly them — an owned
        /// pane's app scripts among them.
        struct ScriptSetup {
            var injectScripts: [URL] = []
            var extraUserScripts: [WKUserScript] = []
            var appPage = false
        }
        var scriptSetup = ScriptSetup()
        /// True when this tab's website data store is non-persistent (a privacy session).
        /// Set at creation from the resolved configuration; read when handling HTTP auth so
        /// credentials aren't written to the shared persistent store.
        var usesEphemeralStore = false
        /// Whether this is a plugin app's page (see `createWebView(appPage:)`). Set at creation.
        var isAppPage = false
        let downloadManager = DownloadManager()
        let bridge = DeepscapeBridge()
        let fileSystemBridge = FileSystemAPIBridge()
        let notificationBridge = NotificationAPIBridge()
        let linkHoverBridge = LinkHoverBridge()
        let fileAccessBridge = FileAccessBridge()
        /// The folder this tab's local page was last loaded with read access to (see
        /// `WebView.load`). WebKit keeps that access for pages the tab reaches from there by
        /// link or history, so it's what decides whether a file is outside the page's sandbox.
        var fileReadAccess: URL?
        let namedTargetBridge = NamedTargetBridge()
        /// Native coordinator for keyboard hint navigation across this tab's frames (see
        /// HintNavigationController). Its `hintNav` message handler and per-frame driving are set
        /// up in `createWebView`; `LeaderKeyManager+HintNavigation` drives it.
        let hintController = HintNavigationController()
        /// Keeps this tab's frames that link `deepscape://theme.css` current with the theme's
        /// colors (see ThemeStylesheet).
        let themeStylesheetController = ThemeStylesheetController()
        /// Opens this tab's context menu from the keyboard (leader `/`), out of the page's reach
        /// (see KeyboardContextMenu).
        let keyboardContextMenu = KeyboardContextMenuController()
        /// The printing frame's `@page` size (CSS px, nil = no `@page`) and when it arrived, set by
        /// the `printPageSize` handler from the injected `window.print()` wrapper (see
        /// PrintPageSizeProbe) and consumed by the print SPI to size the paper. `awaitingPrintPageSize`
        /// is a print SPI waiting for a report still in flight.
        var pendingPrintPageSizePx: CGSize?
        var pendingPrintPageSizeReportedAt: Date?
        var awaitingPrintPageSize: ((CGSize?) -> Void)?
        /// Publishes this surface's mic/camera/audio activity into `SurfaceMediaStateStore`.
        /// Created once the surface id is known (`TabViewStore.wireWebSurface`).
        var mediaObserver: SurfaceMediaObserver?
        /// Asked when the web content process dies; returns true when the host took care of the
        /// tab (`MemoryGuard` suspends a hidden one), false to reload it in place.
        var onWebContentProcessTerminated: (() -> Bool)?
        /// The https load this tab's HTTPS upgrade is waiting on, and the timer that falls back to
        /// http if the server never answers (see `HTTPSUpgradeManager.upgradeTimeout`). Cleared as
        /// soon as that load gets a response, fails, or is superseded by another navigation.
        private var pendingUpgrade: (url: URL, timeout: DispatchWorkItem)?

        // MARK: - Ad blocking (browser surfaces only)

        /// The tab's content controller, stashed so `AdBlockManager` can reconfigure this
        /// tab's lists/scripts on a live toggle even before `wkWebView` is set.
        weak var contentController: WKUserContentController?
        /// Whether this coordinator was registered with `AdBlockManager` (i.e. a browser tab
        /// with ad blocking wired). Gates the reload notice so non-browser surfaces never
        /// show it.
        var adBlockRegistered = false
        /// Whether the tier-2 injected scripts are currently on this tab's controller — kept
        /// here (not in the manager) so a recompile's gap-fill and a toggle's rebuild agree.
        var tier2ScriptsInjected = false
        /// The ad-block enabled state the currently-loaded page was served under, refreshed
        /// on each navigation commit. When it differs from `AdBlockManager.shared.enabled`,
        /// the tab needs a reload for the setting change to take effect.
        var appliedAdBlockEnabled = false
        /// Set when the user dismisses (X) the ad-block reload notice, so it stays hidden for
        /// this mismatch. Reset by a new toggle or a navigation commit.
        var adBlockNoticeDismissed = false
        /// Fired whenever the ad-block reload notice's visibility may have changed, so the
        /// SwiftUI notice view can re-evaluate.
        var onAdBlockNoticeChanged: (() -> Void)?

        /// Whether the "reload to apply ad-block change" notice should be shown for this tab:
        /// a registered browser tab whose loaded page is one ad blocking actually applies to
        /// (not an internal `deepscape://`/`file:`/… page — that decision is owned by
        /// `AdBlockManager.isApplicable`, never re-derived here), whose applied state no longer
        /// matches the current setting, and the user hasn't dismissed it.
        var adBlockReloadPending: Bool {
            guard adBlockRegistered, !adBlockNoticeDismissed,
                  AdBlockManager.shared.isApplicable(to: wkWebView?.url) else { return false }
            return appliedAdBlockEnabled != AdBlockManager.shared.enabled
        }

        /// Recompute the notice after a setting toggle: a fresh mismatch un-dismisses so the
        /// notice reappears even if the user had closed a previous one.
        func refreshAdBlockNotice() {
            if appliedAdBlockEnabled != AdBlockManager.shared.enabled {
                adBlockNoticeDismissed = false
            }
            onAdBlockNoticeChanged?()
        }

        /// Mark the notice dismissed (X pressed) and notify observers.
        func dismissAdBlockNotice() {
            adBlockNoticeDismissed = true
            onAdBlockNoticeChanged?()
        }

        var navigationError: NavigationError? {
            didSet {
                onNavigationErrorChanged?()
                onDisplayURLChanged?(displayURL)
            }
        }
        // MARK: - Status overlay (pane bottom-left)

        /// A source that can post a line to the pane's status overlay (the browser status bar).
        /// Kept generic so the overlay isn't tied to one feature: each source owns its own
        /// slot via `setStatus(_:from:)`, and the highest-`priority` slot that's set is what
        /// shows — so a chatty source (link hover) and a persistent one never clobber each
        /// other. Add a case, give it a priority, and call `setStatus` to reuse the overlay.
        enum StatusSource: CaseIterable {
            case linkHover
            /// A load waiting on its first response (see `isLoadStalled`).
            case loadStall

            /// Higher wins when several slots are set at once. Hovering a link outranks the
            /// standing stall line, which shows again once the pointer leaves the link.
            var priority: Int {
                switch self {
                case .loadStall: return 0
                case .linkHover: return 1
                }
            }
        }

        private var statusMessages: [StatusSource: String] = [:]
        /// The status line currently shown, or nil — the highest-priority slot that's set.
        /// The container hosts the bubble and observes `onStatusChanged`.
        private(set) var statusMessage: String?
        var onStatusChanged: (() -> Void)?

        /// Set (non-empty text) or clear (nil/empty) `source`'s status slot, then recompute
        /// what shows. Fires `onStatusChanged` only when the visible line actually changes,
        /// so a source repeating its own value costs nothing.
        func setStatus(_ text: String?, from source: StatusSource) {
            if let text, !text.isEmpty { statusMessages[source] = text }
            else { statusMessages.removeValue(forKey: source) }
            let resolved = statusMessages.max { $0.key.priority < $1.key.priority }?.value
            if resolved != statusMessage {
                statusMessage = resolved
                onStatusChanged?()
            }
        }

        var onNavigationErrorChanged: (() -> Void)?

        var authChallenge: AuthChallenge? {
            didSet { onAuthChallengeChanged?() }
        }
        var onAuthChallengeChanged: (() -> Void)?

        /// Fired when a navigation commits (the server started responding), so the
        /// container can reveal a web view it was keeping hidden during a retry.
        var onNavigationCommitted: (() -> Void)?

        /// Fired when `reload()` begins retrying a failed load, so the container can keep the
        /// web view hidden until the retry commits — otherwise clearing the error would flash
        /// the page underneath before a repeated failure. Both the error overlay's Reload and
        /// the URL bar's reload go through `reload()`, so both get this gate.
        var onRetryStarted: (() -> Void)?

        /// The main-frame load that hasn't committed, as its navigation and URL — a reload's
        /// target while it's set (see WebView+LoadState.swift). The navigation is nil once the
        /// user stopped it, leaving just the URL to retry.
        var uncommittedLoad: (navigation: WKNavigation?, url: URL?)?
        /// Set by `stopLoading` until the stopped load reports its cancellation, so that
        /// cancellation keeps the load's URL as the retry target.
        var stopRequested = false
        /// The pending check that flips `isLoadStalled`, re-armed per load and redirect.
        var stallWork: DispatchWorkItem?
        /// True while the uncommitted load has waited `loadStallDelay` with no response; the
        /// container shows a "still connecting" notice offering retry and stop.
        var isLoadStalled = false {
            didSet { onLoadStallChanged?() }
        }
        var onLoadStallChanged: (() -> Void)?

        /// Open `url` in a new tab instead of the current web view. Installed for tab surfaces
        /// (`TabViewStore.wireWebSurface`); when set, it handles `target="_blank"` and
        /// middle-/command-clicks on links. Nil on the redirect probe, which keeps loading such
        /// links in place. `background` opens the tab without selecting it
        /// (middle-/command-clicks).
        var onOpenNewTab: ((_ url: URL, _ background: Bool) -> Void)?

        /// Open dropped files the page itself didn't take in new tabs, where WebKit would load
        /// the first one here or refuse the drop (see `WebView+FileDrop.swift`). Installed for
        /// browser tabs (`TabViewStore.wireBrowserCoordinator`); nil elsewhere, where WebKit
        /// keeps its own handling.
        var onOpenDroppedFiles: ((_ files: [URL]) -> Void)?

        /// Installed on a throwaway probe surface (see `SilentRedirectProber`): when a
        /// main-frame navigation targets an external-app scheme, capture that URL here
        /// instead of prompting. Nil on real tabs, which keep the `ExternalLinkSheet` prompt.
        /// Capturing it completes the probe; web redirects the page takes along the way (an app
        /// handoff like Zoom bounces through web URLs first) are ignored — the app scheme and
        /// the timeout are the completion signals, plus `onProbeNavigation` below.
        var onExternalScheme: ((_ url: URL) -> Void)?

        /// Probe surface only: relays each main-frame navigation URL so the prober can end the
        /// wait early when the page reaches a user-configured "no handoff coming" URL (e.g. a
        /// sign-in landing). Purely a report — the navigation proceeds regardless. Nil on real tabs.
        var onProbeNavigation: ((_ url: URL) -> Void)?

        /// Open `url` in a new *window* — the explicit "Open Link in New Window" context-menu
        /// action. `sourceFrame` is the originating window's frame (screen coords), so the new
        /// window can match its size. Installed for tab surfaces; nil on the redirect probe,
        /// which keeps loading in place. See `contextMenuCanOpenWindow`.
        var onOpenLinkInNewWindow: ((_ url: URL, _ sourceFrame: NSRect?) -> Void)?

        /// True while a link context menu offering "Open Link in New Window" is open, set by
        /// `DeepscapeWebView`. A `createWebViewWith` that fires in that window is the user's
        /// explicit new-window request (not a page-driven popup), so it opens a real window.
        /// One-shot: consumed by `createWebViewWith` and cleared when the menu closes.
        var contextMenuCanOpenWindow = false

        /// Handle a real `window.open()` / `target="_blank"` popup (tab surfaces).
        /// The host builds a live web view from the child `configuration` WebKit supplies —
        /// reusing that configuration is what keeps `window.opener` wired, which GIS/OAuth
        /// popups need to relay their result back — hosts it in a new tab (no size) or a new
        /// window (explicit size in `windowFeatures`), and returns it so WebKit drives the
        /// navigation. Returning nil makes WebKit ignore the open. Nil on the redirect probe.
        var onOpenPopup: ((_ configuration: WKWebViewConfiguration, _ windowFeatures: WKWindowFeatures) -> WKWebView?)?

        /// Fired when the page calls `window.close()` (tab surfaces), so the host
        /// can close the owning tab/window — e.g. an OAuth popup dismissing itself.
        var onClose: (() -> Void)?

        /// Fired (tab surfaces) when a page's `new Notification(...)` clears the per-origin
        /// consent gate, so the host emits it into the notification pipeline (tab highlight +
        /// system banner). `meta` carries the JS notification id (for click routing) plus the
        /// icon/tag/silent options macOS supports. Wired in `TabViewStore.wireWebSurface`.
        var onWebNotification: ((_ title: String, _ body: String, _ meta: WebNotificationMeta) -> Void)?

        /// Fired (tab surfaces) when the page raises a JS dialog (alert / confirm / prompt).
        /// Lets the host highlight the owning tab when it isn't the one in view — a dialog on
        /// a background tab or a backgrounded window is otherwise invisible until you switch
        /// to it. Unlike `onWebNotification` this rings the tab only (no system banner); wired
        /// in `TabViewStore.wireWebSurface`.
        var onJavaScriptDialogPresented: (() -> Void)?

        /// The JS dialogs the page is waiting on, and a file picker held for a program, oldest first
        /// (see `PageDialog`).
        var openDialogs: [PageDialog] = []

        /// Whether a file picker the page opens is a program's to answer (see `PageDialog`). Wired in
        /// `TabViewStore.wireWebSurface`.
        var holdsFilePicker: (() -> Bool)?

        /// How many main-frame loads have started and committed, and the HTTP status of the latest
        /// one's response, nil when no server answered. For telling a load that was just asked for
        /// from what came before it (`AutomationPage.navigate`).
        var startedLoads = 0
        var committedLoads = 0
        var responseStatus: Int?

        /// Fired (tab surfaces) when a JS dialog is dismissed, so the host can return keyboard
        /// focus to the owning surface in place (without raising its window). That re-focus is
        /// what makes its tab the active one and clears the pending-dialog highlight. Wired in
        /// `TabViewStore.wireWebSurface`.
        var onJavaScriptDialogDismissed: (() -> Void)?

        /// Fired (tab surfaces) whenever the page title or URL changes, with an auto-title
        /// suitable for the tab: see `currentAutoTitle`. The host applies it only to tabs
        /// whose title is auto-managed.
        var onAutoTitle: ((_ title: String) -> Void)?
        /// Fired (browser surfaces only) whenever the live page URL changes, with the web
        /// view's current URL. The host uses it to auto-reveal the URL bar once the page has
        /// navigated away from the tab's initial (seed) URL.
        var onLiveURLChanged: ((URL?) -> Void)?
        /// Fired at `didCommit` with the committed URL when the navigation was user-initiated —
        /// a link click or form submit, or an address-bar / Home / suggestion / fresh-tab load
        /// (see `explicitLoadPending`). This is the single hook that grows URL-bar history, so
        /// page-driven redirects, back/forward, reloads and auto-opened tabs never count. The
        /// committed URL is where any server-redirect chain actually landed.
        var onExplicitNavigation: ((URL) -> Void)?
        /// True from when the user explicitly asks for a load — an address-bar submit, the Home
        /// button, or a chosen suggestion (see `loadUserRequested`), or a user-typed fresh tab's
        /// first load (see `createWebView(userInitiatedLoad:)`) — until that navigation commits.
        /// It's what lets `decidePolicyFor` treat the resulting `.other`-typed load, and any
        /// HTTPS upgrade or server redirect within it, as user-initiated. A page-driven `.other`
        /// navigation (a JS redirect, a meta refresh) and a config-seeded or session-restored
        /// auto-open never set it, so they aren't recorded in history.
        var explicitLoadPending = false
        /// The explicit classification of the in-flight main-frame navigation, decided in
        /// `decidePolicyFor` and read at `didCommit` to gate `onExplicitNavigation`.
        private var pendingNavigationIsExplicit = false
        /// Fired whenever `displayURL` or `canNavigateBack` may have changed — a live URL
        /// change, a commit, or a navigation error being set or cleared — so a bound URL bar
        /// can refresh. Reacting to error changes (not just URL changes) is what keeps a
        /// failing address in the bar and restores the committed one when the error clears.
        var onDisplayURLChanged: ((URL?) -> Void)?
        private var titleObservation: NSKeyValueObservation?
        private var urlObservation: NSKeyValueObservation?
        private var loadingObservation: NSKeyValueObservation?
        /// Coalesces the page's title/URL changes into one `onAutoTitle` once they've been quiet
        /// for half a second, so a redirect chain ("Loading…", "Sign in…", "Redirecting…") relabels
        /// its tab once, with the title it lands on, instead of flickering through every hop.
        private let autoTitleDebouncer = Debouncer(delay: 0.5)

        /// The URL of the last committed page, captured at `didCommit`. `wkWebView.url` is not
        /// a reliable "where the page is": after a provisional failure it stays pointed at the
        /// failed address while the previously-committed page is what's actually shown. This is
        /// the trustworthy fallback for that case.
        private(set) var committedURL: URL?
        /// True when `wkWebView.url` is stale — a provisional load failed, leaving `url` at the
        /// failed address over the still-committed page. Set on a provisional failure, cleared
        /// the moment a navigation starts or commits or `url` legitimately changes.
        private var urlStaleAfterProvisionalFailure = false
        /// A failed URL the user backed out of, offered as a synthetic Forward entry so they can
        /// re-attempt it — WKWebView never committed it, so it isn't in the real forward list.
        /// It sits "one step beyond" the web view's history: set when `navigateBack` dismisses a
        /// provisional error, and cleared as soon as a real navigation supersedes it (a
        /// provisional start, or a live/same-document URL change from the browser).
        private var pendingForwardURL: URL?

        /// The address the URL bar should display: the URL a failed load was trying to reach
        /// (so a bad address stays put for correction), else the live/loading URL, falling back
        /// to the committed page when `wkWebView.url` is stale after a provisional failure.
        /// Single source of truth for "where this tab is, or is trying to go."
        var displayURL: URL? {
            if let failing = navigationError?.failingURL { return failing }
            if urlStaleAfterProvisionalFailure { return committedURL ?? wkWebView?.url }
            // A load stopped before any page committed can leave `url` nil; it's still where
            // the tab was headed, and what reload retries.
            return wkWebView?.url ?? committedURL ?? uncommittedLoad?.url
        }

        /// Whether a URL bar's Back control should be enabled. A provisional failure never
        /// enters history, so its error page isn't something `canGoBack` knows about; "back"
        /// from it means dismissing the error to reveal the page still committed beneath it,
        /// which is possible whenever one is committed. Otherwise it's ordinary history back.
        var canNavigateBack: Bool {
            if let error = navigationError, error.isProvisional, committedURL != nil { return true }
            return wkWebView?.canGoBack ?? false
        }

        /// Back navigation honoring a pending provisional error: dismiss it to reveal the
        /// still-committed page (the failed load never entered history), leaving the failed URL
        /// as a synthetic Forward entry so it can be re-attempted. Otherwise history back —
        /// which itself starts a navigation and so clears any error via `didStartProvisional`.
        func navigateBack() {
            if let error = navigationError, error.isProvisional, committedURL != nil {
                pendingForwardURL = error.failingURL
                navigationError = nil
            } else {
                wkWebView?.goBack()
            }
        }

        /// Whether a URL bar's Forward control should be enabled: a synthetic entry for a failed
        /// URL the user backed out of (see `pendingForwardURL`), or the web view's real forward
        /// history. Routed through the coordinator so all four nav controls (back/forward/
        /// reload/address) share one owner.
        var canNavigateForward: Bool {
            pendingForwardURL != nil || (wkWebView?.canGoForward ?? false)
        }

        /// Forward navigation: re-attempt the failed URL the user backed out of if one is
        /// pending (the provisional start clears it), otherwise real history forward.
        func navigateForward() {
            if let pending = pendingForwardURL, let webView = wkWebView {
                // A local file re-attempted as the page's own navigation, so one outside its
                // sandbox asks again (see `interceptOutsideFileNavigation`) instead of loading
                // with access to its own folder.
                if pending.isFileURL {
                    webView.load(URLRequest(url: pending))
                } else {
                    WebView.load(pending, in: webView)
                }
            } else {
                wkWebView?.goForward()
            }
        }

        /// Load a URL the user explicitly asked for (address-bar submit, Home button, or a
        /// chosen history suggestion), marking the navigation so — unlike a page-driven redirect
        /// or a seeded auto-open — it's recorded in history when it commits.
        func loadUserRequested(_ url: URL) {
            guard let webView = wkWebView else { return }
            explicitLoadPending = true
            currentURL = url
            WebView.load(url, in: webView)
        }

        /// Clear the explicit-navigation intent when a navigation ends without committing — a
        /// surfaced failure or a download — so a stale flag can't misclassify a later page-driven
        /// load as explicit.
        private func clearNavigationIntent() {
            explicitLoadPending = false
            pendingNavigationIsExplicit = false
        }

        /// Start relaying page title/URL changes through `onAutoTitle`. Called once, after
        /// `wkWebView` is set, for every tab surface (`TabViewStore.wireWebSurface`).
        func observeAutoTitle() {
            guard let webView = wkWebView else { return }
            titleObservation = webView.observe(\.title, options: [.new]) { [weak self] _, _ in
                self?.scheduleAutoTitle()
            }
            // A page that finishes loading without a title is labeled by its URL only then (see
            // `currentAutoTitle`), with no title or URL change to announce it.
            loadingObservation = webView.observe(\.isLoading, options: [.new]) { [weak self] _, _ in
                self?.scheduleAutoTitle()
            }
            urlObservation = webView.observe(\.url, options: [.new]) { [weak self] wv, _ in
                guard let self else { return }
                // A real url change means `url` is current again (e.g. a same-document/pushState
                // navigation), so it's no longer the stale leftover of a provisional failure, and
                // any synthetic forward entry is superseded by this actual browser navigation.
                self.urlStaleAfterProvisionalFailure = false
                self.pendingForwardURL = nil
                self.scheduleAutoTitle()
                // Skip about:blank: it's not a real destination, and WKWebView reports it while
                // the web view is torn down (e.g. on suspend). Feeding it to onLiveURLChanged
                // would spuriously reveal the URL bar.
                if wv.url?.absoluteString != "about:blank" {
                    self.onLiveURLChanged?(wv.url)
                }
                self.onDisplayURLChanged?(self.displayURL)
            }
            // KVO only fires on *changes*; seed the current value once so a page that's
            // already loaded (or one that never sets a title) still gets a label. Deferred
            // so it can't mutate tab state during the render pass that created this view.
            DispatchQueue.main.async { [weak self] in
                self?.fireAutoTitle()
                if self?.wkWebView?.url?.absoluteString != "about:blank" {
                    self?.onLiveURLChanged?(self?.wkWebView?.url)
                }
                self?.onDisplayURLChanged?(self?.displayURL)
            }
        }

        /// Re-emit the current page title on demand — e.g. when the user clears a tab's
        /// title in the Edit dialog, flipping it back to auto-managed while the page is
        /// already loaded (so no KVO change would otherwise fire).
        func emitAutoTitle() { fireAutoTitle() }

        /// The auto-title the page currently yields: its title, or its URL's label
        /// (`untitledPageLabel`). An app page yields only a real title — its URL is the app's
        /// loopback address, which means nothing to the user — so an untitled one keeps the
        /// app's name. The URL stands in only once loading stops: a loading page's title is
        /// still on its way, and the tab keeps the label it has meanwhile (a restored tab's
        /// remembered title, a new tab's host) rather than flashing to the address and back. nil when there is no web view / title yet.
        var currentAutoTitle: String? {
            guard let webView = wkWebView else { return nil }
            if let pageTitle = webView.title, !pageTitle.isEmpty { return pageTitle }
            if !isAppPage, !webView.isLoading, let url = webView.url { return Coordinator.untitledPageLabel(url) }
            return nil
        }

        /// Relays the auto-title once the page has stopped changing it (`autoTitleDebouncer`),
        /// reading it afresh at that point so the tab gets the title the page settled on.
        private func scheduleAutoTitle() {
            autoTitleDebouncer.debounce(key: "autoTitle") { [weak self] in self?.fireAutoTitle() }
        }

        /// Relays the current auto-title at once — for the initial seed and an explicit re-emit,
        /// which answer a one-off request rather than a stream of page changes. A debounced relay
        /// still pending afterwards re-sends the same current title, which applies as a no-op.
        private func fireAutoTitle() {
            guard let title = currentAutoTitle else { return }
            onAutoTitle?(title)
        }

        /// The tab label for a page with no title: a local file's name (a PDF's full path is
        /// mostly folders), otherwise the URL without its scheme (e.g. `https://example.com/x` →
        /// `example.com/x`), dropping a lone trailing slash.
        static func untitledPageLabel(_ url: URL) -> String {
            if url.isFileURL { return url.lastPathComponent }
            var s = url.absoluteString
            if let sep = s.range(of: "://") { s = String(s[sep.upperBound...]) }
            if s.hasSuffix("/") { s.removeLast() }
            return s
        }

        func userContentController(_ userContentController: WKUserContentController,
                                   didReceive message: WKScriptMessage) {
            if message.name == PrintPageSizeProbe.handlerName {
                // A cross-site embed must not size the paper of a print the top page triggers;
                // its report is dropped and the print uses default paper.
                guard WebFrameGuards.isAllowed(message.frameInfo, topURL: message.webView?.url) else { return }
                let px = PrintPageSizeProbe.pixels(from: message.body)
                pendingPrintPageSizePx = px
                pendingPrintPageSizeReportedAt = Date()
                if let waiter = awaitingPrintPageSize {
                    awaitingPrintPageSize = nil
                    waiter(px)
                }
                return
            }
            sessionLog("WebView: JS console \(String(describing: message.body))")
        }

        /// URL without query/fragment, so the chatty navigation traces don't leak
        /// tokens (OAuth codes, session state) into the session log.
        static func redactedURL(_ url: URL?) -> String {
            guard let url else { return "?" }
            guard var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
                return url.absoluteString
            }
            comps.query = nil
            comps.fragment = nil
            return comps.string ?? url.absoluteString
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            // A new navigation is underway: `url` now tracks the destination again, any prior
            // failure no longer describes where the tab is headed, and a synthetic forward entry
            // is superseded by this real navigation. Clear both (dismissing the error overlay and
            // letting the URL bar follow the new load) and refresh the bar.
            urlStaleAfterProvisionalFailure = false
            pendingForwardURL = nil
            noteLoadStarted(navigation, url: webView.url)
            if navigationError != nil {
                navigationError = nil  // didSet refreshes the bar
            } else {
                onDisplayURLChanged?(displayURL)
            }
        }

        func webView(_ webView: WKWebView,
                      didReceiveServerRedirectForProvisionalNavigation navigation: WKNavigation!) {
            sessionLog("WebView: server redirect → \(Coordinator.redactedURL(webView.url))")
            noteLoadRedirected(navigation, url: webView.url)
        }

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            // The pid ties a web content process seen in ps/footprint (e.g. one holding GPU
            // memory for days) back to the page it renders; a commit can switch processes,
            // so it is logged on every commit.
            let pid = ProcessMetrics.webContentPID(of: webView).map(String.init) ?? "?"
            sessionLog("WebView: committed [pid \(pid)] – \(Coordinator.redactedURL(webView.url))")
            // The reliable record of where the page actually is (see committedURL). Also drives
            // the URL bar back to this URL once a provisional error over it is dismissed.
            committedURL = webView.url
            noteLoadCommitted()
            // A committed document carries no hovered link yet; drop the previous page's.
            setStatus(nil, from: .linkHover)
            // The new document tree makes the old frame handles stale; drop them (and end any
            // in-flight hint session).
            hintController.clearFrames()
            themeStylesheetController.clearFrames()
            keyboardContextMenu.clearFrames()
            // Grow URL-bar history only for a user-initiated arrival (see explicitLoadPending);
            // the committed URL is where any server-redirect chain actually landed. Then reset
            // the intent flags so a later page-driven navigation isn't misread as explicit.
            if pendingNavigationIsExplicit, let url = webView.url {
                onExplicitNavigation?(url)
            }
            clearNavigationIntent()
            urlStaleAfterProvisionalFailure = false
            // An upgraded load that committed neither failed nor needs a fallback; drop its mark.
            HTTPSUpgradeManager.shared.noteCommitted(webView.url)
            onDisplayURLChanged?(displayURL)
            let isInternal = Coordinator.isInternalURL(webView.url)
            webView.setValue(!isInternal, forKey: "drawsBackground")
            // This navigation loaded under whatever ad-block state the controller now carries,
            // so the page is back in sync with the setting — clear any pending reload notice.
            if adBlockRegistered {
                appliedAdBlockEnabled = AdBlockManager.shared.enabled
                adBlockNoticeDismissed = false
                onAdBlockNoticeChanged?()
            }
            onNavigationCommitted?()
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            navigationError = nil
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!,
                      withError error: Error) {
            reportNavigationError(error, webView: webView, isProvisional: false)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                      withError error: Error) {
            noteLoadEnded(navigation, error: error)
            reportNavigationError(error, webView: webView, isProvisional: true)
        }

        /// The tab's web content process died (a crash, or a jetsam kill under memory pressure) —
        /// the page goes blank until reloaded. The host decides first: reloading a hidden tab at
        /// once would re-inflate memory while the system is short of it. Otherwise reload.
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            if onWebContentProcessTerminated?() == true {
                sessionLog("WebView: web content process terminated for \(Coordinator.redactedURL(webView.url)) — handed to host")
                return
            }
            sessionLog("WebView: web content process terminated for \(Coordinator.redactedURL(webView.url)) — reloading")
            webView.reload()
        }

        // MARK: - Authentication

        func webView(_ webView: WKWebView,
                      didReceive challenge: URLAuthenticationChallenge,
                      completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
            let space = challenge.protectionSpace
            switch space.authenticationMethod {
            case NSURLAuthenticationMethodHTTPBasic,
                 NSURLAuthenticationMethodHTTPDigest,
                 NSURLAuthenticationMethodNTLM:
                sessionLog("WebView: auth challenge for \(space.host) realm=\(space.realm ?? "-") failures=\(challenge.previousFailureCount)")
                authChallenge = AuthChallenge(
                    host: space.host,
                    realm: space.realm,
                    failed: challenge.previousFailureCount > 0,
                    ephemeral: usesEphemeralStore,
                    completion: { [weak self] disposition, credential in
                        self?.authChallenge = nil
                        completionHandler(disposition, credential)
                    }
                )
            case NSURLAuthenticationMethodServerTrust:
                // A certificate the user accepted on the error page ("Continue Anyway") is
                // trusted as-is; anything else gets WebKit's normal validation.
                if let trust = space.serverTrust,
                   CertificateExceptions.shared.isAccepted(trust, host: space.host, port: space.port) {
                    completionHandler(.useCredential, URLCredential(trust: trust))
                } else {
                    completionHandler(.performDefaultHandling, nil)
                }
            default:
                // Other methods (client certificates, …) use WebKit's default handling.
                completionHandler(.performDefaultHandling, nil)
            }
        }

        // MARK: - Download Policy

        func webView(_ webView: WKWebView,
                      decidePolicyFor navigationAction: WKNavigationAction,
                      preferences: WKWebpagePreferences,
                      decisionHandler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void) {
            if navigationAction.targetFrame?.isMainFrame ?? true {
                sessionLog("WebView: nav action (type=\(navigationAction.navigationType.rawValue)) → \(Coordinator.redactedURL(navigationAction.request.url))")
            }
            if openDroppedFiles(for: navigationAction, in: webView) {
                decisionHandler(.cancel, preferences)
                return
            }
            // A middle- or command-click asks for a background new tab.
            // buttonNumber is a bitmask, not a DOM button index: Left = 1, Right = 2,
            // Middle = 4, Back = 8, Forward = 16. Match the middle bit exactly — a plain
            // left-click is 1, which must not open a new tab.
            let middleButton = 1 << 2
            let modifierNewTab = navigationAction.buttonNumber == middleButton
                || navigationAction.modifierFlags.contains(.command)
            // Prevent deepscape:// pages from navigating to external URLs (blob:/data: stay
            // allowed for client-side downloads). A link the user clicks on such a page (e.g. a reference in a Settings notice)
            // opens in a new tab instead, so the internal page stays in place; an app-scheme
            // link (mailto:, …) falls through to the external-scheme handoff below.
            if let currentURL = webView.url, currentURL.scheme == "deepscape",
               let url = navigationAction.request.url, let targetScheme = url.scheme,
               !["deepscape", "blob", "data"].contains(targetScheme) {
                let isLinkClick = navigationAction.navigationType == .linkActivated
                if isLinkClick, LinkRouter.isWebScheme(targetScheme), let onOpenNewTab {
                    sessionLog("WebView: link from deepscape:// → new tab \(Coordinator.redactedURL(url))")
                    onOpenNewTab(url, /*background:*/ modifierNewTab)
                    decisionHandler(.cancel, preferences)
                    return
                }
                if !(isLinkClick && Coordinator.isExternalAppScheme(url)) {
                    sessionLog("WebView: cancelling cross-scheme nav from deepscape:// → \(targetScheme)")
                    decisionHandler(.cancel, preferences)
                    return
                }
            }
            // An app's page stays the app, like a deepscape:// page above: a link the user
            // clicks to another site opens in a new tab rather than replacing the app's UI. Only
            // clicks — the app's own navigations (a reload onto a restarted instance's new port)
            // proceed — and only in the main frame, so the page may embed other sites.
            if isAppPage, navigationAction.navigationType == .linkActivated,
               navigationAction.targetFrame?.isMainFrame == true,
               let current = webView.url, let url = navigationAction.request.url,
               LinkRouter.isWebScheme(url),
               !Coordinator.isSameOrigin(url, current), let onOpenNewTab {
                sessionLog("WebView: link from an app page → new tab \(Coordinator.redactedURL(url))")
                onOpenNewTab(url, /*background:*/ modifierNewTab)
                decisionHandler(.cancel, preferences)
                return
            }
            // A link to a scheme WebKit can't load (zoommtg://, slack://, mailto:, …) is meant
            // for another app. WebKit would otherwise silently swallow it, so cancel the
            // navigation and ask the user whether to hand it off to the system.
            if let url = navigationAction.request.url,
               Coordinator.isExternalAppScheme(url) {
                sessionLog("WebView: external-scheme link → \(Coordinator.redactedURL(url))")
                decisionHandler(.cancel, preferences)
                // A probe surface captures the app handoff wherever it originates — Zoom, for
                // one, fires zoomus:// from a subframe, not the main frame — so it isn't gated on
                // the frame. A real tab has no capture hook and prompts the user instead.
                if let onExternalScheme {
                    onExternalScheme(url)
                } else {
                    LinkRouter.confirmExternal(url, on: webView.window)
                }
                return
            }
            if interceptOutsideFileNavigation(navigationAction, in: webView) {
                decisionHandler(.cancel, preferences)
                return
            }
            // Probe surface: report the main-frame navigation so the prober can end the wait
            // early on a "no handoff coming" URL. A plain report — the navigation still proceeds.
            if let onProbeNavigation, navigationAction.targetFrame?.isMainFrame ?? true,
               let url = navigationAction.request.url {
                onProbeNavigation(url)
            }
            // A middle- or command-click opens a background tab through our new-tab pipeline
            // (`openURLInNewTab`: tracking-URL unwrap + silent-redirect probe + placement next
            // to the source), as a fresh load with no opener, like Safari's.
            //
            // A plain target="_blank" click (nil `targetFrame`) is allowed through to WebKit's
            // popup path (`createWebViewWith`), which opens it as a foreground tab next to the
            // source carrying what the page may depend on: the Referer, `window.opener`
            // (unless rel=noopener) and a copy of the opener's sessionStorage. A fresh load
            // drops all three, so e.g. Reddit's /media image viewer bounces back to the post.
            // Only a link the pipeline would rewrite — a tracking wrapper to unwrap — takes
            // the pipeline instead; `createWebViewWith` itself diverts silent-redirect probe
            // targets. A probe surface has no handler, so it keeps loading in place.
            if let onOpenNewTab,
               navigationAction.navigationType == .linkActivated,
               modifierNewTab || (navigationAction.targetFrame == nil
                                  && navigationAction.request.url.flatMap(TrackingURLUnwrapper.unwrap) != nil),
               let url = navigationAction.request.url {
                // A middle-/command-click opens in the background; a plain target="_blank" click
                // is a foreground new tab the user expects to see.
                onOpenNewTab(url, /*background:*/ modifierNewTab)
                decisionHandler(.cancel, preferences)
                return
            }
            // Any other target="_blank" navigation (a plain link click, a form posted to
            // _blank) goes to `createWebViewWith`. Decide it here: the steps below act on this
            // web view (an HTTPS upgrade would re-load the link in the source tab, ad-block and
            // history state would apply to it), while the popup's own web view runs them for
            // the page it loads. A probe surface (no `onOpenNewTab`) keeps its in-place path.
            if onOpenNewTab != nil, navigationAction.targetFrame == nil {
                decisionHandler(.allow, preferences)
                return
            }
            // Tracking-URL unwrap: a wrapper like https://www.google.com/url?q=<dest> is just a
            // redirector to its encoded destination, so load the destination directly and skip
            // the hop (and its tracking). In-frame loads only (an actual current main frame) — a
            // new-tab click reaches `onOpenNewTab` above, which unwraps at that entry point
            // (`openBrowserSurface`) so silent-redirect probing sees the real destination.
            // Idempotent: the re-load with the unwrapped URL doesn't match again.
            if navigationAction.targetFrame?.isMainFrame == true,
               let url = navigationAction.request.url,
               let unwrapped = TrackingURLUnwrapper.unwrap(url) {
                sessionLog("WebView: unwrapping tracking URL → \(Coordinator.redactedURL(unwrapped))")
                decisionHandler(.cancel, preferences)
                WebView.load(unwrapped, in: webView)
                return
            }
            // Any other main-frame navigation — a new load, or a server redirect, which means the
            // upgraded host did answer — ends the pending upgrade's wait for a response.
            if navigationAction.targetFrame?.isMainFrame ?? true,
               let pending = pendingUpgrade, navigationAction.request.url != pending.url {
                cancelUpgradeTimeout()
            }
            // HTTPS upgrade: transparently prefer https for a plaintext http main-frame load,
            // mirroring Chrome's default. Runs on redirects too (WebKit re-consults this on each
            // hop), so a server's https→http downgrade redirect gets re-upgraded. Falls back to
            // http on failure or on no response within the timeout — see reportNavigationError /
            // startUpgradeTimeout / HTTPSUpgradeManager.
            if navigationAction.targetFrame?.isMainFrame ?? true,
               let url = navigationAction.request.url,
               let https = HTTPSUpgradeManager.shared.upgradeTarget(for: url) {
                sessionLog("WebView: HTTPS-upgrading \(Coordinator.redactedURL(url)) → \(Coordinator.redactedURL(https))")
                decisionHandler(.cancel, preferences)
                WebView.load(https, in: webView)
                startUpgradeTimeout(for: https, in: webView)
                return
            }
            // A real main-frame page load is about to proceed (the cancel cases above have
            // returned). If a Settings ad-block toggle left this tab out of sync, apply it
            // now — so the page that loads is fully under the current setting, while the page
            // it replaces stayed fully under the old one. No-op unless a toggle is pending.
            if navigationAction.targetFrame?.isMainFrame ?? true {
                AdBlockManager.shared.applyPendingStateIfNeeded(for: self)
                // Classify this navigation for history (read at didCommit). A link click or form
                // submit is inherently explicit: raise the sticky intent flag so it survives a
                // server redirect or our own HTTPS-upgrade re-load — both re-enter here typed
                // `.other` — through to commit. A user load (address bar / Home / suggestion /
                // fresh tab) already raised it; a page-driven `.other` navigation never does, so
                // it stays unrecorded. Back/forward and reload revisit an already-recorded page.
                switch navigationAction.navigationType {
                case .linkActivated, .formSubmitted:
                    explicitLoadPending = true
                default:
                    break
                }
                pendingNavigationIsExplicit = explicitLoadPending
            }
            // Until ad blocking's first compile is ready, a page load waits here (a pending policy
            // decision sends no request) — a tab's first load and a reload alike.
            if navigationAction.targetFrame?.isMainFrame ?? true,
               AdBlockManager.shared.holdsNavigation(for: self, to: navigationAction.request.url) {
                sessionLog("WebView: holding \(Coordinator.redactedURL(navigationAction.request.url)) until ad blocking is ready")
                Task { @MainActor in
                    await AdBlockManager.shared.awaitEngineReady()
                    self.downloadManager.handleNavigationAction(navigationAction, preferences: preferences,
                                                                decisionHandler: decisionHandler)
                }
                return
            }
            downloadManager.handleNavigationAction(navigationAction, preferences: preferences, decisionHandler: decisionHandler)
        }

        func webView(_ webView: WKWebView,
                      decidePolicyFor navigationResponse: WKNavigationResponse,
                      decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
            if navigationResponse.isForMainFrame {
                // The server answered, so the upgraded host is reachable over https.
                cancelUpgradeTimeout()
                let status = (navigationResponse.response as? HTTPURLResponse)?.statusCode
                responseStatus = status
                sessionLog("WebView: response (status=\(status.map(String.init) ?? "?"), canShowMIME=\(navigationResponse.canShowMIMEType)) – \(Coordinator.redactedURL(navigationResponse.response.url))")
            }
            downloadManager.handleNavigationResponse(navigationResponse, decisionHandler: decisionHandler)
        }

        func webView(_ webView: WKWebView,
                      navigationAction: WKNavigationAction,
                      didBecome download: WKDownload) {
            clearNavigationIntent()
            downloadManager.attachToDownload(download)
        }

        func webView(_ webView: WKWebView,
                      navigationResponse: WKNavigationResponse,
                      didBecome download: WKDownload) {
            sessionLog("WebView: response became download – \(Coordinator.redactedURL(navigationResponse.response.url))")
            clearNavigationIntent()
            downloadManager.attachToDownload(download)
        }

        // MARK: - WKUIDelegate (window.open)

        func webView(_ webView: WKWebView,
                      createWebViewWith configuration: WKWebViewConfiguration,
                      for navigationAction: WKNavigationAction,
                      windowFeatures: WKWindowFeatures) -> WKWebView? {
            // Explicit "Open Link in New Window" (WebKit context menu): the user asked for a
            // real new window, so open a normal browser window seeded with the link (the host
            // inherits this window's session) rather than adopting a popup tab. Consume the
            // one-shot flag set while the link menu was open. A user-initiated open needs no
            // window.opener, so returning nil (WebKit creates nothing) is correct.
            if contextMenuCanOpenWindow, let onOpenLinkInNewWindow,
               let url = navigationAction.request.url {
                contextMenuCanOpenWindow = false
                sessionLog("WebView: open link in new window → \(Coordinator.redactedURL(url))")
                onOpenLinkInNewWindow(url, webView.window?.frame)
                return nil
            }
            // A `window.open()` onto a silent-redirect URL (possibly behind a tracking
            // redirector, e.g. Google Calendar's `window.open("google.com/url?…zoom…")`) is an
            // app-handoff link, not a popup that needs `window.opener`. Route it through the
            // new-tab pipeline so tracking-URL unwrap and the silent-redirect probe apply — the
            // same treatment a target="_blank" click gets in `decidePolicyFor` — rather than
            // adopting it as a live tab that would load the page and then prompt for the app
            // scheme. Narrow by design: only URLs the user opted into probing divert; auth
            // popups (GIS/OAuth) rely on `window.opener`, never match those patterns, and so
            // still adopt the child config below.
            if let onOpenNewTab, let raw = navigationAction.request.url,
               let target = SilentRedirectProber.probeTarget(for: raw) {
                sessionLog("WebView: window.open → silent-redirect target \(Coordinator.redactedURL(target)) — routing through new-tab probe")
                onOpenNewTab(target, /*background:*/ false)
                return nil
            }
            // A real `window.open()` / `target="_blank"`: adopt the child configuration into
            // a live web view hosted in a new tab or window, keeping `window.opener` wired so
            // popup-based auth flows (Google Identity Services, etc.) can relay back. WebKit
            // loads the request into the returned view itself — we must not load it here.
            if let onOpenPopup {
                sessionLog("WebView: window.open → \(Coordinator.redactedURL(navigationAction.request.url)) features=\(windowFeatures.width.map { "\($0)" } ?? "-")x\(windowFeatures.height.map { "\($0)" } ?? "-")")
                return onOpenPopup(configuration, windowFeatures)
            }
            // An unwired surface (the redirect probe) has no popup handler — load in place.
            if let url = navigationAction.request.url {
                webView.load(URLRequest(url: url))
            }
            return nil
        }

        func webViewDidClose(_ webView: WKWebView) {
            sessionLog("WebView: window.close()")
            onClose?()
        }

        // MARK: - WKUIDelegate (media capture)

        // getUserMedia (camera/microphone) permission. Without this, WebKit denies capture by
        // default, so Meet/Zoom/etc. can't get the mic. Display capture (getDisplayMedia) is
        // NOT routed here — WebKit presents its own ScreenCaptureKit picker once the
        // screenCaptureEnabled feature flag (set in createWebView) is on.
        func webView(_ webView: WKWebView,
                     requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                     initiatedByFrame frame: WKFrameInfo,
                     type: WKMediaCaptureType,
                     decisionHandler: @escaping (WKPermissionDecision) -> Void) {
            sessionLog("WebView: media capture request type=\(type.rawValue) origin=\(origin.host)")
            decisionHandler(.grant)
        }

        // MARK: - Navigation Errors

        // MARK: - Internal URL Detection

        /// Whether two URLs share an origin: scheme, host and port (a default port counts as
        /// its scheme's).
        static func isSameOrigin(_ a: URL, _ b: URL) -> Bool {
            func port(_ url: URL) -> Int? {
                url.port ?? ["http": 80, "https": 443][url.scheme?.lowercased() ?? ""]
            }
            return a.scheme?.lowercased() == b.scheme?.lowercased()
                && a.host?.lowercased() == b.host?.lowercased()
                && port(a) == port(b)
        }

        /// Schemes WebKit can load itself (web content) or that the app handles internally.
        /// Anything else — zoommtg://, slack://, msteams://, mailto:, tel:, … — is a link
        /// meant for another application.
        private static let webHandledSchemes: Set<String> =
            ["http", "https", "deepscape", "file", "blob", "data", "about", "javascript", "ws", "wss"]

        /// True for a URL whose scheme WebKit can't load, i.e. one destined for another app.
        static func isExternalAppScheme(_ url: URL?) -> Bool {
            guard let scheme = url?.scheme?.lowercased() else { return false }
            return !webHandledSchemes.contains(scheme)
        }

        static func isInternalURL(_ url: URL?) -> Bool {
            guard let url, let scheme = url.scheme else { return true }
            if ["deepscape", "file", "blob", "data", "about"].contains(scheme) { return true }
            if let host = url.host {
                if host == "localhost" || host.hasSuffix(".localhost") { return true }
                // IP addresses (e.g. 127.0.0.1, 192.168.x.x)
                let parts = host.components(separatedBy: ".")
                if parts.count == 4, parts.allSatisfy({ Int($0) != nil && (0...255).contains(Int($0)!) }) {
                    return true
                }
            }
            return false
        }

        // MARK: - HTTPS upgrade fallback

        /// Arm the no-response fallback for an https load we synthesized. A server that drops
        /// packets to its https port yields no connection error, only WebKit's ~1 min network
        /// timeout; this cuts that wait to `HTTPSUpgradeManager.upgradeTimeout`.
        private func startUpgradeTimeout(for https: URL, in webView: WKWebView) {
            cancelUpgradeTimeout()
            let timeout = DispatchWorkItem { [weak self, weak webView] in
                guard let self, let webView, self.pendingUpgrade?.url == https else { return }
                self.pendingUpgrade = nil
                // Loading the http URL supersedes the stalled https navigation.
                _ = self.fallBackFromUpgrade(https, in: webView, reason: "timed out")
            }
            pendingUpgrade = (https, timeout)
            DispatchQueue.main.asyncAfter(deadline: .now() + HTTPSUpgradeManager.upgradeTimeout,
                                          execute: timeout)
        }

        private func cancelUpgradeTimeout() {
            pendingUpgrade?.timeout.cancel()
            pendingUpgrade = nil
        }

        /// Load the http original of `https` if it's an upgrade we synthesized, returning whether
        /// it did. Shared by the connection-failure path (`reportNavigationError`) and the
        /// no-response timeout (`startUpgradeTimeout`).
        private func fallBackFromUpgrade(_ https: URL?, in webView: WKWebView, reason: String) -> Bool {
            guard let fallback = HTTPSUpgradeManager.shared.fallbackTarget(
                forFailed: https, persist: !usesEphemeralStore) else { return false }
            sessionLog("WebView: HTTPS upgrade \(reason), falling back to \(Coordinator.redactedURL(fallback))")
            WebView.load(fallback, in: webView)
            return true
        }

        /// Errors WebKit reports through the navigation-failure callbacks that aren't failures
        /// the user should see as an error banner:
        /// - -999 (`NSURLErrorCancelled`): one navigation superseded another (a link clicked
        ///   mid-load, back/forward). It also fires for a load cancelled and never replaced (a
        ///   failed redirect, an aborted auth challenge, a content-rule block).
        /// - WebKitErrorDomain 102 (`WebKitErrorFrameLoadInterruptedByPolicyChange`): the
        ///   response was turned into a download, which `DownloadManager` handles.
        /// - WebKitErrorDomain 204 (`WebKitErrorPlugInWillHandleLoad`): a bare media URL opened
        ///   as a page, whose `<video>` element fetches the file itself, so WebKit cancels the
        ///   document's own load of it — often seconds into playback. Its description, "Plug-in
        ///   handled load", would otherwise replace a playing video with an error banner.
        private static func isBenignNavigationError(_ error: NSError) -> Bool {
            switch (error.domain, error.code) {
            case (NSURLErrorDomain, NSURLErrorCancelled),
                 ("WebKitErrorDomain", 102),
                 ("WebKitErrorDomain", 204):
                return true
            default:
                return false
            }
        }

        /// The headline, any explanation shown in place of the path, and the recovery for a failed
        /// load of `url`. WebKit sandboxes a local page to the folder it may read (see
        /// `WebView.load`), so a link to a file elsewhere fails as "Cannot open file" over a POSIX
        /// EPERM, which must not read as a missing file. The sandbox refuses a missing file the
        /// same way, so whether the file exists tells the two apart. (EACCES is the file's own
        /// permissions, which a wider folder can't get past.) Safari words the sandbox error
        /// "Ignoring request to load this main resource because it is outside the sandbox".
        private static func fileLoadError(_ error: NSError, url: URL)
            -> (message: String, note: String?, recovery: NavigationError.Recovery) {
            let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError
            let exists = FileManager.default.fileExists(atPath: url.path)
            if !exists || error.domain == NSURLErrorDomain && error.code == NSURLErrorFileDoesNotExist {
                return ("File not found", nil, .retry)
            }
            if let underlying, underlying.domain == NSPOSIXErrorDomain, underlying.code == Int(EPERM) {
                return (sandboxMessage, sandboxNote, .allowFileAccess)
            }
            return (error.localizedDescription, nil, .retry)
        }

        private func reportNavigationError(_ error: Error, webView: WKWebView, isProvisional: Bool) {
            let nsError = error as NSError
            let failingURL = nsError.userInfo[NSURLErrorFailingURLErrorKey] as? URL
                ?? webView.url
            // The upgraded load is over (failed, or stopped by the user), so its timeout must not
            // fire later. Matched by URL: a -999 from an older, superseded navigation can arrive
            // after a fresh upgrade has armed its timer.
            if let pending = pendingUpgrade, failingURL == pending.url {
                cancelUpgradeTimeout()
            }
            // A benign error can still hide a real cause — a -999 also fires for a load cancelled
            // and never replaced, which looks like "the URL silently didn't load" — so it's
            // logged even though no banner is shown.
            if Self.isBenignNavigationError(nsError) {
                sessionLog("WebView: benign navigation error (\(nsError.domain) \(nsError.code), "
                    + "no error shown) – \(Self.redactedURL(failingURL))")
                return
            }

            // HTTPS-upgrade fallback: an https load *we* synthesized couldn't be reached (this is
            // a connection-level provisional failure — a 404 would have committed a response, not
            // landed here), so the site is http-only. Load the original http silently instead of
            // showing an error — the user only ever asked for http. Only ours falls back; a user's
            // own failed https navigation surfaces normally.
            if isProvisional, fallBackFromUpgrade(failingURL, in: webView, reason: "unreachable") {
                return
            }
            // A genuine, surfaced failure (not a benign error, returned above, nor the
            // HTTPS-upgrade fallback just continued): this navigation is over without
            // committing, so drop any explicit intent it carried.
            clearNavigationIntent()
            let detail: String
            let message: String
            var recovery = NavigationError.Recovery.retry
            if let trust = CertificateExceptions.overridableTrust(in: nsError) {
                recovery = .acceptCertificate(trust)
            }

            if nsError.domain == "WebKitInternal", committedURL?.isFileURL == true,
               nsError.userInfo[NSURLErrorFailingURLErrorKey] == nil {
                // A navigation from a local page that WebKit dropped inside the page's process as
                // outside its sandbox, naming no address (a link the page script didn't take
                // over, such as one followed by the page's own code; see `followOutsideLink`).
                detail = Self.sandboxNote
                message = Self.sandboxMessage
                recovery = .unavailable
                sessionLog("WebView: navigation dropped as outside the page's sandbox – \(message)")
            } else if let url = failingURL, url.isFileURL {
                let fileError = Self.fileLoadError(nsError, url: url)
                detail = fileError.note ?? url.path
                message = fileError.message
                recovery = fileError.recovery
                if case .allowFileAccess = recovery { recovery = sandboxRecovery(for: url) }
                sessionLog("WebView: file load failed (\(nsError.domain) \(nsError.code)) – \(url.path) – \(message)")
            } else {
                detail = failingURL?.absoluteString ?? "unknown"
                message = error.localizedDescription
                sessionLog("WebView: navigation failed – \(detail) – \(message)")
            }

            // A provisional failure leaves `wkWebView.url` pointing at the failed address even
            // though the previously-committed page is what's shown; mark it stale so displayURL
            // falls back to `committedURL` once this error is dismissed.
            urlStaleAfterProvisionalFailure = isProvisional
            navigationError = NavigationError(message: message, detail: detail, isProvisional: isProvisional,
                                              failingURL: failingURL, recovery: recovery)
        }
    }
}

// MARK: - deepscape:// URL Scheme Handler

/// Handles `deepscape://` URLs:
/// - `deepscape://app/<appName>/<path>?<query>` — redirects to the plugin's HTTP server
/// - `deepscape://<path>` — serves bundled files from the app's resources/ directory
class DeepscapeSchemeHandler: NSObject, WKURLSchemeHandler {
    var projectDir: String?
    var appOverrides: [String: AppOverride]?

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url,
              let host = url.host, !host.isEmpty else {
            urlSchemeTask.didFailWithError(schemeError("Invalid deepscape:// URL"))
            return
        }

        if host == "app" {
            handleAppURL(url: url, urlSchemeTask: urlSchemeTask)
        } else {
            // deepscape://host/path → resource path is [host] + path components
            let pathComponents = [host] + url.pathComponents.filter { $0 != "/" }
            ResourceServer.handle(url: url, pathComponents: pathComponents, urlSchemeTask: urlSchemeTask)
        }
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {
        // Nothing to cancel
    }

    // MARK: - deepscape://app/

    private func handleAppURL(url: URL, urlSchemeTask: WKURLSchemeTask) {
        let pathComponents = url.pathComponents.filter { $0 != "/" }
        guard let appName = pathComponents.first, !appName.isEmpty else {
            urlSchemeTask.didFailWithError(schemeError("Missing app name in deepscape://app/ URL"))
            return
        }

        guard let base = PluginManager.shared.resolveBaseURL(
            appName: appName,
            projectDir: projectDir,
            appOverrides: appOverrides
        ) else {
            Task {
                do {
                    let base = try await PluginManager.shared.acquireInstance(
                        appName: appName,
                        projectDir: self.projectDir,
                        appOverrides: self.appOverrides
                    )
                    let redirectURL = self.buildAppRedirectURL(base: base, original: url, appName: appName)
                    self.sendRedirect(urlSchemeTask: urlSchemeTask, to: redirectURL)
                } catch {
                    urlSchemeTask.didFailWithError(error)
                }
            }
            return
        }

        let redirectURL = buildAppRedirectURL(base: base, original: url, appName: appName)
        sendRedirect(urlSchemeTask: urlSchemeTask, to: redirectURL)
    }

    private func buildAppRedirectURL(base: URL, original: URL, appName: String) -> URL {
        var redirectPath = base.absoluteString
        if !redirectPath.hasSuffix("/") { redirectPath += "/" }

        let fullPath = original.path.hasPrefix("/") ? String(original.path.dropFirst()) : original.path
        let path: String
        if fullPath == appName {
            path = ""
        } else if fullPath.hasPrefix(appName + "/") {
            path = String(fullPath.dropFirst(appName.count + 1))
        } else {
            path = fullPath
        }
        redirectPath += path

        if !path.isEmpty && !redirectPath.hasSuffix("/") {
            redirectPath += "/"
        }

        if let query = original.query {
            redirectPath += "?\(query)"
        }

        return URL(string: redirectPath) ?? base
    }

    // MARK: - Helpers

    private func sendRedirect(urlSchemeTask: WKURLSchemeTask, to redirectURL: URL) {
        sessionLog("DeepscapeSchemeHandler: redirecting \(urlSchemeTask.request.url?.absoluteString ?? "?") → \(redirectURL)")
        let response = HTTPURLResponse(
            url: urlSchemeTask.request.url!,
            statusCode: 302,
            httpVersion: "HTTP/1.1",
            headerFields: ["Location": redirectURL.absoluteString]
        )!
        urlSchemeTask.didReceive(response)
        urlSchemeTask.didFinish()
    }

    private func schemeError(_ message: String) -> NSError {
        NSError(domain: "DeepscapeScheme", code: -1,
                userInfo: [NSLocalizedDescriptionKey: message])
    }
}
