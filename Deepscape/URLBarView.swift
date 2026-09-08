//
//  URLBarView.swift
//  Deepscape
//
//  The in-content browser URL bar: back / forward / reload buttons plus an address
//  field, shown above a browser tab's web view when toggled on from the tab menu.
//
//  Split in two, per the usual dumb/business split:
//  - `URLBarView` is presentational: it takes every color and piece of state it draws
//    and reports user intent back through closures. It owns only the transient text it
//    is being edited with, nothing about navigation.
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
    /// The page's current URL, shown in the field when it isn't being edited.
    var urlString: String
    var canGoBack: Bool
    var canGoForward: Bool
    /// Whether there's a loaded page to reload; false disables the reload button (e.g. on
    /// the start pane, before any URL has loaded).
    var canReload: Bool
    /// The resolved theme for this bar's context (already honors window / tab overrides).
    /// All colors below are read from it, so the bar never picks a scheme of its own.
    var theme: ThemeContext
    /// Whether the tab has an initial (seed) URL to go home to; hides the Home button when false.
    var canGoHome: Bool
    /// Whether the Home button is enabled — false when the page is already at the initial URL.
    var homeEnabled: Bool
    /// When true, the address field claims keyboard focus (a freshly opened browser tab
    /// with no URL yet — the field is where the user types the first address).
    var autofocus: Bool
    var onBack: () -> Void
    var onForward: () -> Void
    var onReload: () -> Void
    var onHome: () -> Void
    var onSubmit: (String) -> Void

    /// The text being edited. Kept in sync with `urlString` while the field is unfocused,
    /// so live navigation updates the address, but never clobbered mid-edit.
    @State private var editText: String = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        ObstructionReader { insets in
            barContent(leadingInset: insets.leading)
        }
        .onAppear { editText = urlString }
        // Follow live navigation, but never overwrite what the user is typing.
        .onChange(of: urlString) { _, newValue in
            if !isFocused { editText = newValue }
        }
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
            navButton("arrow.clockwise", enabled: canReload, action: onReload)

            TextField("Search or enter URL", text: $editText)
                .textFieldStyle(.plain)
                .lineLimit(1)
                .font(.system(size: 13, weight: .light))
                .foregroundStyle(theme.fg.opacity(0.8))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(theme.fg.opacity(0.06))
                )
                .focused($isFocused)
                // Reliably claim focus on a freshly opened, URL-less tab (more robust than
                // onAppear in the mixed SwiftUI/AppKit host). Disabled otherwise so toggling
                // the bar on a loaded page doesn't steal focus from the web view.
                .background(FocusGrabber(isFocused: $isFocused, isEnabled: autofocus))
                // Collapse a pasted multi-line value to its first non-empty line so a URL
                // wrapped in whitespace/newlines lands clean.
                .onChange(of: editText) { _, newValue in
                    guard newValue.contains(where: \.isNewline) else { return }
                    editText = newValue
                        .split(whereSeparator: \.isNewline)
                        .lazy
                        .map { $0.trimmingCharacters(in: .whitespaces) }
                        .first { !$0.isEmpty } ?? ""
                }
                .onSubmit {
                    let trimmed = editText.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    onSubmit(trimmed)
                    isFocused = false
                }
        }
        .padding(.leading, 6 + leadingInset)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .background(theme.bg)
        // Match system-adaptive colors we don't set explicitly (most visibly the
        // TextField placeholder) to the resolved theme, not the window's OS appearance.
        .themed(theme)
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

/// Wraps `URLBarView`, binding it to the browser surface's live `WKWebView`: it observes
/// URL / back / forward state and drives navigation. Resolves the surface's coordinator
/// from the store lazily, since the web view may be created a beat after this view first
/// appears (or only once the user leaves the start pane by navigating).
struct BrowserURLBar: View {
    let store: TabViewStore
    let surfaceID: UUID?
    /// The tab's stored surface URL. Used only as a change signal: when it flips from nil
    /// to a real URL (the start pane submitting), the coordinator has just been created,
    /// so we re-attach to the freshly-made web view.
    let surfaceURL: URL?
    /// The tab's initial (seed) URL, if any. Enables the Home button, which loads it.
    let initialURL: URL?
    /// The resolved theme for the browser content this bar sits above.
    var theme: ThemeContext
    /// Whether this bar's pane is the window's active pane — drives auto-focus of the field
    /// on a fresh, URL-less tab.
    var isActive: Bool
    /// Called when the user submits an address while the tab has no live web view yet (a
    /// fresh browser tab): resolves to a URL + default title and seeds the surface, which
    /// creates and loads the web view. In-place navigation is used once a web view exists.
    var onCreateSurface: (URL, String) -> Void

