//
//  LaunchCard.swift
//  Deepscape
//
//  The shared "click to start" card used by deferred surfaces: a terminal's manual
//  command (RunCard), and a browser tab that shouldn't auto-open or a suspended browser or
//  app tab (OpenCard). All show a themed line of content with an "Enter" accelerator badge,
//  sit on top of their pane, and start their action on click or on Enter while the pane is
//  active.
//  This factors out the shared focus/keyboard handling so each card only supplies its
//  own content.
//

import SwiftUI

/// A centered, themed card overlaying a pane. The whole card is one click target that
/// calls `onActivate`; it also takes keyboard focus so pressing Enter activates it, and
/// re-grabs focus when the pane becomes active or a background web view steals it.
struct LaunchCard<Label: View>: View {
    var bgColor: Color
    /// Whether this card's pane is the window's active pane — drives focus so Enter works
    /// after the pane is (re)activated by a click, not only on first appearance.
    var isActive: Bool
    var onActivate: () -> Void
    @ViewBuilder var label: () -> Label

    @FocusState private var isFocused: Bool

    var body: some View {
        PlaceholderPanel(bgColor: bgColor) {
            label()
                .contentShape(Rectangle())
                .onTapGesture { onActivate() }
                .focusable()
                .focusEffectDisabled()
                .focused($isFocused)
                .onKeyPress(.return) { onActivate(); return .handled }
                .background(FocusGrabber(isFocused: $isFocused, isEnabled: isActive))
                // Re-grab focus when this pane becomes active (mirrors TabTypeSelectorPane).
                .onChange(of: isActive) { _, active in
                    if active { isFocused = true }
                }
                .onChange(of: isFocused) { _, focused in
                    // A background pane's WKWebView can grab first responder shortly after a
                    // session restore (when its page finishes loading), stealing focus from
                    // this card even though our pane is the active one. Reclaim it while the
                    // pane stays active, so Enter still activates. The webview only
                    // auto-focuses once, so this settles rather than ping-pongs.
                    if !focused && isActive {
                        DispatchQueue.main.async {
                            if isActive { isFocused = true }
                        }
                    }
                }
        }
        // Double-clicking anywhere on the pane (not just the command / URL line) activates
        // it, matching pressing Enter — the empty area around the label is a valid target.
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { onActivate() }
    }
}

/// A launch card whose content is one line of text — a browser tab's URL, a suspended app
/// tab's title — with an optional dimmer note beneath it (why the tab is suspended) and the
/// Enter badge. `BrowserOpenCard` and suspended app tabs (`PaneView`) both render through it.
struct OpenCard: View {
    var text: String
    var note: String?
    var font: Font
    var bgColor: Color
    var fgColor: Color
    var isActive: Bool
    var onOpen: () -> Void

    var body: some View {
        LaunchCard(bgColor: bgColor, isActive: isActive, onActivate: onOpen) {
            VStack(spacing: 6) {
                HStack(spacing: 14) {
                    Text(text)
                        .font(font)
                        .foregroundStyle(fgColor)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    EnterBadge(fgColor: fgColor)
                }
                if let note {
                    Text(note)
                        .font(.system(size: 11))
                        .foregroundStyle(fgColor.opacity(0.5))
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, 40)
            .padding(.vertical, 8)
        }
    }
}

/// The small "Enter" accelerator pill shown at the trailing edge of a launch card,
/// styled like the B/T badges on the new-tab chooser.
struct EnterBadge: View {
    var fgColor: Color

    var body: some View {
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
}
