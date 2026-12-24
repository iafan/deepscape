//
//  URLBarView.swift
//  Deepscape
//
//  The in-content browser URL bar: back / forward / reload (stop while loading) buttons plus an
//  address field and a load-progress line, shown above a browser tab's web view when toggled on
//  from the tab menu.
//
//  Split in two, per the usual dumb/business split:
//  - `URLBarView` is presentational: it takes every color and piece of state it draws
//    and reports user intent back through closures. The address field's editing state
//    lives in an `AddressFieldModel` it is handed, which outlives the view.
//  - `BrowserURLBar` is the wrapper that binds it to a live web view: it observes the
//    surface's `WKWebView` for URL / back / forward changes and drives navigation.
//

import Combine
import SwiftUI
import WebKit

/// Presentational URL bar. All colors and navigation state are passed in; user actions
/// are reported through the callbacks. On a fresh, URL-less tab this is the only chrome
/// shown (the address field, focused for typing) — there is no separate chooser pane.
struct URLBarView: View {
    /// The address field's editing state, kept on the tab's surface so an edit in progress —
    /// text, caret, suggestions and their highlight, focus — outlives this view, which is
    /// rebuilt whenever its tab is shown again.
    @ObservedObject var field: AddressFieldModel
    var canGoBack: Bool
    var canGoForward: Bool
    /// Whether there's a page or a load to reload; false disables the reload button (e.g. on
    /// the start pane, before any URL has loaded).
    var canReload: Bool
    /// While a load is in flight the reload button becomes Stop and the progress line shows.
    var isLoading: Bool = false
    /// The load's estimated progress, 0...1.
    var progress: Double = 0
    /// The resolved theme for this bar's context (already honors window / tab overrides).
    /// All colors below are read from it, so the bar never picks a scheme of its own.
    var theme: ThemeContext
    /// Whether the tab has an initial (seed) URL to go home to; hides the Home button when false.
    var canGoHome: Bool
    /// Whether the Home button is enabled — false when the page is already at the initial URL.
    var homeEnabled: Bool
    /// Whether this bar's pane is the active pane of the key window — the only place the field
    /// may take keyboard focus on its own.
    var isActive: Bool
    /// The tab has no page and no address yet: the field is where the first one is typed, and
    /// the only thing in the tab that takes focus, so it claims focus while `isActive`.
    var isBlank: Bool
    /// Bumped to move keyboard focus into the address field from outside (Tab leaving the page
    /// below the bar). Only changes are acted on.
    var focusRequest: Int = 0
    var onBack: () -> Void
    var onForward: () -> Void
    var onReload: () -> Void
    var onStop: () -> Void = {}
    var onHome: () -> Void
    /// Navigate to the submitted address. Returns whether it was accepted: the field gives up
    /// focus only on success, so input that goes nowhere stays in the field to be corrected
    /// instead of leaving keyboard focus on nothing.
    var onSubmit: (String) -> Bool
    /// Forget a history entry (forward-delete on a highlighted suggestion). No-op by default
    /// so contexts without history wiring can omit it.
    var onDeleteSuggestion: (URLHistoryEntry) -> Void = { _ in }
    /// Tab (`true`) or Shift-Tab (`false`) in the address field. Returns whether it was
    /// consumed; when not, the key falls through to the window's key-view loop.
    var onTab: (_ forward: Bool) -> Bool = { _ in false }
    /// The address field took keyboard focus.
    var onFocus: () -> Void = {}

    @FocusState private var isFocused: Bool
    /// This view's identity, so the model can tell this bar's focus loss from its teardown
    /// (see `AddressFieldModel.focusLost`).
    @State private var barID = UUID()
    /// Bumped to re-select the whole field while it stays focused (see `SelectAllOnFocus`).
    @State private var selectAllRequest = 0
    /// The character AppKit reports for Shift-Tab (NSBackTabCharacter).
    private static let backtab = KeyEquivalent("\u{19}")
    /// Modifiers that turn ↑/↓ into caret movement / selection. Arrow keys also carry
    /// `.numericPad` and `.function`, so "no modifiers" can't be tested with `isEmpty`.
    private static let caretModifiers: EventModifiers = [.shift, .option, .command, .control]

