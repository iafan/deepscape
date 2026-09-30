//
//  SilentRedirectProber.swift
//  Deepscape
//
//  Loads a matched link in a detached web view to see whether it hands off to another app
//  before it is ever shown as a tab. Many web links (a Slack archive URL, a Zoom join URL)
//  exist only to bounce the browser to a custom app scheme (slack:, zoommtg:, …); opening
//  them as a tab flashes a throwaway web page and then a "open in <app>?" prompt.
//
//  A link whose URL contains any user-configured substring (Settings → Browsing → "Open app
//  links silently") is instead loaded in a throwaway, detached browser surface — a `WKWebView`
//  in no window at all, which keeps running its navigation and scripts just as a closed tab's
//  web view does before it's reaped (that's why closed tabs must have their media explicitly
//  suspended). If it redirects to an external-app scheme within the timeout, that app is opened
//  directly and the surface is discarded — handed to `SurfaceRegistry`'s grace-window GC, the
//  same reap path a closed tab takes. Otherwise the already-loaded surface is promoted into a
//  real tab via `onNoHandoff`, so the page the user waited on is the page they get (no reload).
//
//  One instance per window's `TabViewStore`, which supplies the browser-view wiring
//  (`wireBrowserCoordinator`) and project context (`projectDir`/`appOverrides`).
//

import AppKit
import WebKit

final class SilentRedirectProber {

    /// Substrings that opt a URL into silent probing, the substrings that end the wait early,
    /// and how long to wait — read live from Settings so edits take effect without relaunch.
    /// Empty `patterns` disables the feature.
    struct Config {
        let patterns: [String]
        let abortPatterns: [String]
        let timeout: TimeInterval

        static var current: Config {
            // Clamp defensively — a hand-edited settings.json can hold anything; mirror the
            // 1–10s range the settings UI enforces, and treat a missing/0 value as the default.
            let stored = AppSettings.shared.silentRedirectTimeout.intValue
            return Config(
                patterns: lines(AppSettings.shared.silentRedirectPatterns.stringValue),
                abortPatterns: lines(AppSettings.shared.silentRedirectAbortPatterns.stringValue),
                timeout: TimeInterval(min(max(stored == 0 ? 3 : stored, 1), 10))
            )
        }

        /// One trimmed, non-empty substring per line.
        private static func lines(_ raw: String) -> [String] {
            raw.split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
        }
    }

    /// True when `url` opts into silent probing under the current settings.
    static func shouldProbe(_ url: URL) -> Bool {
        matchesAny(url, Config.current.patterns)
    }

    /// The silent-redirect target for `url`: its tracking-unwrapped form when that opts into
    /// probing, else nil. Pairs the tracking unwrap with `shouldProbe` in one place, so a caller
    /// that must decide *before* opening whether a load is an app-handoff link to divert into the
    /// probe (e.g. a `window.open()` popup, which otherwise keeps `window.opener`) doesn't
    /// re-implement the combination. The `.linkActivated` new-tab path needs no such pre-check —
    /// it always routes through the pipeline, which unwraps and probes downstream.
    static func probeTarget(for url: URL) -> URL? {
        let target = TrackingURLUnwrapper.unwrap(url) ?? url
        return shouldProbe(target) ? target : nil
    }

    /// True when reaching `url` during a probe means no app handoff is coming (e.g. a sign-in
    /// landing), so the wait should end and the page open as a tab now.
    static func shouldAbortWait(_ url: URL) -> Bool {
        matchesAny(url, Config.current.abortPatterns)
    }

    private static func matchesAny(_ url: URL, _ patterns: [String]) -> Bool {
        guard !patterns.isEmpty else { return false }
        let s = url.absoluteString
        return patterns.contains { s.localizedCaseInsensitiveContains($0) }
    }

    private unowned let store: TabViewStore
    init(store: TabViewStore) { self.store = store }

