import SwiftUI

struct BrowserStartPane: View {
    var bgColor: Color
    var fgColor: Color
    var isActive: Bool = true
    var onSubmit: (URL, String) -> Void

    @State private var input = ""
    @State private var titleHeight: CGFloat = 0
    @FocusState private var isFocused: Bool

    private let titleSpacing: CGFloat = 24

    var body: some View {
        PlaceholderPanel(bgColor: bgColor) {
            VStack(spacing: 0) {
                Text("Where do we go today?")
                    .font(.system(size: 18, weight: .light))
                    .foregroundStyle(fgColor.opacity(0.2))
                    .background(GeometryReader { geo in
                        Color.clear.onAppear { titleHeight = geo.size.height }
                    })
                    .padding(.bottom, titleSpacing)

                TextField("Search or enter URL", text: $input)
                    .textFieldStyle(.plain)
                    .lineLimit(1)
                    .font(.system(size: 18, weight: .light))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 12)
                            .fill(fgColor.opacity(0.06))
                    )
                    .frame(maxWidth: 600)
                    .focused($isFocused)
                    // Keep it single-line: when a multi-line value is pasted (or an
                    // Option-Return sneaks in), collapse to the first non-empty line,
                    // trimmed — so pasting a URL wrapped in spaces/newlines lands clean.
                    .onChange(of: input) { _, newValue in
                        guard newValue.contains(where: \.isNewline) else { return }
                        input = newValue
                            .split(whereSeparator: \.isNewline)
                            .lazy
                            .map { $0.trimmingCharacters(in: .whitespaces) }
                            .first { !$0.isEmpty } ?? ""
                    }
                    .onSubmit {
                        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard let resolution = InputResolver.resolve(trimmed) else { return }
                        onSubmit(resolution.url, resolution.defaultTitle)
                    }

                // Balance the title so the text field itself is vertically centered.
                Color.clear
                    .frame(height: titleSpacing + titleHeight)
            }
            // Keep the input clear of the pane edges on narrow layouts.
            .padding(.horizontal, 24)
        }
        .background(FocusGrabber(isFocused: $isFocused, isEnabled: isActive))
        // Re-grab focus when this pane becomes active (clicked after another pane held
        // keyboard focus); FocusGrabber alone only fires on first attach.
        .onChange(of: isActive) { _, active in
            if active { isFocused = true }
        }
    }
}

#Preview {
    BrowserStartPane(bgColor: Color(white: 0.1), fgColor: .white) { url, title in
        print("Navigate to \(url) with title \(title)")
    }
    .preferredColorScheme(.dark)
}
