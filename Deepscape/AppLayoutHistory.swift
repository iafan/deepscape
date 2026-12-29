//
//  AppLayoutHistory.swift
//  Deepscape
//
//  App-wide undo/redo of layout structure. A single stack spans every window, so a closed
//  window or a detached tab can be undone — not just edits within one window. Change
//  detection piggybacks on `SessionManager.didChange`, which already fires on every
//  structural edit and window open/close; commits are debounced so a multi-step edit
//  (a drag-drop, a detach) coalesces into one undo step.
//
//  Windows are matched across undo/redo by their stable `WindowController.windowID`: a
//  matched window is reconfigured in place, a missing one is recreated, and a window absent
//  from the target snapshot is closed. Surfaces are reused by id (revived from the close
//  grace window when possible), so undo restructures without navigating or reloading. See
//  LayoutHistory.swift for the snapshot model.
//

import AppKit
import Combine

final class AppLayoutHistory: ObservableObject {
    static let shared = AppLayoutHistory()

    /// Whether undo/redo are currently available, mirrored from the stack so the Layout menu
    /// can disable its items at the ends of the history.
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false

    private var stack = LayoutHistoryStack<AppLayoutSnapshot>() {
        didSet { canUndo = stack.canUndo; canRedo = stack.canRedo }
    }
    /// The last committed app state and the fingerprints used to classify the next change.
    private var lastSnapshot: AppLayoutSnapshot?
    private var lastStructuralSignature: String?
    private var lastSoftKey: String?
    /// True while a snapshot is being installed, so the debounced observer doesn't record the
    /// restore itself as a new edit.
    private var isRestoring = false
    /// History records nothing until the app has settled after launch. Session restore builds
    /// its windows/trees asynchronously; recording during that would let undo walk back into
    /// the half-built launch state. Arming happens once activity quiesces (see `scheduleArm`).
    private var isArmed = false
    private var armWorkItem: DispatchWorkItem?
    private let armDelay: TimeInterval = 0.5
    private var observer: AnyCancellable?
    private var started = false

    private init() {}

    /// Begin observing app-wide layout changes. Called once after launch, when the initial
    /// windows exist. Idempotent.
    func start() {
        guard !started else { return }
        started = true
        // didChange fires *before* each mutation and can fire many times per runloop turn,
        // so debounce on the main runloop to sample the settled state once.
        observer = SessionManager.shared.didChange
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .sink { [weak self] in self?.commitIfNeeded() }
        reseedBaseline()
        scheduleArm()
    }

