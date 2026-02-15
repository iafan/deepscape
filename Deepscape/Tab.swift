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
    var url: URL
    var injectScripts: [URL] = []
}
