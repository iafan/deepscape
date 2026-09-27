//
//  BrowserPane.swift
//  Deepscape
//
//  Gate around a browser tab's content that mirrors how TerminalPane defers a manual
//  command. When the surface has a URL but `autoOpen` is off, the web view isn't created
//  yet — instead a "click to open" card shows the URL with an "Enter" badge, and the real
//  content (URL bar + WKWebView) is only inserted into the view tree once the user opens
//  it. Auto-open tabs (the default) and URL-less tabs (which show the address chooser)
//  render their content immediately.
//

import SwiftUI

struct BrowserPane<Content: View>: View {
    var store: TabViewStore
    var surfaceID: UUID?
    /// The user's seed URL. Auto-open applies *only* when this is set — a tab with just a
    /// live location (`currentUrl`, e.g. a link opened in a new tab) always opens now.
    var initialUrl: URL?
    /// The URL the tab would actually load (live location or seed); shown on the open card.
    var browserURL: URL?
    /// Whether a seeded tab loads its URL immediately. False defers to the open card.
    var autoOpen: Bool
    /// Runtime-only override forcing the tab to start opened even when `autoOpen` is off —
    /// set when duplicating a currently-loaded tab, so the copy loads too.
    var startOpened: Bool
    /// Why the tab is suspended, if it is — forces the open card (regardless of `autoOpen` or
    /// prior open state), captioned with the reason, until the user wakes it and `onWake` fires.
    var suspension: TabSuspension?
    /// Called when the user opens the card for a *suspended* tab, to clear the suspension so
    /// the web view is rebuilt (and its session state restored).
    var onWake: () -> Void
    var bgColor: Color
    var fgColor: Color
    /// Theme font for the URL text on the open card (resolved at the call site).
    var urlFont: Font
    var isActive: Bool
    @ViewBuilder var content: () -> Content

    /// Whether the web view content should be shown. Seeded true when there's nothing to
    /// defer (auto-open, or no seed so nothing to gate) or the web view already exists (an
    /// opened tab re-rendered after a tab switch, mirroring TerminalPane's seeding from the
    /// live container). Flipped by the card on open.
    @State private var didOpen: Bool

    init(store: TabViewStore, surfaceID: UUID?, initialUrl: URL?, browserURL: URL?,
         autoOpen: Bool, startOpened: Bool = false, suspension: TabSuspension?, onWake: @escaping () -> Void,
         bgColor: Color, fgColor: Color, urlFont: Font, isActive: Bool,
         @ViewBuilder content: @escaping () -> Content) {
        self.store = store
        self.surfaceID = surfaceID
        self.initialUrl = initialUrl
        self.browserURL = browserURL
        self.autoOpen = autoOpen
        self.startOpened = startOpened
        self.suspension = suspension
        self.onWake = onWake
        self.bgColor = bgColor
        self.fgColor = fgColor
        self.urlFont = urlFont
        self.isActive = isActive
        self.content = content
        _didOpen = State(initialValue: autoOpen || startOpened || initialUrl == nil
                         || store.hasBrowserView(for: surfaceID))
    }

    /// Show the open card for a suspended tab (always), or a seeded, non-auto-open tab that
    /// hasn't opened yet.
    private var showCard: Bool {
        suspension != nil || (initialUrl != nil && !autoOpen && !didOpen)
    }

    var body: some View {
        ZStack {
            if showCard, let url = browserURL ?? initialUrl {
                BrowserOpenCard(url: url, note: suspension?.note, font: urlFont, bgColor: bgColor,
                                fgColor: fgColor, isActive: isActive, onOpen: open)
            } else {
                content()
            }
        }
    }

    private func open() {
        // Waking a suspended tab: clear the suspension so the web view rebuilds (and its
        // session state is restored). Harmless for a normal deferred-open card.
        if suspension != nil { onWake() }
        didOpen = true
        // Hand focus to the web view once SwiftUI has inserted it (focusView is a no-op
        // until the view exists, so defer past this render pass).
        DispatchQueue.main.async { store.focusView(for: surfaceID) }
    }
}

/// The "click to open" card for a deferred or suspended browser tab: the URL to be opened,
/// the reason it's suspended (if any), and an "Enter" accelerator badge. Mirrors the
/// terminal's RunCard; the whole card is one click target and Enter opens it while the pane is
/// active.
struct BrowserOpenCard: View {
    var url: URL
    /// Why the tab is suspended (`TabSuspension.note`); nil for a plain deferred open.
    var note: String?
    /// Theme font for the URL text (passed in — this view reads no settings itself).
    var font: Font
    var bgColor: Color
    var fgColor: Color
    var isActive: Bool
    var onOpen: () -> Void

    var body: some View {
        OpenCard(text: displayURL, note: note, font: font, bgColor: bgColor, fgColor: fgColor,
                 isActive: isActive, onOpen: onOpen)
    }

    /// Inline `data:` URIs have no meaningful address to show, so label them generically;
    /// everything else shows its full URL (truncated in the middle when long).
    private var displayURL: String {
        url.scheme == "data" ? "Inline content" : url.absoluteString
    }
}

#Preview("Open card") {
    BrowserOpenCard(url: URL(string: "https://example.com/dashboard")!,
                    font: .system(size: 13), bgColor: Color(white: 0.1), fgColor: .white,
                    isActive: true, onOpen: {})
        .preferredColorScheme(.dark)
}

#Preview("Suspended card") {
    BrowserOpenCard(url: URL(string: "https://example.com/dashboard")!,
                    note: TabSuspension.overLimit(footprintMB: 5530, limitMB: 5120).note,
                    font: .system(size: 13), bgColor: Color(white: 0.1), fgColor: .white,
                    isActive: true, onOpen: {})
        .preferredColorScheme(.dark)
}
