//
//  Setting.swift
//  Deepscape
//

import SwiftUI

enum SettingControl {
    case toggle(default: Bool)
    case integer(default: Int, unit: String, range: ClosedRange<Int>? = nil)
    case picker(default: String, options: [(label: String, value: String)])
    case color(default: String)
}

class Setting: Identifiable {
    let id: String
    let name: String
    let description: String
    let control: SettingControl

    init(key: String, name: String, description: String, control: SettingControl) {
        self.id = key
        self.name = name
        self.description = description
        self.control = control
    }

    var defaultValue: Any {
        switch control {
        case .toggle(let d): return d
        case .integer(let d, _, _): return d
        case .picker(let d, _): return d
        case .color(let d): return d
        }
    }

    // MARK: - Value Accessors

    var boolValue: Bool {
        get { UserDefaults.standard.bool(forKey: id) }
        set { UserDefaults.standard.set(newValue, forKey: id) }
    }

    var intValue: Int {
        get {
            let v = UserDefaults.standard.integer(forKey: id)
            if case .integer(_, _, let range) = control, let range { return v.clamped(to: range) }
            return v
        }
        set {
            var v = newValue
            if case .integer(_, _, let range) = control, let range { v = v.clamped(to: range) }
            UserDefaults.standard.set(v, forKey: id)
        }
    }

    var stringValue: String {
        get { UserDefaults.standard.string(forKey: id) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: id) }
    }

    // MARK: - SwiftUI Bindings

    var boolBinding: Binding<Bool> {
        Binding(get: { self.boolValue }, set: { self.boolValue = $0 })
    }

    var intBinding: Binding<Int> {
        Binding(get: { self.intValue }, set: { self.intValue = $0 })
    }

    var stringBinding: Binding<String> {
        Binding(get: { self.stringValue }, set: { self.stringValue = $0 })
    }

    var colorValue: Color {
        get { Color(hex: stringValue) ?? .blue }
        set { stringValue = newValue.hexString }
    }

    var colorBinding: Binding<Color> {
        Binding(get: { self.colorValue }, set: { self.colorValue = $0 })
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

struct SettingGroup: Identifiable {
    let id: String
    let name: String
    let settings: [Setting]

    init(name: String, settings: [Setting]) {
        self.id = name
        self.name = name
        self.settings = settings
    }
}
