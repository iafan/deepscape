//
//  Setting.swift
//  Deepscape
//

import SwiftUI

class Setting: Identifiable {
    let id: String

    init(key: String) {
        self.id = key
    }

    // MARK: - Value Accessors

    var boolValue: Bool {
        get { SettingsStore.shared.bool(forKey: id) }
        set { SettingsStore.shared.set(newValue, forKey: id) }
    }

    var intValue: Int {
        get { SettingsStore.shared.integer(forKey: id) }
        set { SettingsStore.shared.set(newValue, forKey: id) }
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
        return String(format: "#%02x%02x%02x", r, g, b)
    }
}
