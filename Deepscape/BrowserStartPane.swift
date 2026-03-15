import SwiftUI

struct BrowserStartPane: View {
    var bgColor: Color
    var fgColor: Color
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
                    .font(.system(size: 18, weight: .light))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 12)
                            .fill(fgColor.opacity(0.06))
                    )
                    .frame(maxWidth: 600)
                    .focused($isFocused)
                    .onSubmit {
                        guard let resolution = InputResolver.resolve(input) else { return }
                        onSubmit(resolution.url, resolution.defaultTitle)
                    }

                // Balance the title so the text field itself is vertically centered.
                Color.clear
                    .frame(height: titleSpacing + titleHeight)
            }
        }
        .background(FocusGrabber(isFocused: $isFocused))
    }
}

#Preview {
    BrowserStartPane(bgColor: Color(white: 0.1), fgColor: .white) { url, title in
        print("Navigate to \(url) with title \(title)")
    }
    .preferredColorScheme(.dark)
}
