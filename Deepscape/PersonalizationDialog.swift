import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers

/// Live-editable state for a window's personalization. Any change emits the current value
/// (via `onChange`) so the window updates immediately; `revert()` restores the state
/// captured when the editor opened. The model keeps a value for every mode so switching
/// tabs preserves what was entered in the others during this editing session.
final class PersonalizationModel: ObservableObject {
    enum Mode: String, CaseIterable, Identifiable {
        case none, solid, gradient, image
        var id: String { rawValue }
        var label: String {
            switch self {
            case .none: return "None"
            case .solid: return "Solid"
            case .gradient: return "Gradient"
            case .image: return "Image"
            }
        }
    }

    @Published var mode: Mode = .none { didSet { emit() } }

    // Solid
    @Published var solidColor = PersonalizationModel.defaultColor { didSet { emit() } }

    // Gradient
    @Published var startEnabled = false { didSet { emit() } }
    @Published var startColor = PersonalizationModel.defaultColor { didSet { emit() } }
    @Published var endEnabled = false { didSet { emit() } }
    @Published var endColor = PersonalizationModel.defaultColor { didSet { emit() } }

    // Image
    @Published var imagePath: String? { didSet { emit() } }

    // Tab bar color overrides. Each is a toggle (serialized only when on) paired with the
    // color it applies when enabled.
    @Published var tabBgEnabled = false { didSet { emit() } }
    @Published var tabBgColor = Color(.sRGB, white: 0, opacity: 0.2) { didSet { emit() } }
    @Published var tabInactiveBgEnabled = false { didSet { emit() } }
    @Published var tabInactiveBgColor = PersonalizationModel.defaultColor { didSet { emit() } }
    @Published var tabInactiveTextEnabled = false { didSet { emit() } }
    @Published var tabInactiveTextColor = Color(.sRGB, white: 1, opacity: 0.7) { didSet { emit() } }
    @Published var tabActiveBgEnabled = false { didSet { emit() } }
    @Published var tabActiveBgColor = PersonalizationModel.defaultColor { didSet { emit() } }
    @Published var tabActiveTextEnabled = false { didSet { emit() } }
    @Published var tabActiveTextColor = Color(.sRGB, white: 1, opacity: 1) { didSet { emit() } }

    // Theme colors, refreshed on each present so the card matches the current theme.
    @Published var bgColor: Color = .gray
    @Published var fgColor: Color = .white
    var secondaryColor: Color { fgColor.opacity(0.55) }

    var onChange: ((Personalization?) -> Void)?
    var onClose: (() -> Void)?
    /// Provided by the hosting dialog: presents an image file chooser (as a sheet on the
    /// dialog, so the floating panel keeps focus) and calls back with the chosen absolute
    /// path. Not called if the user cancels.
    var presentImageChooser: ((@escaping (String) -> Void) -> Void)?

    /// A neutral starting color for a color the user enables that had no value yet.
    static let defaultColor = Color(.sRGB, red: 0.35, green: 0.55, blue: 0.95, opacity: 0.5)

    private var initial: Personalization?
    private var isLoading = false

    /// A thumbnail of the currently chosen image, for the editor's preview.
    var imagePreview: NSImage? {
        guard let path = imagePath, !path.isEmpty else { return nil }
        return NSImage(contentsOfFile: path)
    }

    /// The personalization currently described by the controls (background fill + tab bar
    /// overrides), normalized to `nil` when nothing is set.
    var current: Personalization? {
        Personalization(background: currentBackground, tabBar: currentTabBar).normalized
    }

    /// The background fill described by the mode picker and its controls.
    private var currentBackground: PersonalizationBackground? {
        switch mode {
        case .none:
            return nil
        case .solid:
            return PersonalizationBackground.solid(RGBAColor(NSColor(solidColor))).normalized
        case .gradient:
            return PersonalizationBackground.gradient(GradientColors(
                start: startEnabled ? RGBAColor(NSColor(startColor)) : nil,
                end: endEnabled ? RGBAColor(NSColor(endColor)) : nil
            )).normalized
        case .image:
            guard let path = imagePath else { return nil }
            return PersonalizationBackground.image(path).normalized
        }
    }

