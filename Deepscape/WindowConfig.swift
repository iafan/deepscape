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
        var injectScripts: [URL]?

        private enum CodingKeys: String, CodingKey {
            case title, url, injectScripts
        }

        init(title: String, url: URL, injectScripts: [URL]? = nil) {
            self.title = title
            self.url = url
            self.injectScripts = injectScripts
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            title = try container.decode(String.self, forKey: .title)
            let urlString = try container.decode(String.self, forKey: .url)
            url = Self.parseURL(urlString)
            if let scriptStrings = try container.decodeIfPresent([String].self, forKey: .injectScripts) {
                injectScripts = scriptStrings.map { Self.parseURL($0) }
            }
        }

        private static func parseURL(_ string: String) -> URL {
            if let parsed = URL(string: string) {
                return parsed
            } else if let encoded = string.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
                      let parsed = URL(string: encoded) {
                return parsed
            }
            return URL(string: string)!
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

    /// Resolves a URL that may be relative to the config directory.
    private static func resolveURL(_ url: URL, configDir: String) -> URL {
        guard url.scheme == nil else { return url }
        let rawPath = url.relativeString.removingPercentEncoding
            ?? url.relativeString
        let absolutePath: String
        if rawPath.hasPrefix("/") {
            absolutePath = rawPath
        } else {
            absolutePath = ((configDir as NSString)
                .appendingPathComponent(rawPath) as NSString)
                .standardizingPath
        }
        return URL(fileURLWithPath: absolutePath)
    }

    /// Resolves relative tab URLs and script paths against the config file's directory.
    mutating func resolveTabURLs(configPath: String) {
        guard let tabs else { return }
        let configDir = (configPath as NSString).deletingLastPathComponent
        self.tabs = tabs.map { tab in
            var resolved = tab
            resolved.url = Self.resolveURL(tab.url, configDir: configDir)
            if let scripts = tab.injectScripts {
                resolved.injectScripts = scripts.map { Self.resolveURL($0, configDir: configDir) }
            }
            return resolved
        }
    }
}