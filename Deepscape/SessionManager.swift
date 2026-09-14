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
import UniformTypeIdentifiers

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
        didChange.send()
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
        guard let data = encodeSession(currentEntries()) else {
            debugLog("SessionManager: failed to save session")
            return
        }
        do {
            try data.write(to: sessionURL)
            debugLog("SessionManager: saved session")
        } catch {
            debugLog("SessionManager: failed to save session: \(error)")
        }
    }

    /// Snapshot the currently-open windows as session entries, front-to-back so z-order is
    /// restored (the frontmost window is created last, ending up on top). Config-backed
    /// windows are stored as path references; ad-hoc windows as their full inline layout;
    /// empty default windows are skipped.
    private func currentEntries() -> [Entry] {
        let ordered = NSApp.orderedWindows.reversed().compactMap { window in
            WindowController.allControllers.first { $0.window === window }
        }
        return ordered.compactMap { controller in
            // Privacy windows are ephemeral by definition — never persist or restore them,
            // or we'd try to rehydrate a session whose in-memory store no longer exists.
            guard !controller.isPrivacy else { return nil }
            if let path = controller.configPath {
                return Entry(configPath: path, layout: nil)
            }
            guard !controller.isEmptyDefault else { return nil }
            return Entry(configPath: nil, layout: controller.currentWindowConfig())
        }
    }

    private func encodeSession(_ entries: [Entry]) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        return try? encoder.encode(SessionFile(windows: entries))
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

        let restored = openWindows(from: session)
        debugLog("SessionManager: restored \(restored) of \(session.windows.count) window(s)")
        if restored > 0 { NSApp.activate(ignoringOtherApps: true) }
        return restored > 0
    }

    /// Open every window a session file describes, front-to-back, without touching any
    /// window already open. Config-backed entries reopen from their project file (keeping
    /// live-reload); inline entries create an ad-hoc window. Returns how many opened.
    @discardableResult
    private func openWindows(from session: SessionFile) -> Int {
        var opened = 0
        for entry in session.windows {
            if let path = entry.configPath {
                if ConfigSyncManager.shared.restoreConfigWindow(path: path) { opened += 1 }
            } else if let layout = entry.layout {
                WindowManager.shared.createWindow(config: layout)
                opened += 1
            }
        }
        return opened
    }

    // MARK: - Manual export / import

    /// Save the current session (all open windows) to a JSON file the user picks.
    func exportSession() {
        guard let data = encodeSession(currentEntries()) else {
            debugLog("SessionManager: session export failed to encode")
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
                debugLog("SessionManager: exported session to \(url.path)")
            } catch {
                debugLog("SessionManager: session export failed: \(error)")
            }
        }
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: complete)
        } else {
            complete(panel.runModal())
        }
    }

    /// Open a session JSON file the user picks, adding its windows to the ones already
    /// open (nothing existing is closed).
    func importSession() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        let complete: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            guard let data = try? Data(contentsOf: url) else {
                debugLog("SessionManager: could not read session file at \(url.path)")
                return
            }
            guard let session = try? JSONDecoder().decode(SessionFile.self, from: data) else {
                debugLog("SessionManager: ignoring invalid session file at \(url.path)")
                return
            }
            let opened = self?.openWindows(from: session) ?? 0
            debugLog("SessionManager: imported \(opened) window(s) from \(url.path)")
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
        debugLog("SessionManager: termination — writing final session snapshot")
        flushTimer?.invalidate()
        flushTimer = nil
        saveNow()
        isTerminating = true
    }
}