    var body: some View {
        ObstructionReader { insets in
            barContent(leadingInset: insets.leading)
        }
        .onAppear { field.barAppeared(barID) }
        .onDisappear { field.barDisappeared(barID) }
    }

    /// Whether the popup should currently be visible.
    private var showSuggestions: Bool { isFocused && !field.suggestions.isEmpty }

    /// The field's text. Only the user's typing writes through it — the model's own changes
    /// (a previewed suggestion, Esc, navigation) are read back, not reported as edits.
    private var textBinding: Binding<String> {
        Binding(get: { field.text }, set: { field.userEdited($0) })
    }

    /// Return, or a click on a suggestion: the field gives up focus once the address is accepted.
    private func commit() {
        if field.commit(submit: onSubmit) { isFocused = false }
    }

    private func choose(_ entry: URLHistoryEntry) {
        if field.choose(entry, submit: onSubmit) { isFocused = false }
    }

    /// Esc: the model steps out of the list or discards the edit; a discarded edit leaves the
    /// page's address highlighted, ready to be overtyped. The field keeps focus.
    private func handleEscape() {
        if field.escape() { selectAllRequest += 1 }
    }

    /// The bar itself. `leadingInset` clears the traffic lights when this bar sits at the
    /// top-left of the window (zero otherwise).
    private func barContent(leadingInset: CGFloat) -> some View {
        HStack(spacing: 6) {
            if canGoHome {
                navButton("house", enabled: homeEnabled, action: onHome)
            }
            navButton("chevron.left", enabled: canGoBack, action: onBack)
            navButton("chevron.right", enabled: canGoForward, action: onForward)
            if isLoading {
                navButton("xmark", enabled: true, action: onStop)
            } else {
                navButton("arrow.clockwise", enabled: canReload, action: onReload)
            }

            TextField("Search or enter URL", text: textBinding)
                .textFieldStyle(.plain)
                .singleLineInput(textBinding, keeping: .firstLine)
                .font(.system(size: 13, weight: .light))
                .foregroundStyle(theme.fg.opacity(0.8))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(theme.fg.opacity(0.06))
                )
                // Carve the field out of the window-drag band only while it's focused (matching
                // its rounded pill): the first click still reaches it through the strip's
                // click-through to focus it, and once focused, text selection / cursor placement
                // interact natively instead of being read as a window drag.
                .titleBarInteractive(cornerRadius: 8, active: isFocused)
                .focused($isFocused)
                // Claim focus in the active pane on a blank tab, or when the field held focus as
                // its bar was torn down (more robust than onAppear in the mixed SwiftUI/AppKit
                // host). Disabled otherwise so toggling the bar on a loaded page doesn't steal
                // focus from the web view.
                .background(FocusGrabber(isFocused: $isFocused,
                                         isEnabled: isActive && (isBlank || field.wantsFocus)))
                // Highlight the whole address on focus so it can be overtyped in one go — or, on
                // a bar rebuilt over an edit, put back where the user left the caret.
                .background(SelectAllOnFocus(isFocused: isFocused, selectAllRequest: selectAllRequest,
                                             restoredSelection: field.editedText == nil ? nil : field.selection,
                                             onSelectionChange: { field.selection = $0 }))
                // Anchor for the predictive-lookup popup. It floats in a borderless child
                // panel (not a SwiftUI overlay) so it renders above the WKWebView below the
                // bar, positioned under this field.
                .background(
                    SuggestionsAnchor(
                        entries: field.suggestions,
                        selectedIndex: field.selectedIndex,
                        isVisible: showSuggestions,
                        fg: theme.fg,
                        bg: theme.bg,
                        onHover: { field.selectedIndex = $0 },
                        onSelect: { choose($0) },
                        // A click in the text places the caret or starts a selection, so it
                        // closes the popup like the caret keys (see the ← / → handler).
                        onFieldMouseDown: { field.dismissSuggestions() }
                    )
                )
                // Focusing alone doesn't open the popup — only editing does — so clicking into a
                // bar that already holds a URL just selects it, without a redundant self-match
                // dropdown. Losing focus dismisses it (see `AddressFieldModel.focusLost`).
                .onChange(of: isFocused) { _, focused in
                    if focused {
                        field.focusGained()
                        onFocus()
                    } else {
                        field.focusLost(by: barID)
                    }
                }
                .onChange(of: focusRequest) { _, _ in isFocused = true }
                // Keyboard-drive the popup: plain ↑/↓ move the highlight, previewing its URL in
                // the field. Esc steps out of the list, or else reverts the field to the current
                // URL (closing the popup). Return is handled by onSubmit → commit().
                .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                    guard showSuggestions else { return .ignored }
                    // A modified ↑/↓ (Shift to select, ⌘/⌥ to jump) is caret movement within the
                    // text, which the popup would otherwise swallow.
                    guard press.modifiers.isDisjoint(with: Self.caretModifiers) else {
                        field.dismissSuggestions(); return .ignored
                    }
                    field.moveSelection(press.key == .upArrow ? -1 : 1); return .handled
                }
                // Moving the caret means the user is working on the text itself: close the popup
                // and let the key move the caret as usual. Once closed, plain ↑/↓ also fall
                // through, jumping to the start / end of the text.
                .onKeyPress(keys: [.leftArrow, .rightArrow, .home, .end]) { _ in
                    if showSuggestions { field.dismissSuggestions() }
                    return .ignored
                }
                .onKeyPress(.escape) {
                    handleEscape(); return .handled
                }
                // Shift-Tab can arrive as the backtab character rather than Tab + Shift.
                .onKeyPress(keys: [.tab, Self.backtab]) { press in
                    let backward = press.key == Self.backtab || press.modifiers.contains(.shift)
                    return onTab(!backward) ? .handled : .ignored
                }
                // Forward-delete (fn+Delete) on an arrowed-to suggestion forgets that history
                // entry. Only intercepted while there is one — otherwise it edits text.
                .onKeyPress(.deleteForward) {
                    guard showSuggestions, field.keyboardSelection != nil else { return .ignored }
                    field.deleteSelectedSuggestion(forget: onDeleteSuggestion); return .handled
                }
                .onSubmit { commit() }
        }
        .padding(.leading, 6 + leadingInset)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .background(theme.bg)
        .overlay(alignment: .bottomLeading) { progressLine }
        // Match system-adaptive colors we don't set explicitly (most visibly the
        // TextField placeholder) to the resolved theme, not the window's OS appearance.
        .themed(theme)
    }

    /// A hairline along the bar's bottom edge, filled to the load's progress. WebKit reports a
    /// small head start as soon as a load begins, so a load stalled before any response still
    /// shows as a short, unmoving line rather than nothing.
    private var progressLine: some View {
        GeometryReader { geo in
            Rectangle()
                .fill(theme.color("colors.selectionBg"))
                .frame(width: geo.size.width * max(0, min(1, progress)), height: 2)
                .frame(maxHeight: .infinity, alignment: .bottom)
                .animation(.easeOut(duration: 0.2), value: progress)
        }
        .frame(height: 2)
        .opacity(isLoading ? 1 : 0)
        .animation(.easeOut(duration: 0.25), value: isLoading)
        .allowsHitTesting(false)
    }

    private func navButton(_ systemName: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(theme.fg.opacity(enabled ? 0.7 : 0.25))
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}

