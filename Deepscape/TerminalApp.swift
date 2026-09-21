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
    private let configWatcher = FSEventWatcher()
    private let configDebouncer = FSEventDebouncer()

    /// Finalized configs keyed by variant ("light"/"dark"), applied to individual
    /// surfaces so each terminal renders in its tab's resolved theme.
    private var themeConfigs: [String: ghostty_config_t] = [:]

    /// Live terminal containers, tracked weakly so their per-surface theme can be
    /// re-applied after a settings reload (which resets surfaces to the app config).
    private let liveContainers = NSHashTable<TerminalContainer>.weakObjects()

    private init() {
        // Ensure ghostty.conf exists and reflects current settings.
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

        // Load configuration from ~/.deepscape/ghostty.conf only. We deliberately do NOT
        // load Ghostty's default user configs (~/.config/ghostty/config,
        // ~/Library/Application Support/com.mitchellh.ghostty/config): a standalone Ghostty
        // install would otherwise bleed its settings (e.g. font-size) into Deepscape's
        // terminals, making them render differently from machine to machine. Deepscape's
        // terminal appearance is driven solely by its own settings.
        guard let cfg = ghostty_config_new() else {
            sessionLog("TerminalApp: ghostty_config_new failed")
            return
        }
        GhosttyConfigSync.basePath.withCString { ghostty_config_load_file(cfg, $0) }
        ghostty_config_finalize(cfg)
        self.config = cfg
        sessionLog("TerminalApp: loaded config from \(GhosttyConfigSync.basePath)")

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

                default:
                    return false
                }
            },
            read_clipboard_cb: { userdata, loc, state, mimes, mimesLen, list in
                guard let userdata else { return GHOSTTY_CLIPBOARD_READ_UNSUPPORTED }
                let container = Unmanaged<TerminalContainer>.fromOpaque(userdata).takeUnretainedValue()
                guard let surface = container.surface else { return GHOSTTY_CLIPBOARD_READ_UNSUPPORTED }
                guard let text = NSPasteboard.general.string(forType: .string) else {
                    return GHOSTTY_CLIPBOARD_READ_UNAVAILABLE
                }
                // Deepscape only serves plain text and auto-approves reads.
                "text/plain".withCString { mimeStr in
                    text.withCString { dataStr in
                        var content = ghostty_clipboard_content_s(
                            mime: mimeStr, data: dataStr, len: strlen(dataStr))
                        withUnsafePointer(to: &content) { contentPtr in
                            var complete = ghostty_clipboard_complete_s(
                                contents: contentPtr,
                                contents_len: 1,
                                available: nil,
                                available_len: 0,
                                confirmed: true,
                                remember: false)
                            ghostty_surface_complete_clipboard_request(surface, &complete, state)
                        }
                    }
                }
                return GHOSTTY_CLIPBOARD_READ_STARTED
            },
            confirm_read_clipboard_cb: { userdata, confirm, state, request in
                guard let userdata else { return }
                let container = Unmanaged<TerminalContainer>.fromOpaque(userdata).takeUnretainedValue()
                guard let surface = container.surface else { return }
                guard let confirm else {
                    ghostty_surface_deny_clipboard_request(surface, state)
                    return
                }
                // Auto-approve, completing with the contents libghostty offered.
                let c = confirm.pointee
                var complete = ghostty_clipboard_complete_s(
                    contents: c.contents,
                    contents_len: c.contents_len,
                    available: c.available,
                    available_len: c.available_len,
                    confirmed: true,
                    remember: false)
                ghostty_surface_complete_clipboard_request(surface, &complete, state)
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
        sessionLog("TerminalApp: initialized successfully")

        // Watch ghostty.conf for changes (from settings sync or manual edits)
        startConfigWatcher()
    }

    func tick() {
        guard let app else { return }
        ghostty_app_tick(app)
    }

    /// Reload configuration from disk and push it to the running Ghostty app.
    /// Existing surfaces pick up the new settings (fonts, colors, etc.) without
    /// needing to be destroyed and recreated.
    func reloadConfig() {
        guard let app else { return }
        guard let cfg = ghostty_config_new() else {
            sessionLog("TerminalApp: reloadConfig – ghostty_config_new failed")
            return
        }
        // Load only Deepscape's own config — not external Ghostty configs (see init()).
        GhosttyConfigSync.basePath.withCString { ghostty_config_load_file(cfg, $0) }
        ghostty_config_finalize(cfg)

        ghostty_app_update_config(app, cfg)

        // Replace the old config so deinit frees the right one.
        if let old = self.config { ghostty_config_free(old) }
        self.config = cfg
        sessionLog("TerminalApp: reloaded config from \(GhosttyConfigSync.basePath)")

        // Rebuild the per-variant configs and re-apply each surface's theme, since
        // ghostty_app_update_config reset every surface to the app-level config above.
        loadThemeConfigs()
        for container in liveContainers.allObjects {
            container.applyThemeToSurface()
        }
    }

    // MARK: - Per-tab theme configs

    /// Build (or rebuild) the light/dark configs from their rendered files, freeing any
    /// previous ones.
    private func loadThemeConfigs() {
        freeThemeConfigs()
        for (variant, path) in [("light", GhosttyConfigSync.lightPath),
                                ("dark", GhosttyConfigSync.darkPath)] {
            guard let cfg = ghostty_config_new() else { continue }
            path.withCString { ghostty_config_load_file(cfg, $0) }
            ghostty_config_finalize(cfg)
            themeConfigs[variant] = cfg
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

    private func startConfigWatcher() {
        let dir = (GhosttyConfigSync.basePath as NSString).deletingLastPathComponent
        let managed = Set(GhosttyConfigSync.managedPaths)
        configWatcher.start(path: dir) { [weak self] paths in
            guard let self else { return }
            // Coalesce changes across all managed files under one key so a sync that
            // rewrites several of them triggers a single reload.
            if paths.contains(where: { managed.contains($0) }) {
                self.configDebouncer.debounce(path: "ghostty-config") {
                    sessionLog("TerminalApp: ghostty config changed on disk, reloading")
                    self.reloadConfig()
                }
            }
        }
    }

    deinit {
        if let app { ghostty_app_free(app) }
        if let config { ghostty_config_free(config) }
        freeThemeConfigs()
    }
}
