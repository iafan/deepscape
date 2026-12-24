//
//  FindBar.swift
//  Deepscape
//

import SwiftUI

struct FindBar: View {
    @Binding var query: String
    var matchInfo: String?
    var reverseControls = false
    var focusToken: UUID?
    var onCommit: (_ backwards: Bool) -> Void
    var onDismiss: () -> Void

    @FocusState private var isFocused: Bool

    private func focusAndSelect() {
        isFocused = true
        DispatchQueue.main.async {
            if let editor = NSApp.keyWindow?.firstResponder as? NSTextView {
                editor.selectAll(nil)
            }
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            TextField("Find\u{2026}", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($isFocused)
                .singleLineInput($query)
                .onSubmit {
                    let shift = NSApp.currentEvent?.modifierFlags.contains(.shift) == true
                    onCommit(reverseControls ? !shift : shift)
                }
                .onExitCommand {
                    onDismiss()
                }
                .frame(minWidth: 120, maxWidth: 260)

            Text(matchInfo ?? "")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(width: 70, alignment: .center)

            Button(action: { onCommit(reverseControls ? false : true) }) {
                Image(systemName: "chevron.up")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.plain)
            .help(reverseControls ? "Next match (Return)" : "Previous match (Shift+Return)")

            Button(action: { onCommit(reverseControls ? true : false) }) {
                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.plain)
            .help(reverseControls ? "Previous match (Shift+Return)" : "Next match (Return)")

            Button("Done") {
                onDismiss()
            }
            .buttonStyle(.plain)
            .font(.system(size: 12))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(.white.opacity(0.15), lineWidth: 1))
        .shadow(color: .black.opacity(0.3), radius: 6, y: 2)
        .padding(.top, 10)
        .padding(.trailing, 10)
        .onAppear {
            focusAndSelect()
        }
        .onChange(of: focusToken) { _, _ in
            focusAndSelect()
        }
    }
}

#Preview {
    @Previewable @State var query = "search term"
    FindBar(
        query: $query,
        matchInfo: "3 of 42",
        onCommit: { _ in },
        onDismiss: {}
    )
    .frame(width: 400)
    .padding(.top, 10)
    .padding(.leading, 50)
    .padding(.trailing, 10)
    .padding(.bottom, 30)
    .preferredColorScheme(.dark)
}
