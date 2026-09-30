//
//  LaunchCard.swift
//  Deepscape
//
//  The "click to start" cards shown in place of a surface's content until it runs: a
//  terminal's manual command (RunCard), and a browser tab that shouldn't auto-open or a
//  suspended browser or app tab (OpenCard). All show a themed line of content with an
//  "Enter" accelerator badge. They only draw and take clicks: the surface's host view
//  (`SurfaceHostView`) shows them, holds their keyboard focus, and handles Enter.
//

import SwiftUI

/// A centered, themed card overlaying a pane. The whole card is one click target that
/// calls `onActivate`, and double-clicking anywhere on it does too.
struct LaunchCard<Label: View>: View {
    var bgColor: Color
    var onActivate: () -> Void
    @ViewBuilder var label: () -> Label

    var body: some View {
        PlaceholderPanel(bgColor: bgColor) {
            label()
                .contentShape(Rectangle())
                .onTapGesture { onActivate() }
        }
        // Double-clicking anywhere on the pane (not just the command / URL line) activates
        // it, matching pressing Enter — the empty area around the label is a valid target.
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { onActivate() }
    }
}

/// The "click to run" card for a manual terminal command: a monospaced `$ <command>` line
/// (using the theme's terminal typography) with an "Enter" accelerator badge to its right,
/// styled like the B/T badges on the new-tab chooser. The whole line is one click target.
struct RunCard: View {
    var command: String
    var bgColor: Color
    var fgColor: Color
    var onRun: () -> Void

    var body: some View {
        LaunchCard(bgColor: bgColor, onActivate: onRun) {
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
/// Enter badge.
struct OpenCard: View {
    var text: String
    var note: String?
    var font: Font
    var bgColor: Color
    var fgColor: Color
    var onOpen: () -> Void

    var body: some View {
        LaunchCard(bgColor: bgColor, onActivate: onOpen) {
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

#Preview("Open card") {
    OpenCard(text: "https://example.com/dashboard", font: .system(size: 13),
             bgColor: Color(white: 0.1), fgColor: .white, onOpen: {})
        .preferredColorScheme(.dark)
}

#Preview("Suspended card") {
    OpenCard(text: "https://example.com/dashboard",
             note: TabSuspension.overLimit(footprintMB: 5530, limitMB: 5120).note,
             font: .system(size: 13), bgColor: Color(white: 0.1), fgColor: .white, onOpen: {})
        .preferredColorScheme(.dark)
}