/// Hosts the predictive-lookup popup in a borderless child panel anchored under the URL
/// field. A SwiftUI overlay wouldn't do: the popup must float above the `WKWebView` that
/// sits below the bar, which an earlier-sibling overlay renders behind. This representable
/// is an invisible view filling the field's background — it measures the field's on-screen
/// frame and drives a child `NSPanel` (positioned, sized, shown/hidden) hosting the dumb
/// `URLSuggestionsView`.
private struct SuggestionsAnchor: NSViewRepresentable {
    var entries: [URLHistoryEntry]
    var selectedIndex: Int?
    var isVisible: Bool
    var fg: Color
    var bg: Color
    var onHover: (Int) -> Void
    var onSelect: (URLHistoryEntry) -> Void
    /// A mouse-down landed on the field while the popup is showing.
    var onFieldMouseDown: () -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.anchor = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        let c = context.coordinator
        c.entries = entries
        c.selectedIndex = selectedIndex
        c.fg = fg
        c.bg = bg
        c.onHover = onHover
        c.onSelect = onSelect
        c.onFieldMouseDown = onFieldMouseDown
        // Defer so the field has a settled frame (and window) this render pass.
        DispatchQueue.main.async { c.sync(visible: isVisible) }
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.teardown()
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    /// Owns the child panel and its SwiftUI host, and keeps both in step with the anchor.
    final class Coordinator {
        weak var anchor: NSView?
        var entries: [URLHistoryEntry] = []
        var selectedIndex: Int?
        var fg: Color = .primary
        var bg: Color = .white
        var onHover: (Int) -> Void = { _ in }
        var onSelect: (URLHistoryEntry) -> Void = { _ in }
        var onFieldMouseDown: () -> Void = {}

