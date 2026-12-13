//
//  ContentBlockerModels.swift
//  Deepscape
//
//  Codable models for WebKit's content-blocker JSON format — the input to
//  `WKContentRuleListStore.compileContentRuleList`. Each entry is a { trigger, action }
//  pair. See https://developer.apple.com/documentation/safariservices/creating-a-content-blocker
//

import Foundation

/// One WebKit content-blocker rule: a trigger (what to match) and an action (what to do).
nonisolated struct CBEntry: Codable, Equatable, Sendable {
    var trigger: CBTrigger
    var action: CBAction
}

/// The match conditions for a rule. `urlFilter` is a regular expression applied to the full
/// request URL — WebKit requires it on every trigger (there is no plain-string match).
nonisolated struct CBTrigger: Codable, Equatable, Sendable {
    /// Regular expression matched against the request URL. `.*` matches everything.
    var urlFilter: String
    /// When true, `urlFilter` is matched case-sensitively (default: case-insensitive).
    var urlFilterIsCaseSensitive: Bool?
    /// Domains the rule applies to (each may be `*`-prefixed to include subdomains).
    var ifDomain: [String]?
    /// Domains the rule is suppressed on.
    var unlessDomain: [String]?
    /// Resource types the rule applies to, e.g. `["script", "image"]`.
    var resourceType: [String]?
    /// `["first-party"]` or `["third-party"]`.
    var loadType: [String]?

    init(urlFilter: String,
         urlFilterIsCaseSensitive: Bool? = nil,
         ifDomain: [String]? = nil,
         unlessDomain: [String]? = nil,
         resourceType: [String]? = nil,
         loadType: [String]? = nil) {
        self.urlFilter = urlFilter
        self.urlFilterIsCaseSensitive = urlFilterIsCaseSensitive
        self.ifDomain = ifDomain
        self.unlessDomain = unlessDomain
        self.resourceType = resourceType
        self.loadType = loadType
    }

    enum CodingKeys: String, CodingKey {
        case urlFilter = "url-filter"
        case urlFilterIsCaseSensitive = "url-filter-is-case-sensitive"
        case ifDomain = "if-domain"
        case unlessDomain = "unless-domain"
        case resourceType = "resource-type"
        case loadType = "load-type"
    }
}

/// What WebKit does when a trigger matches.
nonisolated struct CBAction: Codable, Equatable, Sendable {
    enum ActionType: String, Codable, Sendable {
        case block
        case cssDisplayNone = "css-display-none"
        case ignorePreviousRules = "ignore-previous-rules"
    }

    var type: ActionType
    /// CSS selector for `css-display-none`; nil otherwise.
    var selector: String?

    init(type: ActionType, selector: String? = nil) {
        self.type = type
        self.selector = selector
    }
}

/// WebKit's set of `resource-type` values that a content rule list accepts.
nonisolated enum CBResourceType: Sendable {
    static let document = "document"
    static let image = "image"
    static let styleSheet = "style-sheet"
    static let script = "script"
    static let font = "font"
    static let raw = "raw" // XHR/fetch and other raw loads
    static let svgDocument = "svg-document"
    static let media = "media"
    static let popup = "popup"
    static let ping = "ping"           // hyperlink auditing / sendBeacon pings
    static let websocket = "websocket" // ws:// and wss://
    static let other = "other"

    /// The full set, used to expand negated type options (`~script`) into their complement.
    static let all: [String] = [
        document, image, styleSheet, script, font, raw, svgDocument, media, popup,
        ping, websocket, other,
    ]
}
