//
//  WindowConfig.swift
//  Deepscape
//
//  Created by Igor Afanasyev on 2/12/26.
//

import Foundation

enum DimensionValue: Codable, Equatable {
    case points(Double)
    case percent(Double)
    case fraction(Double, Double)

    func resolve(relativeTo screenDimension: Double) -> Double {
        switch self {
        case .points(let v):
            return v
        case .percent(let p):
            return screenDimension * p / 100.0
        case .fraction(let num, let den):
            return screenDimension * num / den
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(Double.self) {
            self = .points(value)
            return
        }
        let str = try container.decode(String.self)
        if str.hasSuffix("%"), let value = Double(str.dropLast()) {
            self = .percent(value)
        } else if let slashIndex = str.firstIndex(of: "/"),
                  let num = Double(str[str.startIndex..<slashIndex]),
                  let den = Double(str[str.index(after: slashIndex)...]),
                  den != 0 {
            self = .fraction(num, den)
        } else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Invalid dimension value: \(str). Expected a number, percentage (e.g. \"50%\"), or fraction (e.g. \"1/3\").")
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .points(let v):
            try container.encode(v)
        case .percent(let p):
            try container.encode("\(p)%")
        case .fraction(let num, let den):
            try container.encode("\(num)/\(den)")
        }
    }
}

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
        var x: DimensionValue?
        var y: DimensionValue?
        var width: DimensionValue?
        var height: DimensionValue?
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