        private var panel: NSPanel?
        private var host: NSHostingController<URLSuggestionsView>?
        /// Watches for mouse-downs on the field while the panel is shown. A local monitor only
        /// observes the click, leaving caret placement and drag selection to the field editor.
        private var mouseMonitor: Any?

        /// Show + position the panel (rebuilding its content), or hide it.
        func sync(visible: Bool) {
            guard visible, !entries.isEmpty, let anchor, let window = anchor.window else {
                hide()
                return
            }
            let host = ensurePanel(parent: window)
            host.rootView = suggestionsView()

            // Field frame → screen coords, so the panel drops directly under the field and
            // matches its width.
            let inWindow = anchor.convert(anchor.bounds, to: nil)
            let onScreen = window.convertToScreen(inWindow)
            let width = onScreen.width
            let fittingHeight = host.view.fittingSize.height
            let gap: CGFloat = 4
            let origin = NSPoint(x: onScreen.minX, y: onScreen.minY - fittingHeight - gap)
            panel?.setFrame(NSRect(x: origin.x, y: origin.y, width: width, height: fittingHeight),
                            display: true)

            if panel?.parent == nil {
                window.addChildWindow(panel!, ordered: .above)
            }
            panel?.orderFront(nil)
            installMouseMonitor()
        }

        private func installMouseMonitor() {
            guard mouseMonitor == nil else { return }
            mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                // The anchor fills the field's background, so its bounds are the field's pill.
                if let self, let anchor = self.anchor, event.window === anchor.window,
                   anchor.bounds.contains(anchor.convert(event.locationInWindow, from: nil)) {
                    // Deferred so the click reaches the field editor before the state change.
                    DispatchQueue.main.async { self.onFieldMouseDown() }
                }
                return event
            }
        }

        private func removeMouseMonitor() {
            guard let mouseMonitor else { return }
            NSEvent.removeMonitor(mouseMonitor)
            self.mouseMonitor = nil
        }

        private func ensurePanel(parent: NSWindow) -> NSHostingController<URLSuggestionsView> {
            if let host { return host }
            let controller = NSHostingController(rootView: suggestionsView())
            controller.view.wantsLayer = true
            controller.view.layer?.backgroundColor = .clear

            // Borderless + nonactivating so it floats above web content without stealing key
            // focus from the URL field (the user keeps typing / arrowing).
            let panel = NSPanel(contentRect: .zero,
                                styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: true)
            panel.isFloatingPanel = true
            panel.hidesOnDeactivate = false
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false          // the SwiftUI view draws its own shadow
            panel.contentViewController = controller
            self.panel = panel
            self.host = controller
            return controller
        }

