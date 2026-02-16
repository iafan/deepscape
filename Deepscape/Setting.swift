//
//  Setting.swift
//  Deepscape
//

import SwiftUI

enum SettingControl {
    case toggle(default: Bool)
    case integer(default: Int, unit: String)
    case picker(default: String, options: [(label: String, value: String)])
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
        case .integer(let d, _): return d
        case .picker(let d, _): return d
        }
    }

    // MARK: - Value Accessors

    var boolValue: Bool {
        get { UserDefaults.standard.bool(forKey: id) }
        set { UserDefaults.standard.set(newValue, forKey: id) }
    }

    var intValue: Int {
        get { UserDefaults.standard.integer(forKey: id) }
        set { UserDefaults.standard.set(newValue, forKey: id) }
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
