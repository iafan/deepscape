//
//  Tab.swift
//  Deepscape
//
//  Created by Igor Afanasyev on 2/12/26.
//

import Foundation

struct Tab: Identifiable, Hashable {
    let id: UUID
    var title: String
    var app: TabApp
    var url: URL?
    var command: String?
    var sendSequence: [SendStep]?
    var injectScripts: [URL]
    var args: [String: String]
    var configKey: String
    var styleOverride: String?  // nil = inherit, "light", "dark"

    init(id: UUID = UUID(), title: String, app: TabApp = .browser, url: URL? = nil,
         command: String? = nil, sendSequence: [SendStep]? = nil,
         injectScripts: [URL] = [], args: [String: String] = [:], configKey: String = "",
         styleOverride: String? = nil) {
        self.id = id
        self.title = title
        self.app = app
        self.url = url
        self.command = command
        self.sendSequence = sendSequence
        self.injectScripts = injectScripts
        self.args = args
        self.configKey = configKey
        self.styleOverride = styleOverride
    }

    init(id: UUID = UUID(), from config: WindowConfig.TabConfig, configKey: String) {
        self.id = id
        self.title = config.title
        self.app = config.app ?? .browser
        self.url = config.url
        self.command = config.command
        self.sendSequence = config.sendSequence
        self.injectScripts = config.injectScripts ?? []
        self.args = config.args ?? [:]
        self.configKey = configKey
        self.styleOverride = config.style
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    static func == (lhs: Tab, rhs: Tab) -> Bool {
        lhs.id == rhs.id
            && lhs.title == rhs.title
            && lhs.app == rhs.app
            && lhs.url == rhs.url
            && lhs.command == rhs.command
            && lhs.sendSequence == rhs.sendSequence
            && lhs.injectScripts == rhs.injectScripts
            && lhs.args == rhs.args
            && lhs.configKey == rhs.configKey
            && lhs.styleOverride == rhs.styleOverride
    }
}
