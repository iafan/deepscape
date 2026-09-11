//
//  ExternalLinkSheet.swift
//  Deepscape
//
//  A dumb, reusable sheet asking whether to hand an external-scheme link (zoommtg://,
//  slack://, mailto:, msteams://, …) off to another application. Presented when a page
//  tries to navigate to a scheme WebKit can't load itself, so the link isn't silently
//  swallowed. Pure SwiftUI so it can be exercised in the DeepscapePreview target without
//  the app or a web view; the host wires `onOpen` / `onCancel` and dismisses the sheet.
//

import SwiftUI

struct ExternalLinkSheet: View {
    let url: String
    let onOpen: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Open link in another app?")
                .font(.headline)

            Text(url)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(Color.primary.opacity(0.05))
                .clipShape(RoundedRectangle(cornerRadius: 6))

            HStack {
                Spacer()
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Open", action: onOpen)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
            .buttonBorderShape(.capsule)
            .controlSize(.large)
        }
        .padding(20)
        .frame(width: 460)
    }
}

#Preview("Short link") {
    ExternalLinkSheet(url: "slack://open", onOpen: {}, onCancel: {})
}

#Preview("Long tracked URL") {
    ExternalLinkSheet(
        url: "zoommtg://zoom.us/join?confno=87654321098&zc=0&browser=chrome&uname=Jane%20Doe&trackingId=8f3c1a2e-4b6d-4e91-9a0f-2c7d5e8b1f34&_x_zm_rtaid=fa19c07b-3d42-4c88-b6e1-9e0a4f21d7c5&pwd=aGVsbG93b3JsZDEyMzQ1Njc4OTBhYmNkZWZn&sid=6f9619ff-8b86-d011-b42d-00cf4fc964ff",
        onOpen: {}, onCancel: {}
    )
}
