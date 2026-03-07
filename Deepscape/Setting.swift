//
//  Setting.swift
//  Deepscape
//

import SwiftUI

enum SettingControl {
    case toggle(default: Bool)
    case integer(default: Int, range: ClosedRange<Int>? = nil)
    case string(default: String)
    case color(default: String)
}

class Setting: Identifiable {
    let id: String
    let control: SettingControl

    init(key: String, control: SettingControl) {
        self.id = key
        self.control = control
    }

    var defaultValue: Any {
        switch control {
        case .toggle(let d): return d
        case .integer(let d, _): return d
        case .string(let d): return d
        case .color(let d): return d
        }
    }

    // MARK: - Value Accessors

    var boolValue: Bool {
        get { SettingsStore.shared.bool(forKey: id) }
        set { SettingsStore.shared.set(newValue, forKey: id) }
    }

    var intValue: Int {
        get {
            let v = SettingsStore.shared.integer(forKey: id)
            if case .integer(_, let range) = control, let range { return v.clamped(to: range) }
            return v
        }
        set {
            var v = newValue
            if case .integer(_, let range) = control, let range { v = v.clamped(to: range) }
            SettingsStore.shared.set(v, forKey: id)
        }
    }

    var stringValue: String {
        get { SettingsStore.shared.string(forKey: id) }
        set { SettingsStore.shared.set(newValue, forKey: id) }
    }

    var colorValue: Color {
        get { Color(hex: stringValue) ?? .blue }
        set { stringValue = newValue.hexString }
    }
}

extension Color {
    init?(hex: String) {
        var h = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if h.hasPrefix("#") { h.removeFirst() }
        guard h.count == 6, let int = UInt64(h, radix: 16) else { return nil }
        let r = Double((int >> 16) & 0xFF) / 255
        let g = Double((int >> 8) & 0xFF) / 255
        let b = Double(int & 0xFF) / 255
        self.init(.sRGB, red: r, green: g, blue: b, opacity: 1)
    }

    var hexString: String {
        guard let c = NSColor(self).usingColorSpace(.sRGB) else { return "#000000" }
        let r = Int(round(c.redComponent * 255))
        let g = Int(round(c.greenComponent * 255))
        let b = Int(round(c.blueComponent * 255))
        return String(format: "#%02X%02X%02X", r, g, b)
    }
}

private extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
