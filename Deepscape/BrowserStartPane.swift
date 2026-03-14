import SwiftUI

struct BrowserStartPane: View {
    var onSubmit: (URL, String) -> Void

    @State private var input = ""
    @State private var titleHeight: CGFloat = 0
    @FocusState private var isFocused: Bool

    private let titleSpacing: CGFloat = 24

    var body: some View {
        PlaceholderPanel {
            VStack(spacing: 0) {
                Text("Where do we go today?")
                    .font(.system(size: 18, weight: .light))
                    .foregroundStyle(AppSettings.shared.themeColor("colors.fg").opacity(0.2))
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
                            .fill(AppSettings.shared.themeColor("colors.fg").opacity(0.06))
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
    BrowserStartPane { url, title in
        print("Navigate to \(url) with title \(title)")
    }
    .preferredColorScheme(.dark)
}
