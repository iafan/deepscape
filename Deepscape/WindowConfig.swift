//
//  WindowConfig.swift
//  Deepscape
//
//  Created by Igor Afanasyev on 2/12/26.
//

import Foundation

struct WindowConfig: Codable {
    struct TabConfig: Codable {
        var title: String
        var url: URL
    }
    struct WindowFrame: Codable {
        var x: Double?
        var y: Double?
        var width: Double?
        var height: Double?
    }
    var tabs: [TabConfig]?
    var window: WindowFrame?
    var alwaysOnTop: Bool?
    var compactToolbar: Bool?
    var toolbarHidden: Bool?
    var trafficLightsHidden: Bool?
}

extension Notification.Name {
    static let configureCurrentWindow = Notification.Name("configureCurrentWindow")
}
