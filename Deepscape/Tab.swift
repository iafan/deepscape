//
//  Tab.swift
//  Deepscape
//
//  Created by Igor Afanasyev on 2/12/26.
//

import Foundation

struct Tab: Identifiable, Hashable {
    let id = UUID()
    var title: String
    var app: TabApp = .browser
    var url: URL?
    var command: String?
    var injectScripts: [URL] = []
}
