//
//  SessionManager.swift
//  Deepscape
//
//  Persists the set of open windows to ~/.deepscape/session.json and restores them at
//  launch. A single file mirrors the currently-open windows, in front-to-back order:
//  a config-backed window is stored as a path reference (reopened from its project file,
//  keeping live-reload), while an ad-hoc window is stored as its full inline layout.
//  Empty default windows (a lone "new" chooser) aren't persisted.
//

import AppKit
import Combine

final class SessionManager {
    static let shared = SessionManager()

    private struct SessionFile: Codable { var windows: [Entry] }
    /// One window: either a reference to a project config, or an inline ad-hoc layout.
    private struct Entry: Codable {
        var configPath: String?
        var layout: WindowConfig?
    }

    /// Suppresses saves while the app is quitting, so windows closing during termination
    /// don't erase the session we want to restore next launch.
    private var isTerminating = false
    /// Set when something worth persisting changed (structural edit, window open/close, a
    /// terminal's cwd). The periodic timer writes only when this is set; the file is also
    /// written unconditionally at quit. This keeps writes infrequent instead of on every
    /// change, while still capturing silent changes (cwd, live URLs) within one interval.
    private var isDirty = false
    private var flushTimer: Timer?
    /// How often a dirty session is flushed to disk.
    private let flushInterval: TimeInterval = 300  // 5 minutes
    /// Per-controller subscriptions to content changes, so structural edits mark dirty.
    private var observers: [ObjectIdentifier: AnyCancellable] = [:]

    private var sessionURL: URL {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".deepscape", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("session.json")
    }

    // MARK: - Window lifecycle hooks

    /// Track a newly created window: observe its content changes (mark dirty) and start
    /// the periodic flush.
    func windowOpened(_ controller: WindowController) {
        observers[ObjectIdentifier(controller)] = controller.objectWillChange.sink { [weak self] in
            self?.markDirty()
        }
        startFlushTimerIfNeeded()
        markDirty()
    }

    /// A window closed by the user: drop its observer and mark the session dirty.
    func windowClosed(_ controller: WindowController) {
        observers[ObjectIdentifier(controller)] = nil
        markDirty()
    }

    /// Note that the session needs saving. Cheap — no write happens here; the periodic
    /// timer (or quit) does the actual write. Called for structural edits, window
    /// open/close, and terminal working-directory changes.
    func markDirty() {
        guard !isTerminating else { return }
        isDirty = true
    }

    // MARK: - Save

    private func startFlushTimerIfNeeded() {
        guard flushTimer == nil else { return }
        flushTimer = Timer.scheduledTimer(withTimeInterval: flushInterval, repeats: true) { [weak self] _ in
            self?.flush()
        }
    }

    /// Write the session if it changed since the last write.
    private func flush() {
        guard isDirty, !isTerminating else { return }
        saveNow()
        isDirty = false
    }

    /// Write the current open windows to the session file immediately, front-to-back so
    /// z-order is restored (the frontmost window is created last, ending up on top).
    private func saveNow() {
        let ordered = NSApp.orderedWindows.reversed().compactMap { window in
            WindowController.allControllers.first { $0.window === window }
        }
        let entries: [Entry] = ordered.compactMap { controller in
            if let path = controller.configPath {
                return Entry(configPath: path, layout: nil)
            }
            guard !controller.isEmptyDefault else { return nil }
            return Entry(configPath: nil, layout: controller.currentWindowConfig())
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        do {
            let data = try encoder.encode(SessionFile(windows: entries))
            try data.write(to: sessionURL)
            debugLog("SessionManager: saved session with \(entries.count) window(s)")
        } catch {
            debugLog("SessionManager: failed to save session: \(error)")
        }
    }

    // MARK: - Restore

    /// Restore the saved session if no windows are open yet (a `ds`/URL cold start wins).
    /// Returns whether any window was opened.
    @discardableResult
    func restoreIfNeeded() -> Bool {
        guard WindowController.allControllers.allSatisfy({ $0.window == nil }) else { return false }
        guard let data = try? Data(contentsOf: sessionURL) else { return false }
        guard let session = try? JSONDecoder().decode(SessionFile.self, from: data),
              !session.windows.isEmpty else { return false }

        var restored = 0
        for entry in session.windows {
            if let path = entry.configPath {
                if ConfigSyncManager.shared.restoreConfigWindow(path: path) { restored += 1 }
            } else if let layout = entry.layout {
                WindowManager.shared.createWindow(config: layout)
                restored += 1
            }
        }
        debugLog("SessionManager: restored \(restored) of \(session.windows.count) window(s)")
        if restored > 0 { NSApp.activate(ignoringOtherApps: true) }
        return restored > 0
    }

    // MARK: - Termination

    /// Take one final snapshot (capturing live URLs and terminal cwds) and then stop
    /// saving, so windows closing during quit don't shrink the session.
    func prepareForTermination() {
        debugLog("SessionManager: termination — writing final session snapshot")
        flushTimer?.invalidate()
        flushTimer = nil
        saveNow()
        isTerminating = true
    }
}
