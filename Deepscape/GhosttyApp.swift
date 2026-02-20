//
//  GhosttyApp.swift
//  Deepscape
//
//  Singleton wrapper around GhosttyKit's app lifecycle.
//

import Cocoa
import GhosttyKit

final class GhosttyApp {
    static let shared = GhosttyApp()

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
            debugLog("GhosttyApp: ghostty_init failed")
            return
        }

        // Load configuration from ~/.deepscape/ghostty.conf.
        guard let cfg = ghostty_config_new() else {
            debugLog("GhosttyApp: ghostty_config_new failed")
            return
        }
        ghostty_config_load_default_files(cfg)
        ghostty_config_load_recursive_files(cfg)
        Self.configPath.withCString { ghostty_config_load_file(cfg, $0) }
        ghostty_config_finalize(cfg)
        self.config = cfg
        debugLog("GhosttyApp: loaded config from \(Self.configPath)")

        // Build runtime callbacks.
        var runtime = ghostty_runtime_config_s(
            userdata: Unmanaged.passUnretained(self).toOpaque(),
            supports_selection_clipboard: false,
            wakeup_cb: { userdata in
                DispatchQueue.main.async {
                    guard let userdata else { return }
                    let app = Unmanaged<GhosttyApp>.fromOpaque(userdata).takeUnretainedValue()
                    app.tick()
                }
            },
            action_cb: { _, _, _ in false },
            read_clipboard_cb: { userdata, loc, state in
                guard let userdata, let state else { return }
                let container = Unmanaged<GhosttyTerminalContainer>.fromOpaque(userdata).takeUnretainedValue()
                guard let surface = container.surface else { return }
                let content = NSPasteboard.general.string(forType: .string) ?? ""
                content.withCString { cStr in
                    ghostty_surface_complete_clipboard_request(surface, cStr, state, true)
                }
            },
            confirm_read_clipboard_cb: { userdata, str, state, request in
                guard let userdata, let state else { return }
                let container = Unmanaged<GhosttyTerminalContainer>.fromOpaque(userdata).takeUnretainedValue()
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
                debugLog("GhosttyApp: surface closed (processAlive=\(processAlive))")
                guard let userdata else { return }
                DispatchQueue.main.async {
                    let container = Unmanaged<GhosttyTerminalContainer>
                        .fromOpaque(userdata).takeUnretainedValue()
                    container.onSurfaceClosed?()
                }
            }
        )

        guard let ghosttyApp = ghostty_app_new(&runtime, cfg) else {
            debugLog("GhosttyApp: ghostty_app_new failed")
            return
        }
        self.app = ghosttyApp
        debugLog("GhosttyApp: initialized successfully")
    }

    func tick() {
        guard let app else { return }
        ghostty_app_tick(app)
    }

    private static func ensureConfigFile() {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: configPath) else { return }
        guard let bundled = Bundle.main.path(forResource: "ghostty", ofType: "conf") else {
            debugLog("GhosttyApp: bundled ghostty.conf not found")
            return
        }
        let dir = (configPath as NSString).deletingLastPathComponent
        try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        do {
            try fm.copyItem(atPath: bundled, toPath: configPath)
            debugLog("GhosttyApp: created \(configPath) from bundled default")
        } catch {
            debugLog("GhosttyApp: failed to copy config: \(error)")
        }
    }

    deinit {
        if let app { ghostty_app_free(app) }
        if let config { ghostty_config_free(config) }
    }
}