        private func suggestionsView() -> URLSuggestionsView {
            URLSuggestionsView(
                entries: entries,
                selectedIndex: selectedIndex,
                fg: fg,
                bg: bg,
                font: .system(size: 13, weight: .light),
                onHover: { [weak self] in self?.onHover($0) },
                onSelect: { [weak self] in self?.onSelect($0) }
            )
        }

        private func hide() {
            removeMouseMonitor()
            guard let panel else { return }
            panel.parent?.removeChildWindow(panel)
            panel.orderOut(nil)
        }

        func teardown() {
            hide()
            panel = nil
            host = nil
        }
    }
}

/// Wraps `URLBarView`, binding it to the browser surface's live `WKWebView`: it observes
/// URL / back / forward state and drives navigation. Resolves the surface's coordinator
/// from the store lazily, since the web view may be created a beat after this view first
/// appears (or only once the user leaves the start pane by navigating).
struct BrowserURLBar: View {
    let store: TabViewStore
    let surfaceID: UUID
    /// The tab's stored surface URL. Used only as a change signal: when it flips from nil
    /// to a real URL (the start pane submitting), the coordinator has just been created,
    /// so we re-attach to the freshly-made web view.
    let surfaceURL: URL?
    /// The tab's initial (seed) URL, if any. Enables the Home button, which loads it.
    let initialURL: URL?
    /// The resolved theme for the browser content this bar sits above.
    var theme: ThemeContext
    /// Whether this bar's pane is the window's active pane — the field may take focus on its
    /// own only there.
    var isActive: Bool
    /// Called when the user submits an address while the tab has no live web view yet (a
    /// fresh browser tab): resolves to a URL + default title and seeds the surface, which
    /// creates and loads the web view. In-place navigation is used once a web view exists.
    var onCreateSurface: (URL) -> Void

    @StateObject private var nav = BrowserNavState()

    /// The surface's address field state, created the first time the tab shows a bar. Kept on
    /// the surface, which outlives this bar: it is rebuilt each time the tab is shown again,
    /// or moves to another window.
    private var field: AddressFieldModel {
        SurfaceRegistry.shared.update(surfaceID) { entry in
            if let field = entry.addressField { return field }
            let field = AddressFieldModel(historyProvider: URLHistoryStore.shared)
            entry.addressField = field
            return field
        }
    }

    /// Home is enabled only when the tab has an initial URL and the page isn't already there.
    private var homeEnabled: Bool {
        guard let initialURL, let live = URL(string: nav.urlString) else { return false }
        return live != initialURL
    }

    var body: some View {
        URLBarView(
            field: field,
            canGoBack: nav.canGoBack,
            canGoForward: nav.canGoForward,
            canReload: nav.canReload,
            isLoading: nav.isLoading,
            progress: nav.progress,
            theme: theme,
            canGoHome: initialURL != nil,
            homeEnabled: homeEnabled,
            isActive: isActive,
            // A tab with no URL and no page is a fresh browser tab. A popup also has no stored
            // URL (WebKit drives its first load), but its page is live from the start, and must
            // keep focus.
            isBlank: surfaceURL == nil && !store.hasBrowserView(for: surfaceID),
            focusRequest: nav.addressFocusRequest,
            onBack: { nav.goBack() },
            onForward: { nav.goForward() },
            onReload: {
                // Option-click bypasses the cache (Reload from Origin), matching Safari; a plain
                // click is an ordinary reload. (Recycle is ⌘⌃R / the tab menu — Control-click on
                // the button is a secondary click, so it can't carry that here.)
                if NSApp.currentEvent?.modifierFlags.contains(.option) == true {
                    nav.reloadFromOrigin()
                } else {
                    nav.reload()
                }
            },
            onStop: { nav.stop() },
            onHome: { if let initialURL { nav.loadURL(initialURL) } },
            onSubmit: { submit($0) },
            onDeleteSuggestion: { URLHistoryStore.shared.removeEntry(url: $0.url) },
            onTab: { forward in
                guard AppSettings.shared.tabCyclesWithinTab.boolValue else { return false }
                // With no page yet (a fresh tab), the field is the whole cycle: Tab stays put.
                nav.enterPage(forward: forward)
                return true
            },
            // The field is SwiftUI chrome outside the tab's surface, so the window can't tell
            // which pane its focus belongs to — report it, so Tab arriving here from another
            // pane makes this pane active (see `WindowController.followFocus(intoSurface:)`).
            onFocus: {
                SurfaceRegistry.shared.hostController(forSurface: surfaceID)?
                    .followFocus(intoSurface: surfaceID)
            }
        )
        .onAppear { nav.attach(store: store, surfaceID: surfaceID, field: field) }
        .onDisappear { nav.detach() }
        .onChange(of: surfaceID) { _, _ in nav.attach(store: store, surfaceID: surfaceID, field: field) }
        .onChange(of: surfaceURL) { _, _ in nav.attach(store: store, surfaceID: surfaceID, field: field) }
    }