    /// The tab bar overrides described by the toggles and their color wells.
    private var currentTabBar: TabBarColors? {
        TabBarColors(
            background: tabBgEnabled ? RGBAColor(NSColor(tabBgColor)) : nil,
            inactiveButtonBackground: tabInactiveBgEnabled ? RGBAColor(NSColor(tabInactiveBgColor)) : nil,
            inactiveButtonText: tabInactiveTextEnabled ? RGBAColor(NSColor(tabInactiveTextColor)) : nil,
            activeButtonBackground: tabActiveBgEnabled ? RGBAColor(NSColor(tabActiveBgColor)) : nil,
            activeButtonText: tabActiveTextEnabled ? RGBAColor(NSColor(tabActiveTextColor)) : nil
        ).normalized
    }

    /// Seed the editor from a personalization (its revert target) and the current theme.
    func load(_ personalization: Personalization?, bg: Color, fg: Color) {
        isLoading = true
        initial = personalization?.normalized
        bgColor = bg
        fgColor = fg
        apply(personalization)
        isLoading = false
    }

    func revert() { apply(initial) }

    func close() { onClose?() }

    /// Prompt for an image file and adopt it (as an absolute path) on the Image tab.
    func chooseImage() {
        presentImageChooser? { [weak self] path in self?.imagePath = path }
    }

    func clearImage() { imagePath = nil }

    private func apply(_ personalization: Personalization?) {
        applyBackground(personalization?.background)
        applyTabBar(personalization?.tabBar)
    }

    private func applyBackground(_ background: PersonalizationBackground?) {
        switch background {
        case .solid(let color):
            mode = .solid
            solidColor = color.color
        case .gradient(let gradient):
            mode = .gradient
            startEnabled = gradient.start != nil
            startColor = gradient.start?.color ?? Self.defaultColor
            endEnabled = gradient.end != nil
            endColor = gradient.end?.color ?? Self.defaultColor
        case .image(let path):
            mode = .image
            imagePath = path
        case nil:
            mode = .none
        }
    }

    private func applyTabBar(_ tabBar: TabBarColors?) {
        tabBgEnabled = tabBar?.background != nil
        if let c = tabBar?.background { tabBgColor = c.color }
        tabInactiveBgEnabled = tabBar?.inactiveButtonBackground != nil
        if let c = tabBar?.inactiveButtonBackground { tabInactiveBgColor = c.color }
        tabInactiveTextEnabled = tabBar?.inactiveButtonText != nil
        if let c = tabBar?.inactiveButtonText { tabInactiveTextColor = c.color }
        tabActiveBgEnabled = tabBar?.activeButtonBackground != nil
        if let c = tabBar?.activeButtonBackground { tabActiveBgColor = c.color }
        tabActiveTextEnabled = tabBar?.activeButtonText != nil
        if let c = tabBar?.activeButtonText { tabActiveTextColor = c.color }
    }

    private func emit() {
        guard !isLoading else { return }
        onChange?(current)
    }
}

/// The personalization editor content, painted with the app's theme colors (as the About
/// window is) so it matches the rest of the chrome regardless of the system appearance.
struct PersonalizationView: View {
    @ObservedObject var model: PersonalizationModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Personalize")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(model.fgColor)
                .padding(.bottom, 6)

            Text("Fill the area behind the toolbar and override the tab bar colors, per "
                 + "window.")
                .font(.system(size: 11))
                .foregroundStyle(model.secondaryColor)
                .fixedSize(horizontal: false, vertical: true)
                .lineSpacing(2)
                .padding(.bottom, 16)

            Text("Background")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(model.fgColor)
                .padding(.bottom, 12)

            Picker("", selection: $model.mode) {
                ForEach(PersonalizationModel.Mode.allCases) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.bottom, 20)

            // Fixed height so the panel (sized once, at present time) fits every mode.
            modeContent
                .frame(height: 150, alignment: .topLeading)
                .padding(.bottom, 20)

            Divider()
                .padding(.bottom, 16)

            tabBarSection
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

