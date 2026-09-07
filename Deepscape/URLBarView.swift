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
/// are reported through the callbacks. Styling mirrors `BrowserStartPane` (the "Where do
/// we go today?" pane) so the address field reads the same in both places.
struct URLBarView: View {
    /// The page's current URL, shown in the field when it isn't being edited.
    var urlString: String
    var canGoBack: Bool
    var canGoForward: Bool
    /// Whether there's a loaded page to reload; false disables the reload button (e.g. on
    /// the start pane, before any URL has loaded).
    var canReload: Bool
    var bgColor: Color
    var fgColor: Color
    /// Whether the tab has an initial (seed) URL to go home to; hides the Home button when false.
    var canGoHome: Bool
    /// Whether the Home button is enabled — false when the page is already at the initial URL.
    var homeEnabled: Bool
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
                .foregroundStyle(fgColor.opacity(0.8))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(fgColor.opacity(0.06))
                )
                .focused($isFocused)
                // Collapse a pasted multi-line value to its first non-empty line, matching
                // BrowserStartPane so a URL wrapped in whitespace/newlines lands clean.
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
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(bgColor)
        .onAppear { editText = urlString }
        // Follow live navigation, but never overwrite what the user is typing.
        .onChange(of: urlString) { _, newValue in
            if !isFocused { editText = newValue }
        }
    }

    private func navButton(_ systemName: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(fgColor.opacity(enabled ? 0.7 : 0.25))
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
    var bgColor: Color
    var fgColor: Color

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
            bgColor: bgColor,
            fgColor: fgColor,
            canGoHome: initialURL != nil,
            homeEnabled: homeEnabled,
            onBack: { nav.goBack() },
            onForward: { nav.goForward() },
            onReload: { nav.reload() },
            onHome: { if let initialURL { nav.loadURL(initialURL) } },
            onSubmit: { nav.load($0) }
        )
        .onAppear { nav.attach(store: store, surfaceID: surfaceID) }
        .onChange(of: surfaceID) { _, _ in nav.attach(store: store, surfaceID: surfaceID) }
        .onChange(of: surfaceURL) { _, _ in nav.attach(store: store, surfaceID: surfaceID) }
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

    func goBack() { webView?.goBack() }
    func goForward() { webView?.goForward() }
    func reload() { coordinator?.reload() }

    /// Resolve the typed text (URL or search) and load it in place.
    func load(_ text: String) {
        guard let resolution = InputResolver.resolve(text), let webView else { return }
        coordinator?.currentURL = resolution.url
        WebView.load(resolution.url, in: webView)
    }

    /// Load a known URL in place (e.g. the Home button's initial URL) — no input resolution.
    func loadURL(_ url: URL) {
        guard let webView else { return }
        coordinator?.currentURL = url
        WebView.load(url, in: webView)
    }

    deinit { observations.forEach { $0.invalidate() } }
}