    /// Resolve the typed address and either navigate the live web view in place, or — for a
    /// fresh tab with no web view yet — seed the surface so one is created and loaded.
    /// Returns false when the text resolves to nothing to load.
    private func submit(_ text: String) -> Bool {
        guard let resolution = InputResolver.resolve(text) else {
            sessionLog("BrowserURLBar: no URL resolves from \"\(text)\" — keeping the address field focused")
            return false
        }
        if nav.hasWebView {
            nav.loadURL(resolution.url)
        } else {
            onCreateSurface(resolution.url)
        }
        nav.focusPage()
        return true
    }
}

/// Publishes the bits the URL bar draws, sourced from the surface's coordinator (the single
/// source of truth for the display URL and back/forward state). It refreshes on the
/// coordinator's URL/error changes and on the web view's back/forward-list KVO; the action
/// methods forward to the coordinator / web view.
final class BrowserNavState: ObservableObject {
    /// The page's address, for the Home button's state. The address field gets it through
    /// `AddressFieldModel.pageURLChanged`, which keeps it across bar rebuilds.
    @Published var urlString: String = ""
    @Published var canGoBack: Bool = false
    @Published var canGoForward: Bool = false
    @Published var canReload: Bool = false
    @Published var isLoading: Bool = false
    @Published var progress: Double = 0
    /// Bumped when Tab leaves the page for the address field. Feeds `URLBarView.focusRequest`.
    @Published var addressFocusRequest = 0

    private weak var coordinator: WebView.Coordinator?
    private weak var webView: WKWebView?
    private var observations: [NSKeyValueObservation] = []
    /// Bounded retry while the web view isn't ready yet (created a beat after we appear).
    private var retriesLeft = 0
    /// Set when an address is submitted before a web view exists (a fresh tab), so the page
    /// takes focus once its web view is bound (see `focusPage`).
    private var focusPageOnBind = false
    /// The address field told of the page's address. Only a bound refresh reports to it, so
    /// the empty address this state starts with in a rebuilt bar never reaches it.
    private weak var field: AddressFieldModel?

    /// (Re)attach to the surface's live web view. Called on appear and whenever the
    /// surface identity or its stored URL changes; a no-op once bound to the same view.
    /// `field` is kept from the previous attach when omitted (a recycle rebinding the bar).
    func attach(store: TabViewStore, surfaceID: UUID?, field: AddressFieldModel? = nil) {
        if let field { self.field = field }
        retriesLeft = 20
        tryAttach(store: store, surfaceID: surfaceID)
    }

    private func tryAttach(store: TabViewStore, surfaceID: UUID?) {
        guard let coordinator = store.coordinator(for: surfaceID),
              let webView = coordinator.wkWebView else {
            // The web view is created during the same render pass that shows this bar, so
            // it may not exist on first look; retry briefly. When the tab is still on the
            // start pane (no URL yet) there is no coordinator at all — the retries simply
            // lapse until a later re-attach (surfaceURL change) picks up the new web view.
            guard retriesLeft > 0 else { return }
            retriesLeft -= 1
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                self?.tryAttach(store: store, surfaceID: surfaceID)
            }
            return
        }
        retriesLeft = 0
        if self.coordinator !== coordinator { detach() }
        // Registered on every attach, including a re-shown bar still bound to the same view.
        coordinator.addressBar = self
        guard webView !== self.webView else { return }  // already bound to this view

