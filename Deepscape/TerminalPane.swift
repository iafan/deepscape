//
//  TerminalPane.swift
//  Deepscape
//
//  SwiftUI wrapper around a terminal surface. It renders the hosted terminal
//  (`TabContentContainerView`) and, for a manual command that hasn't started yet,
//  overlays a themed "click to run" card — mirroring how `StartPane` sits on top of a
//  pane in `PaneTreeView`. The card-vs-terminal decision and its runtime
//  state live here, so the terminal logic is self-contained and themes like every other
//  in-pane view (via `bgColor` / `fgColor`).
//

import SwiftUI

struct TerminalPane: View {
    var store: TabViewStore
    var tab: Tab
    var projectDir: String?
    /// Resolved content theme, "light" or "dark".
    var style: String
    var isActive: Bool
    var bgColor: Color
    var fgColor: Color

    /// This pane only renders terminal surfaces (the dispatcher in `PaneTreeView` guarantees
    /// it), so read the terminal state directly rather than re-checking the kind.
    private var terminal: Surface.Terminal? { tab.surface?.terminal }

    /// A manual command (`command` set, `autorun` off) waits for a click; an interactive
    /// shell or an autorun command starts on its own and never shows the card.
    private var isManual: Bool {
        terminal?.command != nil && !(terminal?.autorun ?? false)
    }

    /// Mirrors whether the live terminal surface exists. Seeded from the container so a
    /// running terminal transferred into a new pane (via a split) stays running; kept in
    /// sync by the container's `onRunningChanged` callback.
    @State private var isRunning: Bool

    init(store: TabViewStore, tab: Tab, projectDir: String?, style: String,
         isActive: Bool, bgColor: Color, fgColor: Color) {
        self.store = store
        self.tab = tab
        self.projectDir = projectDir
        self.style = style
        self.isActive = isActive
        self.bgColor = bgColor
        self.fgColor = fgColor
        let seedContainer = store.terminalContainer(for: tab.surfaceID)
        let seed = seedContainer?.hasSurface ?? false
        _isRunning = State(initialValue: seed)
        // Diagnostic: spurious run card over a live terminal — log what a fresh seed read.
        debugLog("[DBG-TERM-SURFACE] TerminalPane: init seed sid=\(Self.sid(tab)) container=\(Self.oid(seedContainer)) hasSurface=\(seedContainer?.hasSurface.description ?? "nil") -> isRunning=\(seed)")
    }

    var body: some View {
        ZStack {
            TabContentContainerView(
                store: store,
                selectedTab: tab,
                projectDir: projectDir,
                style: style,
                isActive: isActive
            )
            if isManual && !isRunning {
                RunCard(
                    command: terminal?.command ?? "",
                    bgColor: bgColor,
                    fgColor: fgColor,
                    isActive: isActive,
                    onRun: run
                )
            }
        }
        .onAppear {
            debugLog("[DBG-TERM-SURFACE] TerminalPane: onAppear sid=\(Self.sid(tab)) isManual=\(isManual) isRunning=\(isRunning) cardShown=\(isManual && !isRunning) isActive=\(isActive)")
            syncWithContainer()
        }
        .onChange(of: tab.id) { _, _ in syncWithContainer() }
        // Diagnostic: log each card flip, and whether a live surface still exists then.
        .onChange(of: isManual && !isRunning) { _, shown in
            let live = store.terminalContainer(for: tab.surfaceID)?.hasSurface ?? false
            debugLog("[DBG-TERM-SURFACE] TerminalPane: card \(shown ? "SHOWN" : "hidden") sid=\(Self.sid(tab)) isRunning=\(isRunning) liveSurface=\(live) isActive=\(isActive)")
        }
        // Editing a tab's command/auto-run (Tab ▸ Edit…) mutates the surface but doesn't
        // always trigger the store's global sync (e.g. for a tab in a split pane), so
        // reconcile the live surface here: updateView relaunches it (or leaves it idle for
        // a manual command), and its onRunningChanged drives the card. Idempotent — a later
        // global sync sees no change and no-ops.
        .onChange(of: terminal?.command) { _, _ in
            store.updateView(for: tab, projectDir: projectDir)
        }
        .onChange(of: terminal?.autorun) { _, _ in
            store.updateView(for: tab, projectDir: projectDir)
        }
    }

    private func run() {
        store.startTerminal(for: tab.surfaceID)
        isRunning = store.terminalContainer(for: tab.surfaceID)?.hasSurface ?? true
        // Hand keyboard focus to the now-live terminal (focusView is a no-op while the
        // surface doesn't exist yet, so call it after starting).
        if isRunning { store.focusView(for: tab.surfaceID) }
    }

    /// Re-read the live run state and (re)install the running-changed hook. Deferred so the
    /// container exists (`TabContentContainerView` creates it during the same update pass).
    private func syncWithContainer() {
        DispatchQueue.main.async {
            guard let container = store.terminalContainer(for: tab.surfaceID) else {
                debugLog("[DBG-TERM-SURFACE] TerminalPane: sync sid=\(Self.sid(tab)) container=nil (isRunning unchanged=\(isRunning))")
                return
            }
            let was = isRunning
            isRunning = container.hasSurface
            debugLog("[DBG-TERM-SURFACE] TerminalPane: sync sid=\(Self.sid(tab)) container=\(Self.oid(container)) hasSurface=\(container.hasSurface) isRunning \(was)->\(isRunning)")
            container.onRunningChanged = { running in
                debugLog("[DBG-TERM-SURFACE] TerminalPane: onRunningChanged sid=\(Self.sid(tab)) container=\(Self.oid(container)) running=\(running)")
                isRunning = running
            }
        }
    }

    /// Short surface-id tag for log correlation (4-char prefix, as used elsewhere).
    private static func sid(_ tab: Tab) -> String {
        tab.surfaceID?.uuidString.prefix(4).description ?? "----"
    }

    /// Short identity for a container instance, so logs reveal a container swap.
    private static func oid(_ container: TerminalContainer?) -> String {
        guard let container else { return "nil" }
        return String(UInt(bitPattern: ObjectIdentifier(container).hashValue) & 0xffff, radix: 16)
    }
}

/// The "click to run" card for a manual terminal command: a monospaced `$ <command>` line
/// (using the theme's terminal typography) with an "Enter" accelerator badge to its right,
/// styled like the B/T badges on the new-tab chooser. The whole line is one click target,
/// and — like the chooser — the card takes keyboard focus so pressing Enter also runs it.
struct RunCard: View {
    var command: String
    var bgColor: Color
    var fgColor: Color
    /// Whether this card's pane is the window's active pane — drives focus so Enter runs
    /// the command after the pane is (re)activated by a click, not only on first appearance.
    var isActive: Bool
    var onRun: () -> Void

    var body: some View {
        LaunchCard(bgColor: bgColor, isActive: isActive, onActivate: onRun) {
            HStack(spacing: 14) {
                Text("$ \(command)")
                    .font(ThemeFont.terminal())
                    .foregroundStyle(fgColor)
                    .lineLimit(1)
                    .truncationMode(.middle)
                EnterBadge(fgColor: fgColor)
            }
            .padding(.horizontal, 40)
            .padding(.vertical, 8)
        }
    }
}

#Preview("Run card") {
    RunCard(command: "npm run dev", bgColor: Color(white: 0.1), fgColor: .white,
            isActive: true, onRun: {})
        .preferredColorScheme(.dark)
}
