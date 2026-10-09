//
//  TerminalApp.swift
//  Deepscape
//
//  Singleton wrapper around GhosttyKit's app lifecycle.
//

import Cocoa
import GhosttyKit

final class TerminalApp {
    static let shared = TerminalApp()

    private(set) var app: ghostty_app_t?
    private var config: ghostty_config_t?
    private var configObserver: NSObjectProtocol?
    /// Coalesces a burst of settings writes (e.g. dragging a padding slider) into one reload.
    private let configDebouncer = Debouncer()

    /// Finalized configs keyed by variant ("light"/"dark"), applied to individual
    /// surfaces so each terminal renders in its tab's resolved theme.
    private var themeConfigs: [String: ghostty_config_t] = [:]

    /// Live terminal containers, tracked weakly so their per-surface theme can be
    /// re-applied after a settings reload (which resets surfaces to the app config).
    private let liveContainers = NSHashTable<TerminalContainer>.weakObjects()

    private init() {
        // Render the terminal config from current settings.
        GhosttyConfigSync.sync()

        // Point libghostty at its bundled resources (the shell-integration scripts) so it
        // can inject cwd/title reporting into the shell. Without this, libghostty logs
        // "no resources dir set, shell integration disabled" and OSC 7 pwd events — which
        // drive terminal working-directory persistence — never fire.
        if let dir = Bundle.main.resourceURL?
            .appendingPathComponent("resources/ghostty", isDirectory: true).path {
            setenv("GHOSTTY_RESOURCES_DIR", dir, 1)
            sessionLog("TerminalApp: GHOSTTY_RESOURCES_DIR=\(dir)")
        }

        // ghostty_init must be called once before anything else.
        let argc = UInt(CommandLine.argc)
        guard ghostty_init(argc, CommandLine.unsafeArgv) == GHOSTTY_SUCCESS else {
            sessionLog("TerminalApp: ghostty_init failed")
            return
        }
        ProgramStatusReport.install()

        guard let cfg = Self.makeConfig(variant: GhosttyConfigSync.baseVariant) else {
            sessionLog("TerminalApp: building the base config failed")
            return
        }
        self.config = cfg
        sessionLog("TerminalApp: loaded \(GhosttyConfigSync.baseVariant) base config")

        // Build the per-variant configs used for per-tab theme overrides.
        loadThemeConfigs()

        // Build runtime callbacks.
        var runtime = ghostty_runtime_config_s(
            userdata: Unmanaged.passUnretained(self).toOpaque(),
            supports_selection_clipboard: false,
            wakeup_cb: { userdata in
                DispatchQueue.main.async {
                    guard let userdata else { return }
                    let app = Unmanaged<TerminalApp>.fromOpaque(userdata).takeUnretainedValue()
                    app.tick()
                }
            },
            action_cb: { app, target, action in
                guard target.tag == GHOSTTY_TARGET_SURFACE else { return false }
                let surface = target.target.surface
                guard let userdata = ghostty_surface_userdata(surface) else { return false }

                // Resolve the owning container synchronously, while ghostty still holds
                // this surface's userdata (so the container is guaranteed alive), and
                // capture it strongly in each async block below. Resolving inside the
                // block instead let the container be deallocated before the block ran —
                // e.g. when a pane collapse tears the surface down first — so the block's
                // `takeUnretainedValue()` retained freed memory and crashed in objc_retain.
                let container = Unmanaged<TerminalContainer>.fromOpaque(userdata).takeUnretainedValue()

                switch action.tag {
                case GHOSTTY_ACTION_DESKTOP_NOTIFICATION:
                    let title = String(cString: action.action.desktop_notification.title)
                    let body = String(cString: action.action.desktop_notification.body)
                    DispatchQueue.main.async {
                        container.onNotification?(title, body)
                    }
                    return true

                case GHOSTTY_ACTION_MOUSE_OVER_LINK:
                    // An empty address means the pointer left the link.
                    let link = action.action.mouse_over_link
                    let url = link.url.flatMap { ptr in
                        link.len > 0
                            ? String(decoding: UnsafeRawBufferPointer(start: ptr, count: link.len),
                                     as: UTF8.self)
                            : nil
                    }
                    DispatchQueue.main.async {
                        container.onLinkHover?(url)
                    }
                    return true

                case GHOSTTY_ACTION_COMMAND_FINISHED:
                    let finished = action.action.command_finished
                    DispatchQueue.main.async {
                        container.notifyCommandFinished(exitCode: Int(finished.exit_code),
                                                        duration: finished.duration)
                    }
                    return true

                case GHOSTTY_ACTION_PWD:
                    guard let ptr = action.action.pwd.pwd else { return true }
                    let pwd = String(cString: ptr)
                    DispatchQueue.main.async {
                        guard container.currentPwd != pwd else { return }
                        container.currentPwd = pwd
                        // The cwd lives on the view, not the model, so it wouldn't otherwise
                        // trigger a session save — mark the session dirty for the next flush.
                        SessionManager.shared.markDirty()
                    }
                    return true

                case GHOSTTY_ACTION_START_SEARCH:
                    let needle: String?
                    if let ptr = action.action.start_search.needle {
                        needle = String(cString: ptr)
                    } else {
                        needle = nil
                    }
                    DispatchQueue.main.async {
                        container.onSearchStart?(needle ?? "")
                    }
                    return true

                case GHOSTTY_ACTION_END_SEARCH:
                    DispatchQueue.main.async {
                        container.onSearchEnd?()
                    }
                    return true

                case GHOSTTY_ACTION_SEARCH_TOTAL:
                    let total = action.action.search_total.total
                    let value: Int? = total >= 0 ? Int(total) : nil
                    DispatchQueue.main.async {
                        container.onSearchTotal?(value)
                    }
                    return true

                case GHOSTTY_ACTION_SEARCH_SELECTED:
                    let selected = action.action.search_selected.selected
                    let value: Int? = selected >= 0 ? Int(selected) : nil
                    DispatchQueue.main.async {
                        container.onSearchSelected?(value)
                    }
                    return true

                case GHOSTTY_ACTION_MOUSE_SHAPE:
                    guard let cursor = NSCursor.ghostty(action.action.mouse_shape) else { return true }
                    DispatchQueue.main.async {
                        container.cursor = cursor
                    }
                    return true

                case GHOSTTY_ACTION_MOUSE_VISIBILITY:
                    // Only `mouse-hide-while-typing` drives this, so hiding until the next
                    // move is the whole contract — mirrors Ghostty.app's `setCursorVisibility`.
                    let hidden = action.action.mouse_visibility == GHOSTTY_MOUSE_HIDDEN
                    DispatchQueue.main.async {
                        NSCursor.setHiddenUntilMouseMoves(hidden)
                    }
                    return true

                case GHOSTTY_ACTION_SCROLLBAR:
                    DispatchQueue.main.async {
                        container.onViewportChange?()
                    }
                    // Observed only; Deepscape draws no scrollbar of its own.
                    return false

                case GHOSTTY_ACTION_OPEN_URL:
                    let open = action.action.open_url
                    guard let ptr = open.url else { return false }
                    let value = String(
                        decoding: UnsafeRawBufferPointer(start: ptr, count: Int(open.len)),
                        as: UTF8.self)
                    let isHyperlink = open.kind == GHOSTTY_ACTION_OPEN_URL_KIND_OSC8
                    DispatchQueue.main.async {
                        if isHyperlink {
                            container.openHyperlink(value)
                        } else {
                            container.openDetectedLink(value)
                        }
                    }
                    // Always handled: returning false would hand the target back to the
                    // core, which refuses OSC 8 on macOS and runs `/usr/bin/open` on a
                    // detected link, bypassing `target(forDetected:)`.
                    return true

                default:
                    return false
                }
            },
            read_clipboard_cb: { userdata, loc, state, mimes, mimesLen, list in
                guard let userdata else { return GHOSTTY_CLIPBOARD_READ_UNSUPPORTED }
                let container = Unmanaged<TerminalContainer>.fromOpaque(userdata).takeUnretainedValue()
                guard let surface = container.surface, let state else {
                    return GHOSTTY_CLIPBOARD_READ_UNSUPPORTED
                }
                guard let text = NSPasteboard.general.string(forType: .string) else {
                    return GHOSTTY_CLIPBOARD_READ_UNAVAILABLE
                }
                // Deepscape only serves plain text. The read goes in unconfirmed so libghostty
                // applies `clipboard-read` and `clipboard-paste-protection`, routing anything
                // that needs a yes through `confirm_read_clipboard_cb`.
                GhosttyClipboard.complete(surface: surface, state: state,
                                          contents: [("text/plain", Data(text.utf8))],
                                          confirmed: false)
                return GHOSTTY_CLIPBOARD_READ_STARTED
            },
            confirm_read_clipboard_cb: { userdata, confirm, state, request in
                guard let userdata else { return }
                let container = Unmanaged<TerminalContainer>.fromOpaque(userdata).takeUnretainedValue()
                guard let surface = container.surface, let state else { return }
                guard let confirm else {
                    ghostty_surface_deny_clipboard_request(surface, state)
                    return
                }
                // The payload is only lent for this call, so copy it before asking.
                let confirmation = TerminalClipboardConfirmation(confirm.pointee, request: request)
                DispatchQueue.main.async {
                    container.confirmClipboardRequest(confirmation, state: state)
                }
            },
            write_clipboard_cb: { userdata, loc, content, len, confirm in
                guard let content, len > 0 else { return }
                // Write the first content entry's data to the pasteboard
                let data = content.pointee
                if let ptr = data.data {
                    let str = String(cString: ptr)
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(str, forType: .string)
                }
            },
            close_surface_cb: { userdata, processAlive in
                sessionLog("TerminalApp: surface closed (processAlive=\(processAlive))")
                guard let userdata else { return }
                DispatchQueue.main.async {
                    let container = Unmanaged<TerminalContainer>
                        .fromOpaque(userdata).takeUnretainedValue()
                    container.onSurfaceClosed?()
                }
            }
        )

        guard let ghosttyApp = ghostty_app_new(&runtime, cfg) else {
            sessionLog("TerminalApp: ghostty_app_new failed")
            return
        }
        self.app = ghosttyApp
        sessionLog("TerminalApp: initialized successfully — libghostty \(BuildInfo.ghosttySHA), experimental: \(String(cString: ghostty_deepscape_experimental()))")

        configObserver = NotificationCenter.default.addObserver(
            forName: GhosttyConfigSync.didChange, object: nil, queue: .main
        ) { [weak self] _ in
            self?.configDebouncer.debounce(key: "ghostty-config") { self?.reloadConfig() }
        }
    }