    /// Tab bar color overrides. Each row's checkbox enables an explicit color that replaces
    /// the theme default; unchecked rows fall back to the default and aren't serialized.
    @ViewBuilder private var tabBarSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Tab bar")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(model.fgColor)
            colorRow(label: "Background", enabled: $model.tabBgEnabled, color: $model.tabBgColor)
            colorRow(label: "Inactive tab background", enabled: $model.tabInactiveBgEnabled, color: $model.tabInactiveBgColor)
            colorRow(label: "Inactive tab text", enabled: $model.tabInactiveTextEnabled, color: $model.tabInactiveTextColor)
            colorRow(label: "Active tab background", enabled: $model.tabActiveBgEnabled, color: $model.tabActiveBgColor)
            colorRow(label: "Active tab text", enabled: $model.tabActiveTextEnabled, color: $model.tabActiveTextColor)
            Text("Each color overrides the default only while its box is checked.")
                .font(.system(size: 11))
                .foregroundStyle(model.secondaryColor)
                .fixedSize(horizontal: false, vertical: true)
                .lineSpacing(2)
        }
    }

    @ViewBuilder private var modeContent: some View {
        switch model.mode {
        case .none:
            Text("No personalization. The toolbar uses the theme background.")
                .font(.system(size: 11))
                .foregroundStyle(model.secondaryColor)
                .fixedSize(horizontal: false, vertical: true)
                .lineSpacing(2)
        case .solid:
            colorRow(label: "Color", enabled: nil, color: $model.solidColor)
        case .gradient:
            VStack(alignment: .leading, spacing: 12) {
                colorRow(label: "First color", enabled: $model.startEnabled, color: $model.startColor)
                colorRow(label: "Second color", enabled: $model.endEnabled, color: $model.endColor)
                Text("Disable a color to fade into transparency; disable both to remove the accent.")
                    .font(.system(size: 11))
                    .foregroundStyle(model.secondaryColor)
                    .fixedSize(horizontal: false, vertical: true)
                    .lineSpacing(2)
            }
        case .image:
            imageContent
        }
    }

    @ViewBuilder private var imageContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 6)
                    .fill(model.fgColor.opacity(0.08))
                if let preview = model.imagePreview {
                    Image(nsImage: preview)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    Text("No image selected")
                        .font(.system(size: 11))
                        .foregroundStyle(model.secondaryColor)
                }
            }
            .frame(height: 96)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            // The cover-fit preview overflows its frame; keep it out of hit-testing so it
            // can't intercept clicks on the mode picker above it.
            .allowsHitTesting(false)

            HStack(spacing: 12) {
                Button("Choose Image…") { model.chooseImage() }
                if model.imagePath != nil {
                    Button("Clear") { model.clearImage() }
                }
                Spacer()
            }
        }
    }

    /// A labeled color row. When `enabled` is provided the label becomes an enable
    /// checkbox that gates the color well; otherwise the label is plain text.
    private func colorRow(label: String, enabled: Binding<Bool>?, color: Binding<Color>) -> some View {
        HStack(spacing: 12) {
            if let enabled {
                Toggle(label, isOn: enabled)
                    .toggleStyle(.checkbox)
                    .foregroundStyle(model.fgColor)
            } else {
                Text(label)
                    .foregroundStyle(model.fgColor)
            }
            Spacer()
            ColorPicker("", selection: color, supportsOpacity: true)
                .labelsHidden()
                .disabled(enabled?.wrappedValue == false)
        }
    }
}

/// A floating (non-modal) panel for editing a window's personalization. It is
/// deliberately not a sheet: a sheet disables and dims its parent window, which would
/// hide the very fill being edited. Rendered like the About window — a SwiftUI card
/// painted with the theme's own background/foreground colors, behind a transparent
/// full-size title bar — so it matches the app chrome in either theme.
class PersonalizationDialog: NSPanel, NSWindowDelegate {
    private let model = PersonalizationModel()

    /// Called whenever the personalization changes (live), normalized to `nil` when
    /// nothing is drawn.
    var onChange: ((Personalization?) -> Void)?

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
        // Present the image chooser as a sheet on this panel (not app-modally) so the
        // floating panel keeps focus and its tabs stay clickable afterward.
        model.presentImageChooser = { [weak self] completion in
            guard let self else { return }
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.image]
            panel.allowsMultipleSelection = false
            panel.canChooseDirectories = false
            panel.prompt = "Choose"
            panel.beginSheetModal(for: self) { response in
                if response == .OK, let url = panel.url { completion(url.path) }
            }
        }
        contentView = NSHostingView(rootView: PersonalizationView(model: model))
    }

    /// Present the editor, seeded from (and reverting to) the current personalization.
    func present(relativeTo parentWindow: NSWindow, personalization: Personalization?) {
        // Follow the app's light/dark theme setting (as the About window does); the
        // appearance governs control chrome, while the card paints the theme colors.
        let isLight = AppSettings.shared.style.stringValue == "light"
        appearance = NSAppearance(named: isLight ? .aqua : .darkAqua)

        // The color panel is shared app-wide; make sure alpha editing is available while
        // this panel is up.
        NSColorPanel.shared.showsAlpha = true

        model.onChange = { [weak self] personalization in self?.onChange?(personalization) }
        model.load(personalization,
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
