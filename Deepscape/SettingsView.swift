//
//  SettingsView.swift
//  Deepscape
//

import SwiftUI

struct SettingsView: View {
    @State private var activePopover: String?
    @State private var searchText = ""
    @State private var refreshToken = false
    @State private var formID = UUID()

    private var filteredGroups: [SettingGroup] {
        let tokens = searchText.lowercased().split(separator: " ").map(String.init)
        guard !tokens.isEmpty else { return AppSettings.shared.groups }

        return AppSettings.shared.groups.compactMap { group in
            let matched = group.settings.filter { setting in
                let text = "\(group.name) \(setting.name)".lowercased()
                var searchStart = text.startIndex
                for token in tokens {
                    guard let range = text.range(of: token, range: searchStart..<text.endIndex) else {
                        return false
                    }
                    searchStart = range.upperBound
                }
                return true
            }
            guard !matched.isEmpty else { return nil }
            return SettingGroup(name: group.name, settings: matched)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .font(.system(size: 12))
                TextField("Search", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(.quaternary.opacity(0.5), in: Capsule())
            .padding(.horizontal, 20)
            .padding(.vertical, 8)

            Form {
                let _ = refreshToken
                ForEach(filteredGroups) { group in
                    Section(group.name) {
                        ForEach(group.settings) { setting in
                            settingRow(setting)
                        }
                    }
                }
            }
            .formStyle(.grouped)
            // Recreate the Form when the settings window reappears (handles
            // macOS state restoration caching stale widget state).
            .id(formID)
            .onAppear {
                formID = UUID()
                SettingsStore.shared.onExternalChange = {
                    // Toggle instead of recreating — triggers re-render
                    // without destroying the Form, preserving scroll position.
                    DispatchQueue.main.async { self.refreshToken.toggle() }
                }
            }
        }
        .navigationTitle("Deepscape Settings")
        .frame(minWidth: 380)
        .preferredColorScheme(.dark)
        .background(SettingsWindowModifier(formID: formID))
    }

    @ViewBuilder
    private func settingRow(_ setting: Setting) -> some View {
        switch setting.control {
        case .toggle:
            Toggle(isOn: setting.boolBinding) {
                settingLabel(setting)
            }

        case .integer(_, let unit, _):
            LabeledContent {
                HStack {
                    TextField("", value: setting.intBinding, format: .number)
                        .frame(width: 60)
                        .multilineTextAlignment(.trailing)
                    Text(unit)
                }
            } label: {
                settingLabel(setting)
            }

        case .picker(_, let options):
            Picker(selection: Binding<String>(
                get: { setting.stringValue },
                set: { setting.stringValue = $0; refreshToken.toggle() }
            )) {
                ForEach(options, id: \.value) { option in
                    Text(option.label).tag(option.value)
                }
            } label: {
                settingLabel(setting)
            }

        case .color:
            LabeledContent {
                ColorPicker("", selection: setting.colorBinding, supportsOpacity: false)
            } label: {
                settingLabel(setting)
            }
        }
    }

    private func settingLabel(_ setting: Setting) -> some View {
        let isPresented = Binding<Bool>(
            get: { activePopover == setting.id },
            set: { activePopover = $0 ? setting.id : nil }
        )
        return HStack(spacing: 4) {
            Text(setting.name)
            Image(systemName: "info.circle")
                .foregroundStyle(.secondary.opacity(0.5))
                .font(.caption)
                .onTapGesture { activePopover = activePopover == setting.id ? nil : setting.id }
                .popover(isPresented: isPresented, arrowEdge: .trailing) {
                    Text(setting.description)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(10)
                        .frame(width: 200, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
        }
    }
}

private class SettingsHostView: NSView {
    private var didConfigureWindow = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard !didConfigureWindow, let window else { return }
        didConfigureWindow = true

        // Allow resizing and set initial width
        window.styleMask.insert(.resizable)
        let frame = window.frame
        let newFrame = NSRect(x: frame.midX - 190, y: frame.origin.y, width: 380, height: frame.height)
        window.setFrame(newFrame, display: false)

        applyScrollerStyle()
    }

    /// Re-apply overlay scroller style. Called after every Form recreation
    /// since `.id(formID)` rebuilds the underlying NSScrollView.
    func applyScrollerStyle() {
        guard let window else { return }
        // Deferred — SwiftUI may not have built the new Form's scroll view yet.
        DispatchQueue.main.async {
            guard let scrollView = Self.findScrollView(in: window.contentView) else { return }
            scrollView.scrollerStyle = .overlay
            scrollView.verticalScroller?.alphaValue = 0.3
        }
    }

    private static func findScrollView(in view: NSView?) -> NSScrollView? {
        guard let view else { return nil }
        if let sv = view as? NSScrollView { return sv }
        for sub in view.subviews {
            if let sv = findScrollView(in: sub) { return sv }
        }
        return nil
    }
}

private struct SettingsWindowModifier: NSViewRepresentable {
    /// Changing formID triggers updateNSView so we can re-apply scroller style.
    var formID: UUID

    func makeNSView(context: Context) -> SettingsHostView { SettingsHostView() }

    func updateNSView(_ nsView: SettingsHostView, context: Context) {
        nsView.applyScrollerStyle()
    }
}

#Preview {
    SettingsView()
        .frame(width: 380)
}