    /// An in-flight probe: the live surface being tested plus its teardown timer. Retained in
    /// `sessions` so the web view keeps running (and the timer keeps ticking) until it resolves.
    private final class Session {
        let surface: Surface
        let container: WebViewContainer
        let coordinator: WebView.Coordinator
        let injectScripts: [URL]
        let profile: Profile
        /// Insert the promoted tab — run when the probe finds no app handoff (an abort-pattern
        /// match or the timeout), never when it captures one.
        let onNoHandoff: () -> Void
        var timer: Timer?

        init(surface: Surface, container: WebViewContainer, coordinator: WebView.Coordinator,
             injectScripts: [URL], profile: Profile, onNoHandoff: @escaping () -> Void) {
            self.surface = surface
            self.container = container
            self.coordinator = coordinator
            self.injectScripts = injectScripts
            self.profile = profile
            self.onNoHandoff = onNoHandoff
        }
    }

    private var sessions: [UUID: Session] = [:]

    /// Begin probing `surface`'s URL in a detached web view. If it hands off to an app scheme
    /// (possibly after bouncing through web URLs, e.g. Zoom), that app is opened and the surface
    /// is discarded. Otherwise — on an abort-pattern match or the timeout — `onNoHandoff` runs,
    /// by which point the live surface is registered so inserting a tab for it shows the loaded
    /// page as-is. `userInitiated` records the first load in URL history, like a normal link open.
    func probe(surface: Surface, injectScripts: [URL], profile: Profile,
               userInitiated: Bool, onNoHandoff: @escaping () -> Void) {
        guard let url = surface.browserURL else { onNoHandoff(); return }
        let config = Config.current

        // Build the live browser view the same way a real tab does, so a promoted probe is
        // indistinguishable from a normally-opened tab — but unwired: the probe installs its own
        // capture hook below and wires the coordinator only if it's promoted (see `promote`).
        // Inject the visibility spoof so the detached (windowless, hence WebKit-"hidden") page
        // still fires a visibility-gated app handoff, e.g. Zoom's zoomus:// (see the script).
        let (container, webView, coordinator) = store.makeBrowserView(
            surfaceID: surface.id, url: url, injectScripts: injectScripts,
            profile: profile, userInitiated: userInitiated, wire: false,
            extraUserScripts: [Self.visibilitySpoofScript]
        )
        // Give the detached web view a real viewport so the page lays out and runs its redirect
        // script as it would in a tab; it's in no window, so this costs nothing visually. The
        // container's `layout()` sizes the web view to match if it is later shown as a tab.
        let viewport = NSRect(origin: .zero, size: Self.viewportSize)
        container.frame = viewport
        webView.frame = viewport

        let id = surface.id
        let session = Session(surface: surface, container: container, coordinator: coordinator,
                              injectScripts: injectScripts, profile: profile, onNoHandoff: onNoHandoff)
        sessions[id] = session

        // The probe completes by capturing a main-frame handoff to an app scheme (silent
        // auto-open). Web redirects the page takes along the way are ignored — an app handoff
        // can bounce through web URLs first (e.g. Zoom) — except when one matches a configured
        // "no handoff coming" pattern, which ends the wait early and shows the page as a tab.
        coordinator.onExternalScheme = { [weak self] captured in
            self?.captured(id, url: captured)
        }
        coordinator.onProbeNavigation = { [weak self] navURL in
            guard SilentRedirectProber.shouldAbortWait(navURL) else { return }
            sessionLog("SilentRedirectProber: \(id.uuidString.prefix(4)) hit no-handoff URL \(navURL.absoluteString) — ending wait early")
            self?.promote(id)
        }

        // Fallback: no app handoff within the window (a plain page, or a handoff we couldn't
        // observe) resolves on the timer, promoting the loaded page to a tab.
        session.timer = Timer.scheduledTimer(withTimeInterval: config.timeout, repeats: false) { [weak self] _ in
            self?.promote(id)
        }
        sessionLog("SilentRedirectProber: probing \(id.uuidString.prefix(4)) → \(url.absoluteString) (timeout \(config.timeout)s)")
    }

    // MARK: - Resolution

