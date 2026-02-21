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

    private static let configPath: String = {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return home + "/.deepscape/ghostty.conf"
    }()

    private init() {
        // Pre-populate ~/.deepscape/ghostty.conf from bundled default on first launch.
        Self.ensureConfigFile()

        // ghostty_init must be called once before anything else.
        let argc = UInt(CommandLine.argc)
        guard ghostty_init(argc, CommandLine.unsafeArgv) == GHOSTTY_SUCCESS else {
            debugLog("TerminalApp: ghostty_init failed")
            return
        }

        // Load configuration from ~/.deepscape/ghostty.conf.
        guard let cfg = ghostty_config_new() else {
            debugLog("TerminalApp: ghostty_config_new failed")
            return
        }
        ghostty_config_load_default_files(cfg)
        ghostty_config_load_recursive_files(cfg)
        Self.configPath.withCString { ghostty_config_load_file(cfg, $0) }
        ghostty_config_finalize(cfg)
        self.config = cfg
        debugLog("TerminalApp: loaded config from \(Self.configPath)")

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
                guard action.tag == GHOSTTY_ACTION_DESKTOP_NOTIFICATION,
                      target.tag == GHOSTTY_TARGET_SURFACE else { return false }
                let surface = target.target.surface
                guard let userdata = ghostty_surface_userdata(surface) else { return false }
                let title = String(cString: action.action.desktop_notification.title)
                let body = String(cString: action.action.desktop_notification.body)
                DispatchQueue.main.async {
                    let container = Unmanaged<TerminalContainer>.fromOpaque(userdata).takeUnretainedValue()
                    container.onNotification?(title, body)
                }
                return true
            },
            read_clipboard_cb: { userdata, loc, state in
                guard let userdata, let state else { return }
                let container = Unmanaged<TerminalContainer>.fromOpaque(userdata).takeUnretainedValue()
                guard let surface = container.surface else { return }
                let content = NSPasteboard.general.string(forType: .string) ?? ""
                content.withCString { cStr in
                    ghostty_surface_complete_clipboard_request(surface, cStr, state, true)
                }
            },
            confirm_read_clipboard_cb: { userdata, str, state, request in
                guard let userdata, let state else { return }
                let container = Unmanaged<TerminalContainer>.fromOpaque(userdata).takeUnretainedValue()
                guard let surface = container.surface else { return }
                ghostty_surface_complete_clipboard_request(surface, str, state, true)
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
                debugLog("TerminalApp: surface closed (processAlive=\(processAlive))")
                guard let userdata else { return }
                DispatchQueue.main.async {
                    let container = Unmanaged<TerminalContainer>
                        .fromOpaque(userdata).takeUnretainedValue()
                    container.onSurfaceClosed?()
                }
            }
        )

        guard let ghosttyApp = ghostty_app_new(&runtime, cfg) else {
            debugLog("TerminalApp: ghostty_app_new failed")
            return
        }
        self.app = ghosttyApp
        debugLog("TerminalApp: initialized successfully")
    }

    func tick() {
        guard let app else { return }
        ghostty_app_tick(app)
    }

    private static func ensureConfigFile() {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: configPath) else { return }
        guard let bundled = Bundle.main.path(forResource: "ghostty", ofType: "conf") else {
            debugLog("TerminalApp: bundled ghostty.conf not found")
            return
        }
        let dir = (configPath as NSString).deletingLastPathComponent
        try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        do {
            try fm.copyItem(atPath: bundled, toPath: configPath)
            debugLog("TerminalApp: created \(configPath) from bundled default")
        } catch {
            debugLog("TerminalApp: failed to copy config: \(error)")
        }
    }

    deinit {
        if let app { ghostty_app_free(app) }
        if let config { ghostty_config_free(config) }
    }
}
