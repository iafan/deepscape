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

        private enum CodingKeys: String, CodingKey {
            case title, url
        }

        init(title: String, url: URL) {
            self.title = title
            self.url = url
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            title = try container.decode(String.self, forKey: .title)
            let urlString = try container.decode(String.self, forKey: .url)
            if let parsed = URL(string: urlString) {
                url = parsed
            } else if let encoded = urlString.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
                      let parsed = URL(string: encoded) {
                url = parsed
            } else {
                throw DecodingError.dataCorruptedError(
                    forKey: .url, in: container,
                    debugDescription: "Invalid URL: \(urlString)")
            }
        }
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

    /// Resolves relative tab URLs against the config file's directory.
    mutating func resolveTabURLs(configPath: String) {
        guard let tabs else { return }
        let configDir = (configPath as NSString).deletingLastPathComponent
        self.tabs = tabs.map { tab in
            guard tab.url.scheme == nil else { return tab }
            let rawPath = tab.url.relativeString.removingPercentEncoding
                ?? tab.url.relativeString
            let absolutePath: String
            if rawPath.hasPrefix("/") {
                absolutePath = rawPath
            } else {
                absolutePath = ((configDir as NSString)
                    .appendingPathComponent(rawPath) as NSString)
                    .standardizingPath
            }
            return TabConfig(title: tab.title, url: URL(fileURLWithPath: absolutePath))
        }
    }
}