    /// A finalized config built from Deepscape's rendered settings for `variant`.
    ///
    /// Only Deepscape's own config is loaded, never Ghostty's default user configs
    /// (~/.config/ghostty/config, ~/Library/Application Support/com.mitchellh.ghostty/config):
    /// a standalone Ghostty install would otherwise bleed its settings (e.g. font-size) into
    /// Deepscape's terminals, making them render differently from machine to machine.
    private static func makeConfig(variant: String) -> ghostty_config_t? {
        guard let text = GhosttyConfigSync.config(for: variant),
              let cfg = ghostty_config_new() else { return nil }
        let label = "Deepscape \(variant) terminal settings"
        text.withCString { str in
            label.withCString { ghostty_config_load_string(cfg, str, UInt(text.utf8.count), $0) }
        }
        ghostty_config_finalize(cfg)
        // A line Ghostty rejects keeps that option at its default without any other sign, so
        // surface every rejection.
        for i in 0..<ghostty_config_diagnostics_count(cfg) {
            let diagnostic = ghostty_config_get_diagnostic(cfg, i)
            let message = diagnostic.message.map { String(cString: $0) } ?? "?"
            sessionLog("TerminalApp: \(variant) config: \(message)")
        }
        return cfg
    }

    func tick() {
        guard let app else { return }
        ghostty_app_tick(app)
    }