    @StateObject private var nav = BrowserNavState()

    /// Home is enabled only when the tab has an initial URL and the page isn't already there.
    private var homeEnabled: Bool {
        guard let initialURL, let live = URL(string: nav.urlString) else { return false }
        return live != initialURL
    }

    var body: some View {
        URLBarView(
            urlString: nav.urlString,
            canGoBack: nav.canGoBack,
            canGoForward: nav.canGoForward,
            canReload: !nav.urlString.isEmpty,
            theme: theme,
            canGoHome: initialURL != nil,
            homeEnabled: homeEnabled,
            // A tab with no URL yet is a fresh browser tab: focus the field for typing.
            autofocus: isActive && surfaceURL == nil,
            onBack: { nav.goBack() },
            onForward: { nav.goForward() },
            onReload: { nav.reload() },
            onHome: { if let initialURL { nav.loadURL(initialURL) } },
            onSubmit: { submit($0) }
        )
        .onAppear { nav.attach(store: store, surfaceID: surfaceID) }
        .onChange(of: surfaceID) { _, _ in nav.attach(store: store, surfaceID: surfaceID) }
        .onChange(of: surfaceURL) { _, _ in nav.attach(store: store, surfaceID: surfaceID) }
    }

    /// Resolve the typed address and either navigate the live web view in place, or — for a
    /// fresh tab with no web view yet — seed the surface so one is created and loaded.
    private func submit(_ text: String) {
        guard let resolution = InputResolver.resolve(text) else { return }
        if nav.hasWebView {
            nav.loadURL(resolution.url)
        } else {
            onCreateSurface(resolution.url, resolution.defaultTitle)
        }
    }
}

/// Observes a browser surface's `WKWebView` and publishes the bits the URL bar draws.
/// KVO on the web view keeps `urlString` / `canGoBack` / `canGoForward` current; the
/// action methods forward to the web view / coordinator.
final class BrowserNavState: ObservableObject {
    @Published var urlString: String = ""
    @Published var canGoBack: Bool = false
    @Published var canGoForward: Bool = false

    private weak var coordinator: WebView.Coordinator?
    private weak var webView: WKWebView?
    private var observations: [NSKeyValueObservation] = []
    /// Bounded retry while the web view isn't ready yet (created a beat after we appear).
    private var retriesLeft = 0

    /// (Re)attach to the surface's live web view. Called on appear and whenever the
    /// surface identity or its stored URL changes; a no-op once bound to the same view.
    func attach(store: TabViewStore, surfaceID: UUID?) {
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
        guard webView !== self.webView else { return }  // already bound to this view

        self.coordinator = coordinator
        self.webView = webView
        observations.forEach { $0.invalidate() }
        observations = [
            webView.observe(\.url, options: [.initial, .new]) { [weak self] wv, _ in
                self?.urlString = wv.url?.absoluteString ?? ""
            },
            webView.observe(\.canGoBack, options: [.initial, .new]) { [weak self] wv, _ in
                self?.canGoBack = wv.canGoBack
            },
            webView.observe(\.canGoForward, options: [.initial, .new]) { [weak self] wv, _ in
                self?.canGoForward = wv.canGoForward
            },
        ]
    }

    /// Whether a live web view is currently bound (so navigation can happen in place).
    var hasWebView: Bool { webView != nil }

    func goBack() { webView?.goBack() }
    func goForward() { webView?.goForward() }
    func reload() { coordinator?.reload() }

    /// Load a known URL in place (e.g. the Home button's initial URL, or a resolved
    /// address) — no input resolution.
    func loadURL(_ url: URL) {
        guard let webView else { return }
        coordinator?.currentURL = url
        WebView.load(url, in: webView)
    }

    deinit { observations.forEach { $0.invalidate() } }
}
