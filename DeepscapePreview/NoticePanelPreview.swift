//
//  NoticePanelPreview.swift
//  DeepscapePreview
//
//  A standalone harness for the dumb, reusable `NoticePanel`. It exercises the panel with
//  and without an action button, in light and dark, and lets you toggle a live instance
//  on/off with its own X / button — so the strip's layout, theming, and button-optionality
//  can be checked without the app or a web view.
//

import SwiftUI

struct NoticePanelPreview: View {
    @State private var showLive = true
    @State private var lastAction = "—"
    @State private var scheme: ColorScheme = .dark

    private var fg: Color { scheme == .dark ? .white : .black }
    private var bg: Color { scheme == .dark ? Color(white: 0.12) : Color(white: 0.97) }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("NoticePanel — reusable notification strip")
                .font(.headline)

            Picker("Scheme", selection: $scheme) {
                Text("Dark").tag(ColorScheme.dark)
                Text("Light").tag(ColorScheme.light)
            }
            .pickerStyle(.segmented)
            .frame(width: 200)

            Group {
                caption("With an action button (live — press Reload or X)")
                if showLive {
                    NoticePanel(
                        icon: "exclamationmark.shield",
                        text: "Ad-block setting changed. Reload this page for it to take effect.",
                        buttonTitle: "Reload",
                        onButton: { lastAction = "Reload pressed" },
                        onClose: { showLive = false; lastAction = "Closed" },
                        fg: fg
                    )
                } else {
                    Button("Bring the notice back") { showLive = true; lastAction = "—" }
                }

                caption("Without a button (X only)")
                NoticePanel(
                    text: "This is an informational notice with no action button.",
                    buttonTitle: nil,
                    onClose: { lastAction = "Closed (no-button variant)" },
                    fg: fg
                )

                caption("Long text wraps to two lines")
                NoticePanel(
                    text: "A deliberately long message to verify the strip wraps to at most two lines and keeps the button and close control aligned on the trailing edge without overflowing.",
                    buttonTitle: "Action",
                    onButton: { lastAction = "Long-text action" },
                    onClose: { lastAction = "Long-text closed" },
                    fg: fg
                )
            }

            Text("Last action: \(lastAction)")
                .font(.caption)
                .foregroundStyle(.secondary)

            Spacer()
        }
        .padding(16)
        .frame(width: 560, height: 460, alignment: .topLeading)
        .background(bg)
        .environment(\.colorScheme, scheme)
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary)
    }
}

#Preview {
    NoticePanelPreview()
}
