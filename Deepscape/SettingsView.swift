//
//  SettingsView.swift
//  Deepscape
//

import SwiftUI

struct SettingsView: View {
    @State private var activePopover: String?

    var body: some View {
        Form {
            ForEach(AppSettings.shared.groups) { group in
                Section(group.name) {
                    ForEach(group.settings) { setting in
                        settingRow(setting)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Deepscape Settings")
        .frame(minWidth: 380)
        .preferredColorScheme(.dark)
        .background(SettingsWindowModifier())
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
            Picker(selection: setting.stringBinding) {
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
    private var didConfigure = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard !didConfigure, let window else { return }
        didConfigure = true

        // Allow resizing and set initial width
        window.styleMask.insert(.resizable)
        let frame = window.frame
        let newFrame = NSRect(x: frame.midX - 190, y: frame.origin.y, width: 380, height: frame.height)
        window.setFrame(newFrame, display: false)

        // Use thin semi-transparent overlay scrollers (deferred — SwiftUI hasn't built the Form yet)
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
    func makeNSView(context: Context) -> SettingsHostView { SettingsHostView() }
    func updateNSView(_ nsView: SettingsHostView, context: Context) {}
}

#Preview {
    SettingsView()
        .frame(width: 380)
}