        self.coordinator = coordinator
        self.webView = webView
        observations.forEach { $0.invalidate() }
        // All three published values come from the coordinator, which is the single source of
        // truth for where the tab is (or is trying to go) and whether Back is meaningful — see
        // displayURL / canNavigateBack. Seed from it now (clearing any stale text from a prior
        // binding), then refresh whenever the URL/error state or the web view's back/forward
        // list changes. Driving the address off displayURL (not a raw url KVO) is what keeps a
        // failing URL in place and restores the committed one when its error is dismissed.
        refresh()
        coordinator.onDisplayURLChanged = { [weak self] _ in self?.refresh() }
        if focusPageOnBind {
            focusPageOnBind = false
            focusPage()
        }
        observations = [
            webView.observe(\.canGoBack, options: [.new]) { [weak self] _, _ in self?.refresh() },
            webView.observe(\.canGoForward, options: [.new]) { [weak self] _, _ in self?.refresh() },
            webView.observe(\.isLoading, options: [.new]) { [weak self] _, _ in self?.refresh() },
            webView.observe(\.estimatedProgress, options: [.new]) { [weak self] _, _ in self?.refresh() },
        ]
    }

    /// Pull the current address and back/forward state from the coordinator into the published
    /// properties. Called on (re)bind and on every relevant change.
    private func refresh() {
        guard let coordinator else { return }
        let url = coordinator.displayURL?.absoluteString ?? ""
        urlString = url
        field?.pageURLChanged(url)
        canGoBack = coordinator.canNavigateBack
        canGoForward = coordinator.canNavigateForward
        canReload = coordinator.canReload
        isLoading = webView?.isLoading ?? false
        progress = webView?.estimatedProgress ?? 0
    }

    /// Unregister from the coordinator when the bar leaves the screen, so Tab off the page wraps
    /// within it instead of targeting a hidden field. Guarded by identity: a bar rebuilt for the
    /// same surface may attach before the old one disappears.
    func detach() {
        if coordinator?.addressBar === self { coordinator?.addressBar = nil }
    }

    func requestAddressFocus() { addressFocusRequest += 1 }

    /// Move keyboard focus into the page after an address is submitted, as Safari and Chrome do.
    /// The field resigns on submit; without this, focus lands on no view, so keys meant for the
    /// page — Esc to stop the load — go nowhere until the page is clicked. Deferred a turn so it
    /// lands after SwiftUI applies the field's resignation.
    func focusPage() {
        guard let webView else {
            focusPageOnBind = true
            return
        }
        DispatchQueue.main.async { [weak webView] in
            guard let webView, let window = webView.window else { return }
            window.makeFirstResponder(webView)
        }
    }

    /// Move focus from the address field into the page, at its first (`forward`) or last element.
    func enterPage(forward: Bool) { coordinator?.enterPage(forward: forward) }

    /// Whether a live web view is currently bound (so navigation can happen in place).
    var hasWebView: Bool { webView != nil }

    func goBack() { coordinator?.navigateBack() }
    func goForward() { coordinator?.navigateForward() }
    func reload() { coordinator?.reload() }
    func reloadFromOrigin() { coordinator?.reloadFromOrigin() }
    func stop() { coordinator?.stopLoading() }

    /// Load a known URL in place (e.g. the Home button's initial URL, or a resolved
    /// address) — no input resolution. Goes through `loadUserRequested` so it's treated as an
    /// explicit, user-initiated navigation and recorded in history when it commits.
    func loadURL(_ url: URL) {
        coordinator?.loadUserRequested(url)
    }

    deinit { observations.forEach { $0.invalidate() } }
}