    /// Arm recording once launch activity has been quiet for `armDelay`. Each unarmed commit
    /// pushes this out, so a slow session restore still finishes before recording begins.
    private func scheduleArm() {
        armWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.reseedBaseline()   // capture the fully-settled launch state as the baseline
            self.isArmed = true
            sessionLog("AppLayoutHistory: armed")
        }
        armWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + armDelay, execute: item)
    }

    // MARK: - Change detection

    /// Record the pre-change app state when the structural signature moved — a tab move,
    /// split/close, rename, tab-type change (selector→browser), a new/closed tab, or a
    /// window opened/closed/detached. Selection, window position, and z-order changes only
    /// refresh the baseline (so restore reproduces them) without adding an undo step. While
    /// unarmed (launch settling) nothing is recorded; the baseline just tracks the state.
    private func commitIfNeeded() {
        guard !isRestoring else { return }
        guard isArmed else {
            reseedBaseline()
            scheduleArm()
            return
        }
        let signature = structuralSignature()
        let soft = softKey()
        let structuralChange = signature != lastStructuralSignature
        let softChange = soft != lastSoftKey
        guard structuralChange || softChange else { return }

        if structuralChange, let previous = lastSnapshot {
            stack.record(previous)
        }
        lastSnapshot = captureAppSnapshot()
        lastStructuralSignature = signature
        lastSoftKey = soft
    }

    private func reseedBaseline() {
        lastSnapshot = captureAppSnapshot()
        lastStructuralSignature = structuralSignature()
        lastSoftKey = softKey()
    }

    // MARK: - Undo / redo

    func undo() {
        guard let target = stack.undo(current: captureAppSnapshot()) else { return }
        applyAppSnapshot(target)
        sessionLog("AppLayoutHistory: undo (\(target.windows.count) window(s))")
    }

    func redo() {
        guard let target = stack.redo(current: captureAppSnapshot()) else { return }
        applyAppSnapshot(target)
        sessionLog("AppLayoutHistory: redo (\(target.windows.count) window(s))")
    }

    // MARK: - Capture

    private func captureAppSnapshot() -> AppLayoutSnapshot {
        let controllers = persistableControllers()
        let windows = controllers.map { $0.captureWindowSnapshot() }
        let keyID = controllers.first { $0.window === NSApp.keyWindow }?.windowID
        return AppLayoutSnapshot(windows: windows, keyWindowID: keyID)
    }

    /// The live windows that participate in history: every WindowController with an open
    /// window, front-to-back (NSApp order), so z-order and the key window round-trip. AppKit can
    /// still list a window that has just closed; captured in a snapshot, it would reopen when a
    /// later change is undone, so only the windows `WindowManager` holds count.
    private func persistableControllers() -> [WindowController] {
        let open = WindowManager.shared.windows
        return WindowController.frontToBack.filter { controller in open.contains { $0 === controller.window } }
    }

    /// Order-independent (sorted by windowID) fingerprint of the window set and each window's
    /// tree. Window open/close changes the set; a structural edit changes a tree. Excludes
    /// z-order so merely refocusing a window isn't a structural edit.
    private func structuralSignature() -> String {
        persistableControllers()
            .sorted { $0.windowID.uuidString < $1.windowID.uuidString }
            .map { "\($0.windowID.uuidString)#\(WindowLayoutSnapshot.treeSignature(of: $0.rootPane))" }
            .joined(separator: "|")
    }

    /// The "soft" state undo restores but that isn't itself an undoable edit: per-window
    /// active pane + selected tabs + frame, auto-managed tab titles, front-to-back order, and
    /// the key window. The titles keep the baseline current as pages relabel their tabs (which
    /// `treeSignature` leaves out), so a tab restored by undo — its live page reused, with no
    /// title change to relabel it — comes back with its latest title.
    private func softKey() -> String {
        let controllers = persistableControllers()
        let per = controllers.map { controller -> String in
            let groups = controller.rootPane.allGroups
            let sels = groups
                .map { "\($0.id.uuidString):\($0.selectedTabID?.uuidString ?? "-")" }
                .joined(separator: ",")
            let autoTitles = groups
                .flatMap { $0.tabs.filter(\.autoTitle).map { "\($0.id.uuidString)=\($0.title)" } }
                .joined(separator: ",")
            let frame = controller.window.map { NSStringFromRect($0.frame) } ?? ""
            return "\(controller.windowID.uuidString)@\(controller.activeGroupID.uuidString);\(sels);\(autoTitles);\(frame)"
        }.joined(separator: "|")
        let keyID = controllers.first { $0.window === NSApp.keyWindow }?.windowID.uuidString ?? "-"
        return "\(per)!key=\(keyID)"
    }

    // MARK: - Restore

    /// Reconcile the live app to `snapshot`: reconfigure matched windows in place, recreate
    /// missing ones, and close windows the snapshot doesn't contain. Surfaces are reused by
    /// id, so views survive (and closed ones revive within their grace window).
    private func applyAppSnapshot(_ snapshot: AppLayoutSnapshot) {
        isRestoring = true
        defer { isRestoring = false }

        var live: [UUID: WindowController] = [:]
        for controller in persistableControllers() { live[controller.windowID] = controller }

        var keep = Set<UUID>()
        // Back-to-front so z-order ends up matching the snapshot (front window raised last).
        for wsnap in snapshot.windows.reversed() {
            keep.insert(wsnap.windowID)
            if let controller = live[wsnap.windowID], controller.window != nil {
                controller.installWindowSnapshot(wsnap, applyFrame: true)
                controller.window?.orderFront(nil)
            } else {
                WindowManager.shared.createWindowForRestore(wsnap)
            }
        }

        // Close windows absent from the snapshot (undoing a detach / new window).
        for controller in persistableControllers() where !keep.contains(controller.windowID) {
            controller.window?.close()
        }

        // Revive re-referenced surfaces and reap the abandoned branch's orphans.
        SurfaceRegistry.shared.gcUnreferenced()

        if let keyID = snapshot.keyWindowID,
           let controller = persistableControllers().first(where: { $0.windowID == keyID }) {
            controller.window?.makeKeyAndOrderFront(nil)
            controller.focusActivePaneSurface()
        }
        NSApp.activate(ignoringOtherApps: true)

        // The restored state is the fresh baseline — don't re-record it.
        lastSnapshot = snapshot
        lastStructuralSignature = structuralSignature()
        lastSoftKey = softKey()
    }
}
