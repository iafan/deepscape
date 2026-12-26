//
//  PaneDialogCard.swift
//  Deepscape
//
//  The card content of a dialog over a pane (see `PaneDialogs`): window.alert / confirm / prompt, or
//  a question about the tab. Just the styled card (an ordinary MessageSheet on a window-colored, rounded, shadowed panel); the
//  pane blocking overlay places it over the originating pane, dims the pane behind it, and blocks
//  the web view's events (see PaneBlockingOverlay). Keeping the scrim out of here lets the card
//  overflow a small pane without the dim bleeding past the pane's rounded corners.
//

import SwiftUI

struct PaneDialogCard<Content: View>: View {
    let theme: ThemeContext
    @ViewBuilder var content: Content

    var body: some View {
        // The MessageSheet carries its own padding and width clamp; give it an opaque card
        // background (the window background, so it reads like the sheet it replaced) with a
        // hairline border and a drop shadow to lift it off the dimmed page.
        content
            .background(Color(nsColor: .windowBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.35), radius: 22, y: 10)
            .themed(theme)
    }
}

#Preview("Alert") {
    PaneDialogCard(theme: ThemeContext(scheme: .dark)) {
        MessageSheet(title: "This page says",
                     message: "This is a window.alert() message.")
    }
    .padding(40)
}

#Preview("Prompt") {
    PaneDialogCard(theme: ThemeContext(scheme: .light)) {
        MessageSheet(title: "This page says", message: "What is your name?",
                     promptDefault: "Anonymous", cancelTitle: "Cancel")
    }
    .padding(40)
}