    /// Rebuild the configuration from the rendered settings and push it to the running Ghostty app.
    /// Existing surfaces pick up the new settings (fonts, colors, etc.) without
    /// needing to be destroyed and recreated.
    func reloadConfig() {
        guard let app else { return }
        guard let cfg = Self.makeConfig(variant: GhosttyConfigSync.baseVariant) else {
            sessionLog("TerminalApp: reloadConfig – building the base config failed")
            return
        }

        ghostty_app_update_config(app, cfg)

        // Replace the old config so deinit frees the right one.
        if let old = self.config { ghostty_config_free(old) }
        self.config = cfg
        sessionLog("TerminalApp: reloaded \(GhosttyConfigSync.baseVariant) base config")

        // Rebuild the per-variant configs and re-apply each surface's theme, since
        // ghostty_app_update_config reset every surface to the app-level config above.
        loadThemeConfigs()
        for container in liveContainers.allObjects {
            container.applyThemeToSurface()
            // A zoomed terminal's font size survives the reload as is; re-size it against
            // the base size, which may have changed (`TerminalContainer.applyZoom`).
            if container.zoom != 1 { container.applyZoom() }
        }
    }

    // MARK: - Per-tab theme configs

    /// Build (or rebuild) the light/dark configs from the rendered settings, freeing any
    /// previous ones.
    private func loadThemeConfigs() {
        freeThemeConfigs()
        for variant in GhosttyConfigSync.variants {
            themeConfigs[variant] = Self.makeConfig(variant: variant)
        }
        sessionLog("TerminalApp: loaded \(themeConfigs.count) theme config(s)")
    }

    private func freeThemeConfigs() {
        for cfg in themeConfigs.values { ghostty_config_free(cfg) }
        themeConfigs.removeAll()
    }

    /// The finalized config for a variant ("light"/"dark"), used to theme a single
    /// surface via `ghostty_surface_update_config`.
    func themeConfig(for variant: String) -> ghostty_config_t? {
        themeConfigs[variant]
    }

    /// Track a live container so its theme can be re-applied after a settings reload.
    func registerContainer(_ container: TerminalContainer) {
        liveContainers.add(container)
    }

    deinit {
        if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
        if let app { ghostty_app_free(app) }
        if let config { ghostty_config_free(config) }
        freeThemeConfigs()
    }
}
