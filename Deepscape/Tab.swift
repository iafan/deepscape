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
    var injectScripts: [URL]
    var configKey: String

    init(id: UUID = UUID(), title: String, app: TabApp = .browser, url: URL? = nil,
         command: String? = nil, injectScripts: [URL] = [], configKey: String = "") {
        self.id = id
        self.title = title
        self.app = app
        self.url = url
        self.command = command
        self.injectScripts = injectScripts
        self.configKey = configKey
    }
}