    /// Redirected to an app scheme: open it and discard the throwaway surface.
    private func captured(_ id: UUID, url: URL) {
        guard let session = finish(id) else { return }
        sessionLog("SilentRedirectProber: \(id.uuidString.prefix(4)) → app scheme \(url.scheme ?? "?") — opening, discarding page")
        NSWorkspace.shared.open(url)
        // Register the surface, then hand it to the grace-window GC — the same reap path a
        // closed tab takes — so the page is torn down cleanly by the sweep rather than abruptly.
        let reg = SurfaceRegistry.shared
        reg.views[id] = WebHostView(page: session.container)
        reg.coordinators[id] = session.coordinator
        reg.cachedSurfaces[id] = session.surface
        reg.closeView(for: id)
    }

    /// No app handoff within the timeout: promote the already-loaded surface into a tab.
    private func promote(_ id: UUID) {
        guard let session = finish(id) else { return }
        sessionLog("SilentRedirectProber: \(id.uuidString.prefix(4)) no app handoff — promoting to tab")
        let coordinator = session.coordinator
        // Drop the probe-only hooks: a real tab prompts for external links.
        coordinator.onExternalScheme = nil
        coordinator.onProbeNavigation = nil
        // Undo the visibility spoof so this now-real tab reports its true visibility again (a
        // background tab must be able to pause video, throttle timers, etc.). The injected
        // overrides are own properties, so deleting them re-exposes the native getters.
        coordinator.wkWebView?.evaluateJavaScript(Self.visibilityRestoreJS, completionHandler: nil)
        // Register the live view so `TabViewStore.view(for:)` hands back this loaded surface
        // rather than building a fresh one — no second load. Full wiring so it behaves as any
        // browser tab. (The initial commit already happened during the probe, before wiring, so
        // a promoted page isn't added to URL-bar history — an acceptable gap for the rare
        // matched-but-not-redirecting link.)
        let reg = SurfaceRegistry.shared
        reg.views[id] = WebHostView(page: session.container)
        reg.coordinators[id] = coordinator
        reg.cachedSurfaces[id] = session.surface
        store.wireBrowserCoordinator(coordinator, surfaceID: id,
                                     injectScripts: session.injectScripts, profile: session.profile)
        session.onNoHandoff()
    }

    /// Claim a session for resolution: removing it from `sessions` is the atomic hand-off, so
    /// whichever of capture/timeout fires first gets the session and the other gets nil.
    private func finish(_ id: UUID) -> Session? {
        guard let session = sessions.removeValue(forKey: id) else { return nil }
        session.timer?.invalidate()
        session.timer = nil
        return session
    }

    /// A normal viewport for the detached probe web view, so a page lays out and runs its
    /// redirect script as it would in a tab.
    private static let viewportSize = NSSize(width: 1024, height: 768)

    // MARK: - Visibility spoof

    /// A probe web view is in no window, so WebKit reports its document as hidden
    /// (`visibilityState === "hidden"`, `document.hidden === true`, `hasFocus() === false`).
    /// Sites that only hand off to their app when the page is visible — e.g. a Zoom join page
    /// firing `zoomus://` — then take a "can't launch" fallback instead, and the probe never
    /// sees the handoff. Overriding these to report visible (as own instance properties, so
    /// `promote` can `delete` them to restore the native getters) lets the handoff fire.
    private static let visibilitySpoofScript = WKUserScript(
        source: """
        (function () {
          try {
            Object.defineProperty(document, 'visibilityState', { configurable: true, get: function () { return 'visible'; } });
            Object.defineProperty(document, 'hidden', { configurable: true, get: function () { return false; } });
            document.hasFocus = function () { return true; };
          } catch (e) {}
        })();
        """,
        injectionTime: .atDocumentStart,
        forMainFrameOnly: true
    )

    /// Removes the spoof's own-property overrides, re-exposing the native visibility getters.
    private static let visibilityRestoreJS = """
    (function () {
      try {
        delete document.visibilityState;
        delete document.hidden;
        delete document.hasFocus;
      } catch (e) {}
    })();
    """
}
