//
//  SessionManager.swift
//  Deepscape
//
//  Persists the set of open windows to ~/.deepscape/session.json (session-debug.json for a
//  debug build, so it never clobbers a stable copy's layout) and restores them at
//  launch. The file is a `Workspace` — the same shape as a project config — holding every
//  open window inline with its live state, back-to-front. Empty default windows (a lone
//  "new" selector) aren't persisted.
//

import AppKit
import Combine
import UniformTypeIdentifiers

final class SessionManager {
    static let shared = SessionManager()

    /// Suppresses saves while the app is quitting, so windows closing during termination
    /// don't erase the session we want to restore next launch.
    private(set) var isTerminating = false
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

    /// Fires whenever the session is marked dirty — i.e. anything worth persisting changed
    /// (structural edit, window open/close, tab rename, terminal cwd). Live observers such
    /// as the Layout Tree window subscribe to refresh reactively. Coalesce on the receiving
    /// side: this can fire many times in one runloop turn, and from `objectWillChange` it
    /// fires just *before* the mutation, so defer reads (e.g. debounce on the main runloop).
    let didChange = PassthroughSubject<Void, Never>()

    private var sessionURL: URL { AppEnvironment.sessionFile }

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
        didChange.send()
    }

    // MARK: - Save

    private func startFlushTimerIfNeeded() {
        guard flushTimer == nil else { return }
        flushTimer = Timer.scheduledTimer(withTimeInterval: flushInterval, repeats: true) { [weak self] _ in
            self?.flush()
        }
    }

    /// Write the session in the next runloop turn, rather than with the periodic timer.
    func saveSoon() {
        isDirty = true
        DispatchQueue.main.async { [weak self] in self?.flush() }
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
        guard let data = currentWorkspace().layoutJSON() else {
            sessionLog("SessionManager: failed to save session")
            return
        }
        do {
            try data.write(to: sessionURL)
            sessionLog("SessionManager: saved session")
        } catch {
            sessionLog("SessionManager: failed to save session: \(error)")
        }
    }

    /// Snapshot the currently-open windows, back-to-front so z-order is restored (the
    /// frontmost window is created last, ending up on top). Empty default windows are skipped.
    private func currentWorkspace() -> Workspace {
        let ordered = NSApp.orderedWindows.reversed().compactMap { window in
            WindowController.allControllers.first { $0.window === window }
        }
        let keyWindow = WindowManager.shared.lastKeyWindow
        return Workspace(windows: ordered.compactMap { controller in
            // Privacy windows are ephemeral by definition — never persist or restore them,
            // or we'd try to rehydrate a session whose in-memory store no longer exists.
            guard !controller.isPrivacy, !controller.isEmptyDefault else { return nil }
            var config = controller.currentWindowConfig()
            // Restore makes this window key; z-order can't carry it (see `WindowManager.open`).
            if controller.window === keyWindow { config.focused = true }
            return config
        })
    }

    // MARK: - Restore

    /// Restore the saved session if no windows are open yet (a `ds`/URL cold start wins).
    /// Returns whether any window was opened.
    @discardableResult
    func restoreIfNeeded() -> Bool {
        guard WindowController.allControllers.allSatisfy({ $0.window == nil }) else { return false }
        guard let data = try? Data(contentsOf: sessionURL) else { return false }
        let session: Workspace
        do {
            session = try JSONDecoder().decode(Workspace.self, from: data)
        } catch {
            sessionLog("SessionManager: ignoring unreadable session: \(error)")
            return false
        }
        guard !session.windows.isEmpty else { return false }

        PortAllocator.shared.reserve(session.windows.flatMap { $0.scene?.portBases ?? [] })
        let restored = WindowManager.shared.open(session.windows).count
        sessionLog("SessionManager: restored \(restored) of \(session.windows.count) window(s)")
        if restored > 0 { NSApp.activate(ignoringOtherApps: true) }
        return restored > 0
    }

    // MARK: - Manual export / import

    /// Save the current session (all open windows) to a JSON file the user picks.
    func exportSession() {
        guard let data = currentWorkspace().layoutJSON() else {
            sessionLog("SessionManager: session export failed to encode")
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "session.json"
        panel.canCreateDirectories = true
        let complete: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try data.write(to: url)
                sessionLog("SessionManager: exported session to \(url.path)")
            } catch {
                sessionLog("SessionManager: session export failed: \(error)")
            }
        }
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: complete)
        } else {
            complete(panel.runModal())
        }
    }

    /// Open a layout file the user picks — a session, window or tab — as windows, closing nothing.
    /// Several windows are a session and merge into the open ones (see `WindowManager.open`); a
    /// single window or a tab opens as a copy.
    func importLayout() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        let complete: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            let opened: Int
            do {
                let data = try Data(contentsOf: url)
                let layout = try LayoutFile.decode(from: data, baseDir: url.deletingLastPathComponent().path)
                if case .windows(let windows) = layout, windows.count > 1 {
                    // Read as saved: the fresh target scopes of a decoded layout would cut the links
                    // between panes of a window that's still open and only gets updated.
                    opened = WindowManager.shared.open(try Workspace.read(from: data).windows).count
                } else {
                    opened = WindowController.openAsNewWindows(layout.asWindows).count
                }
            } catch {
                return LayoutErrorDialog.show(error, file: url.path, on: NSApp.keyWindow)
            }
            sessionLog("SessionManager: imported \(opened) window(s) from \(url.path)")
            if opened > 0 { NSApp.activate(ignoringOtherApps: true) }
        }
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: complete)
        } else {
            complete(panel.runModal())
        }
    }

    // MARK: - Termination

    /// Take one final snapshot (capturing live URLs and terminal cwds) and then stop
    /// saving, so windows closing during quit don't shrink the session.
    func prepareForTermination() {
        sessionLog("SessionManager: termination — writing final session snapshot")
        flushTimer?.invalidate()
        flushTimer = nil
        LayoutSync.shared.syncAll()
        saveNow()
        isTerminating = true
    }
}
