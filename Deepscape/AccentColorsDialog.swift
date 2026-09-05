import AppKit
import SwiftUI
import Combine

/// Live-editable state for the two accent colors. Any change emits the current value
/// (via `onChange`) so the window updates immediately; `revert()` restores the state
/// captured when the editor opened.
final class AccentColorsModel: ObservableObject {
    @Published var startEnabled = false { didSet { emit() } }
    @Published var startColor = AccentColorsModel.defaultColor { didSet { emit() } }
    @Published var endEnabled = false { didSet { emit() } }
    @Published var endColor = AccentColorsModel.defaultColor { didSet { emit() } }

    // Theme colors, refreshed on each present so the card matches the current theme.
    @Published var bgColor: Color = .gray
    @Published var fgColor: Color = .white
    var secondaryColor: Color { fgColor.opacity(0.55) }

    var onChange: ((AccentColors?) -> Void)?
    var onClose: (() -> Void)?

    /// A neutral starting color for a stop the user enables that had no value yet.
    static let defaultColor = Color(.sRGB, red: 0.35, green: 0.55, blue: 0.95, opacity: 0.5)

    private var initial: AccentColors?
    private var isLoading = false

    /// The accent colors currently described by the controls.
    var current: AccentColors? {
        AccentColors(
            start: startEnabled ? RGBAColor(NSColor(startColor)) : nil,
            end: endEnabled ? RGBAColor(NSColor(endColor)) : nil
        ).normalized
    }

    /// Seed the editor from a set of colors (its revert target) and the current theme.
    func load(_ colors: AccentColors?, bg: Color, fg: Color) {
        isLoading = true
        initial = colors?.normalized
        bgColor = bg
        fgColor = fg
        apply(colors)
        isLoading = false
    }

    func revert() { apply(initial) }

    func close() { onClose?() }

    private func apply(_ colors: AccentColors?) {
        startEnabled = colors?.start != nil
        startColor = colors?.start?.color ?? Self.defaultColor
        endEnabled = colors?.end != nil
        endColor = colors?.end?.color ?? Self.defaultColor
    }

    private func emit() {
        guard !isLoading else { return }
        onChange?(current)
    }
}

/// The accent-colors editor content, painted with the app's theme colors (as the About
/// window is) so it matches the rest of the chrome regardless of the system appearance.
struct AccentColorsView: View {
    @ObservedObject var model: AccentColorsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Accent colors")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(model.fgColor)
                .padding(.bottom, 6)

            Text("Two accent colors blend behind the toolbar. Disable a color to fade "
                 + "into transparency; disable both to remove the accent.")
                .font(.system(size: 11))
                .foregroundStyle(model.secondaryColor)
                .fixedSize(horizontal: false, vertical: true)
                .lineSpacing(2)
                .padding(.bottom, 20)

            colorRow(label: "First color", enabled: $model.startEnabled, color: $model.startColor)
                .padding(.bottom, 12)
            colorRow(label: "Second color", enabled: $model.endEnabled, color: $model.endColor)
                .padding(.bottom, 24)

            HStack(spacing: 12) {
                Spacer()
                Button("Revert") { model.revert() }
                Button("Close") { model.close() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 360)
        .background(model.bgColor)
    }

    private func colorRow(label: String, enabled: Binding<Bool>, color: Binding<Color>) -> some View {
        HStack(spacing: 12) {
            Toggle(label, isOn: enabled)
                .toggleStyle(.checkbox)
                .foregroundStyle(model.fgColor)
            Spacer()
            ColorPicker("", selection: color, supportsOpacity: true)
                .labelsHidden()
                .disabled(!enabled.wrappedValue)
        }
    }
}

/// A floating (non-modal) panel for editing a window's two accent colors. It is
/// deliberately not a sheet: a sheet disables and dims its parent window, which would
/// hide the very colors being edited. Rendered like the About window — a SwiftUI card
/// painted with the theme's own background/foreground colors, behind a transparent
/// full-size title bar — so it matches the app chrome in either theme.
class AccentColorsDialog: NSPanel, NSWindowDelegate {
    private let model = AccentColorsModel()

    /// Called whenever the accent colors change (live), normalized to `nil` when nothing
    /// is drawn.
    var onChange: ((AccentColors?) -> Void)?

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 0),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: true
        )
        titlebarAppearsTransparent = true
        titleVisibility = .hidden
        isMovableByWindowBackground = true
        backgroundColor = .clear
        isReleasedWhenClosed = false
        isFloatingPanel = true
        // Stay open while the shared color panel (a separate window) takes key focus.
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        delegate = self

        model.onClose = { [weak self] in self?.dismiss() }
        contentView = NSHostingView(rootView: AccentColorsView(model: model))
    }

    /// Present the editor, seeded from (and reverting to) the current accent colors.
    func present(relativeTo parentWindow: NSWindow, accentColors: AccentColors?) {
        // Follow the app's light/dark theme setting (as the About window does); the
        // appearance governs control chrome, while the card paints the theme colors.
        let isLight = AppSettings.shared.style.stringValue == "light"
        appearance = NSAppearance(named: isLight ? .aqua : .darkAqua)

        // The color panel is shared app-wide; make sure alpha editing is available while
        // this panel is up.
        NSColorPanel.shared.showsAlpha = true

        model.onChange = { [weak self] colors in self?.onChange?(colors) }
        model.load(accentColors,
                   bg: AppSettings.shared.themeColor("colors.bg"),
                   fg: AppSettings.shared.themeColor("colors.fg"))

        // Size to fit the SwiftUI content, then center over the parent window.
        contentView?.layoutSubtreeIfNeeded()
        setContentSize(contentView!.fittingSize)
        let parentFrame = parentWindow.frame
        setFrameOrigin(NSPoint(
            x: parentFrame.midX - frame.width / 2,
            y: parentFrame.midY - frame.height / 2))

        // Float just above the parent (which may itself be always-on-top).
        level = NSWindow.Level(rawValue: max(NSWindow.Level.floating.rawValue,
                                             parentWindow.level.rawValue + 1))
        // orderFront (not makeKey) so the parent window keeps its active appearance;
        // the panel grabs key focus only when a control needs it.
        orderFront(nil)
    }

    override func cancelOperation(_ sender: Any?) { dismiss() }

    private func dismiss() {
        closeColorPanel()
        orderOut(nil)
    }

    /// Close the shared color panel so it doesn't linger, detached, after this closes.
    private func closeColorPanel() {
        if NSColorPanel.shared.isVisible { NSColorPanel.shared.orderOut(nil) }
    }

    // MARK: - NSWindowDelegate

    // Covers the title-bar close button, which bypasses `dismiss()`.
    func windowWillClose(_ notification: Notification) {
        closeColorPanel()
    }
}
