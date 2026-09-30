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
/// calls `onActivate`, and double-clicking anywhere on it does too. Enter activates it as
/// well, handled according to `focus`.
struct LaunchCard<Label: View>: View {
    var bgColor: Color
    var focus: LaunchCardFocus
    var onActivate: () -> Void
    @ViewBuilder var label: () -> Label

    var body: some View {
        PlaceholderPanel(bgColor: bgColor) {
            label()
                .contentShape(Rectangle())
                .onTapGesture { onActivate() }
                .modifier(LaunchCardSelfFocus(focus: focus, onActivate: onActivate))
        }
        // Double-clicking anywhere on the pane (not just the command / URL line) activates
        // it, matching pressing Enter — the empty area around the label is a valid target.
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { onActivate() }
    }
}

/// Who gives a launch card keyboard focus, so Enter activates it.
enum LaunchCardFocus {
    /// The card takes SwiftUI focus itself while its pane is active (the associated value),
    /// and handles Enter.
    case whileActive(Bool)
    /// An AppKit view hosting the card owns focus and Enter (`TerminalHostView`); the card
    /// only draws and takes clicks.
    case host
}

/// A launch card's own focus handling for `LaunchCardFocus.whileActive`: it takes focus so
/// pressing Enter activates it — on appearing in the active pane, and again whenever its
/// pane becomes active.
private struct LaunchCardSelfFocus: ViewModifier {
    var focus: LaunchCardFocus
    var onActivate: () -> Void

    @FocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        if case .whileActive(let isActive) = focus {
            content
                .focusable()
                .focusEffectDisabled()
                .focused($isFocused)
                .onKeyPress(.return) { onActivate(); return .handled }
                .background(FocusGrabber(isFocused: $isFocused, isEnabled: isActive))
                // Re-grab focus when this pane becomes active (mirrors TabTypeSelectorPane).
                .onChange(of: isActive) { _, active in
                    if active { isFocused = true }
                }
        } else {
            content
        }
    }
}

/// The "click to run" card for a manual terminal command: a monospaced `$ <command>` line
/// (using the theme's terminal typography) with an "Enter" accelerator badge to its right,
/// styled like the B/T badges on the new-tab chooser. The whole line is one click target.
/// Hosted by `TerminalHostView`, which owns its focus and Enter.
struct RunCard: View {
    var command: String
    var bgColor: Color
    var fgColor: Color
    var onRun: () -> Void

    var body: some View {
        LaunchCard(bgColor: bgColor, focus: .host, onActivate: onRun) {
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
        LaunchCard(bgColor: bgColor, focus: .whileActive(isActive), onActivate: onOpen) {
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

#Preview("Run card") {
    RunCard(command: "npm run dev", bgColor: Color(white: 0.1), fgColor: .white, onRun: {})
        .preferredColorScheme(.dark)
}
