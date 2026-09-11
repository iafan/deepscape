//
//  ExternalLinkSheetPreview.swift
//  DeepscapePreview
//
//  A standalone harness for the dumb, reusable `ExternalLinkSheet`. It exercises the sheet
//  with a short scheme link and a long tracked URL, in light and dark, so the URL box's
//  grow-then-scroll behavior and the button layout can be checked without the app or a
//  web view.
//

import SwiftUI

struct ExternalLinkSheetPreview: View {
    @State private var scheme: ColorScheme = .dark
    @State private var lastAction = "—"

    private let shortURL = "slack://open"
    private let longURL = "zoommtg://zoom.us/join?confno=87654321098&zc=0&browser=chrome&uname=Jane%20Doe&trackingId=8f3c1a2e-4b6d-4e91-9a0f-2c7d5e8b1f34&_x_zm_rtaid=fa19c07b-3d42-4c88-b6e1-9e0a4f21d7c5&pwd=aGVsbG93b3JsZDEyMzQ1Njc4OTBhYmNkZWZn&sid=6f9619ff-8b86-d011-b42d-00cf4fc964ff"

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("ExternalLinkSheet — open-in-another-app prompt")
                .font(.headline)

            Picker("Scheme", selection: $scheme) {
                Text("Dark").tag(ColorScheme.dark)
                Text("Light").tag(ColorScheme.light)
            }
            .pickerStyle(.segmented)
            .frame(width: 200)

            HStack(alignment: .top, spacing: 24) {
                VStack(alignment: .leading, spacing: 6) {
                    caption("Short link (one line, no scroll)")
                    ExternalLinkSheet(
                        url: shortURL,
                        onOpen: { lastAction = "Open (short)" },
                        onCancel: { lastAction = "Cancel (short)" }
                    )
                }
                VStack(alignment: .leading, spacing: 6) {
                    caption("Long tracked URL (grows, then scrolls)")
                    ExternalLinkSheet(
                        url: longURL,
                        onOpen: { lastAction = "Open (long)" },
                        onCancel: { lastAction = "Cancel (long)" }
                    )
                }
            }

            Text("Last action: \(lastAction)")
                .font(.caption)
                .foregroundStyle(.secondary)

            Spacer()
        }
        .padding(16)
        .frame(width: 820, height: 460, alignment: .topLeading)
        .background(scheme == .dark ? Color(white: 0.12) : Color(white: 0.97))
        .environment(\.colorScheme, scheme)
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary)
    }
}

#Preview {
    ExternalLinkSheetPreview()
}
