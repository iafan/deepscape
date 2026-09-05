//
//  TerminalPane.swift
//  Deepscape
//
//  SwiftUI wrapper around a terminal surface. It renders the hosted terminal
//  (`TabContentContainerView`) and, for a manual command that hasn't started yet,
//  overlays a themed "click to run" card — mirroring how `StartPane` / `BrowserStartPane`
//  sit on top of a pane in `PaneTreeView`. The card-vs-terminal decision and its runtime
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

    /// A manual command (`command` set, `autorun` off) waits for a click; an interactive
    /// shell or an autorun command starts on its own and never shows the card.
    private var isManual: Bool {
        tab.surface?.command != nil && !(tab.surface?.autorun ?? false)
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
        _isRunning = State(initialValue: store.terminalContainer(for: tab.surfaceID)?.hasSurface ?? false)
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
                    command: tab.surface?.command ?? "",
                    bgColor: bgColor,
                    fgColor: fgColor,
                    isActive: isActive,
                    onRun: run
                )
            }
        }
        .onAppear { syncWithContainer() }
        .onChange(of: tab.id) { _, _ in syncWithContainer() }
        // Editing a tab's command/auto-run (Tab ▸ Edit…) mutates the surface but doesn't
        // always trigger the store's global sync (e.g. for a tab in a split pane), so
        // reconcile the live surface here: updateView relaunches it (or leaves it idle for
        // a manual command), and its onRunningChanged drives the card. Idempotent — a later
        // global sync sees no change and no-ops.
        .onChange(of: tab.surface?.command) { _, _ in
            store.updateView(for: tab, projectDir: projectDir)
        }
        .onChange(of: tab.surface?.autorun) { _, _ in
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
            guard let container = store.terminalContainer(for: tab.surfaceID) else { return }
            isRunning = container.hasSurface
            container.onRunningChanged = { running in isRunning = running }
        }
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

    @FocusState private var isFocused: Bool

    var body: some View {
        PlaceholderPanel(bgColor: bgColor) {
            // The whole command + Enter accelerator is one click target that runs it.
            HStack(spacing: 14) {
                Text("$ \(command)")
                    .font(Self.terminalFont())
                    .foregroundStyle(fgColor)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("Enter")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(fgColor.opacity(0.4))
                    .padding(.horizontal, 6)
                    .frame(height: 18)
                    .background(
                        RoundedRectangle(cornerRadius: 4)
                            .fill(fgColor.opacity(0.06))
                    )
            }
            .padding(.horizontal, 40)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
            .onTapGesture { onRun() }
            .focusable()
            .focusEffectDisabled()
            .focused($isFocused)
            .onKeyPress(.return) { onRun(); return .handled }
            .background(FocusGrabber(isFocused: $isFocused, isEnabled: isActive))
            // Re-grab focus when this pane becomes active (mirrors TabTypeSelectorPane).
            .onChange(of: isActive) { _, active in
                if active { isFocused = true }
            }
            .onChange(of: isFocused) { _, focused in
                // A background pane's WKWebView can grab first responder shortly after a
                // session restore (when its page finishes loading), stealing focus from
                // this card even though our pane is the active one. Reclaim it while the
                // pane stays active, so Enter still runs the command. The webview only
                // auto-focuses once, so this settles rather than ping-pongs.
                if !focused && isActive {
                    DispatchQueue.main.async {
                        if isActive { isFocused = true }
                    }
                }
            }
        }
    }

    /// A SwiftUI font matching the terminal's own typography from the theme: the monospace
    /// family (`typography.fontMono`) at the terminal font size and weight
    /// (`typography.terminalFontSize` / `typography.terminalFontWeight`), so `$ <command>`
    /// reads at the same size as text in the running terminal. Falls back to the system
    /// monospaced font when the configured family is a generic / unavailable.
    private static func terminalFont() -> Font {
        let size = CGFloat(max(SettingsStore.shared.integer(forKey: "typography.terminalFontSize"), 8))
        let weight = fontWeight(SettingsStore.shared.string(forKey: "typography.terminalFontWeight"))
        let stack = SettingsStore.shared.string(forKey: "typography.fontMono")
        let first = stack
            .split(separator: ",").first
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " '\"")) } ?? ""
        let generics: Set<String> = ["", "monospace", "monospaced", "ui-monospace", "system-ui"]
        if generics.contains(first.lowercased()) {
            return .system(size: size, weight: weight, design: .monospaced)
        }
        return .custom(first, fixedSize: size).weight(weight)
    }

    /// Map a CSS numeric font-weight string ("100"…"900") to a SwiftUI `Font.Weight`.
    private static func fontWeight(_ value: String) -> Font.Weight {
        switch value {
        case "100": return .ultraLight
        case "200": return .thin
        case "300": return .light
        case "400": return .regular
        case "500": return .medium
        case "600": return .semibold
        case "700": return .bold
        case "800": return .heavy
        case "900": return .black
        default: return .regular
        }
    }
}

#Preview("Run card") {
    RunCard(command: "npm run dev", bgColor: Color(white: 0.1), fgColor: .white,
            isActive: true, onRun: {})
        .preferredColorScheme(.dark)
}
