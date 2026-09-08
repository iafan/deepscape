//
//  FilterRuleParser.swift
//  Deepscape
//
//  Parses a single Adblock Plus / uBlock Origin / EasyList filter line into a structured
//  rule. Pure and WebKit-free so it can be unit-tested in isolation. The converter
//  (`ContentBlockerConverter`) turns these into WebKit content-blocker entries (tier 1) or
//  routes them to the injected-JS engine (tier 2).
//

import Foundation

// MARK: - Parsed rule model

enum ParsedRule: Equatable, Sendable {
    case empty
    case comment
    case network(NetworkRule)
    case cosmetic(CosmeticRule)
    /// A syntactically recognized rule we cannot represent (unsupported option, non-ASCII
    /// pattern, …). Carries a short reason for diagnostics/stats.
    case unsupported(reason: String)
}

/// A network (request-blocking) rule.
struct NetworkRule: Equatable, Sendable {
    /// The URL pattern (before `$options`), without a leading `@@`.
    var pattern: String
    /// `@@` exception rule — whitelists matching requests (`ignore-previous-rules`).
    var isException: Bool = false
    /// `$important` — overrides exceptions.
    var isImportant: Bool = false
    /// `$match-case`.
    var matchCase: Bool = false
    /// WebKit `resource-type` values; nil means "all types".
    var resourceTypes: [String]? = nil
    /// `["first-party"]` / `["third-party"]`; nil means either.
    var loadType: [String]? = nil
    /// `$domain=` includes, `*`-prefixed for WebKit subdomain matching.
    var ifDomains: [String]? = nil
    /// `$domain=~…` excludes, `*`-prefixed.
    var unlessDomains: [String]? = nil
}

/// A cosmetic (element-hiding / scriptlet) rule. `kind` selects the handling tier.
/// `Codable` so tier-2 rules can be serialized into the injected-JS payload and cached
/// to disk between launches. The `Kind` raw values are the exact strings the JS engine
/// switches on, so keep them in sync with `adblock-cosmetic.js` / `adblock-scriptlets.js`.
struct CosmeticRule: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Equatable, Sendable {
        /// Plain `##` element hiding — representable natively as `css-display-none` (tier 1).
        case hide
        /// `#@#` exception (un-hide) — tier 2 only.
        case exception
        /// Procedural cosmetic (`:has-text`, `:xpath`, `:has`, …) — tier 2 only.
        case procedural
        /// `##+js(...)` scriptlet — tier 2 only.
        case scriptlet
        /// `#$#` / `#%#` CSS/JS injection — tier 2 only.
        case style
    }

    var kind: Kind
    /// CSS selector, procedural selector, or scriptlet invocation body.
    var body: String
    /// Domains the rule applies to, `*`-prefixed; empty means generic (all sites).
    var includeDomains: [String] = []
    /// Domains the rule is excluded on, `*`-prefixed.
    var excludeDomains: [String] = []

    /// True when this cosmetic rule must be handled by the injected JS engine (tier 2)
    /// rather than a native `css-display-none` entry (tier 1). The single source of truth
    /// for the tier split — used by both the converter and the lazy tier-2 parse.
    ///
    /// Only plain element-hiding maps to tier 1, and only when it doesn't need both an
    /// include and an exclude domain scope (a WebKit content-blocker trigger can't carry
    /// `if-domain` and `unless-domain` at once).
    var requiresInjectedEngine: Bool {
        kind != .hide || (!includeDomains.isEmpty && !excludeDomains.isEmpty)
    }

    /// Tier decision that also accounts for `#@#` un-hide exceptions present in the same
    /// source. A tier-1 `css-display-none` entry is force-applied by WebKit and can't be
    /// cancelled by a tier-2 exception, so a plain hide whose selector body exactly matches
    /// an exception body must be **promoted to tier 2**, where `adblock-cosmetic.js` resolves
    /// the un-hide (and any `:style()` restyle) per host. Matching is by body-string equality —
    /// exactly how `#@#` cancellation works in uBO — so a promotion is only ever over-inclusive
    /// in the harmless direction: a promoted hide is still applied correctly in tier 2.
    ///
    /// Both conversion paths (`ContentBlockerConverter.convert` and `.tier2Cosmetics`) call
    /// this with the same exception-body set so the full-compile and tier-1-cache-restore
    /// paths can never disagree about what belongs in tier 2.
    func requiresInjectedEngine(exceptionBodies: Set<String>) -> Bool {
        requiresInjectedEngine || (kind == .hide && exceptionBodies.contains(body))
    }
}

// MARK: - Parser

enum FilterRuleParser: Sendable {

    /// Cosmetic separators, longest/most-specific first so a marker like `#@?#` is matched
    /// before `##`.
    private static let cosmeticMarkers = [
        "#@$?#", "#@?#", "#@$#", "#@%#", "#$?#", "#%#", "#$#", "#?#", "#@#", "##",
    ]

    /// Tokens whose presence in a `##` selector makes it procedural (tier 2). `:has()` is
    /// included deliberately: even though it is now valid CSS, its acceptance inside a
    /// content-blocker `css-display-none` selector is not guaranteed across WebKit versions,
    /// and one rejected selector fails the whole compiled list — so we route it to JS.
    private static let proceduralTokens = [
        ":has(", ":has-text(", ":matches-css", ":matches-attr(", ":matches-path(",
        ":matches-media(", ":xpath(", ":contains(", ":min-text-length(", ":upward(",
        ":nth-ancestor(", ":watch-attr(", ":remove(", ":style(", ":if(", ":if-not(",
        "-abp-",
    ]

    /// Network options we recognize but cannot express in a WebKit content rule list.
    private static let unsupportedOptions: Set<String> = [
        "csp", "redirect", "redirect-rule", "removeparam", "removeheader", "replace",
        "cookie", "generichide", "specifichide", "elemhide", "genericblock",
        "inline-script", "inline-font", "empty", "mp4", "stealth", "badfilter", "header",
        "permissions", "urltransform", "method", "to", "from", "ipaddress", "denyallow",
        "cname", "app", "network", "extension",
    ]

    static func parse(_ rawLine: String) -> ParsedRule {
        let line = rawLine.trimmingCharacters(in: .whitespaces)
        if line.isEmpty { return .empty }
        // Comments: `!` … and the `[Adblock Plus 2.0]` header line.
        if line.hasPrefix("!") || line.hasPrefix("[") { return .comment }

        if let cosmetic = parseCosmetic(line) { return cosmetic }
        return parseNetwork(line)
    }

    // MARK: Cosmetic

    private static func parseCosmetic(_ line: String) -> ParsedRule? {
        // Find the earliest cosmetic marker; among markers at the same position pick the
        // longest. The domain list is everything before it, the body everything after.
        var best: (marker: String, range: Range<String.Index>)?
        for marker in cosmeticMarkers {
            guard let range = line.range(of: marker) else { continue }
            if let current = best {
                if range.lowerBound < current.range.lowerBound ||
                    (range.lowerBound == current.range.lowerBound && marker.count > current.marker.count) {
                    best = (marker, range)
                }
            } else {
                best = (marker, range)
            }
        }
        guard let (marker, range) = best else { return nil }

        let domainPart = String(line[..<range.lowerBound])
        let body = String(line[range.upperBound...]).trimmingCharacters(in: .whitespaces)
        if body.isEmpty { return .comment }

        let (include, exclude) = parseDomainList(domainPart, separator: ",")

        var rule = CosmeticRule(kind: .hide, body: body, includeDomains: include, excludeDomains: exclude)

        if marker.contains("@") {
            rule.kind = .exception
        } else if marker == "#$#" || marker == "#%#" || marker == "#$?#" {
            rule.kind = .style
        } else if marker == "#?#" {
            rule.kind = .procedural
        } else { // "##"
            if body.hasPrefix("+js(") {
                rule.kind = .scriptlet
            } else if proceduralTokens.contains(where: { body.contains($0) }) {
                rule.kind = .procedural
            } else {
                rule.kind = .hide
            }
        }

        return .cosmetic(rule)
    }

    // MARK: Network

    private static func parseNetwork(_ line: String) -> ParsedRule {
        var body = line
        var rule = NetworkRule(pattern: "")

        if body.hasPrefix("@@") {
            rule.isException = true
            body = String(body.dropFirst(2))
        }

        let (pattern, optionString) = splitPatternAndOptions(body)
        rule.pattern = pattern

        if let optionString, !optionString.isEmpty {
            switch applyOptions(optionString, to: &rule) {
            case .ok: break
            case .unsupported(let reason): return .unsupported(reason: reason)
            }
        }

        // A non-regex pattern with non-ASCII characters can't be turned into a WebKit
        // url-filter; surface it as unsupported rather than throwing later.
        if !FilterPatternRegex.isRegexLiteral(pattern), pattern.contains(where: { !$0.isASCII }) {
            return .unsupported(reason: "non-ASCII pattern")
        }

        return .network(rule)
    }

    /// Split a network rule body into its URL pattern and its `$options` string.
    /// Handles `/regex/` patterns, where the separating `$` must come after the closing `/`.
    private static func splitPatternAndOptions(_ body: String) -> (pattern: String, options: String?) {
        let chars = Array(body)
        // A `/regex/` literal only when a leading `/` has a matching closing `/` that ends
        // the pattern (final char) or is immediately followed by `$options`. A leading `/`
        // without such a terminator is an ordinary path-anchored pattern (e.g. `/ads^`), so
        // it falls through to normal `$` splitting.
        if chars.first == "/" {
            var i = 1
            while i < chars.count {
                if chars[i] == "\\" { i += 2; continue }
                if chars[i] == "/" {
                    if i == chars.count - 1 {
                        return (body, nil) // /regex/
                    }
                    if chars[i + 1] == "$" {
                        return (String(chars[0...i]), String(chars[(i + 2)...])) // /regex/$options
                    }
                    break // closing slash not a terminator → not a regex literal
                }
                i += 1
            }
        }
        // Normal pattern: options begin at the first `$`.
        if let idx = body.firstIndex(of: "$") {
            let pattern = String(body[..<idx])
            let options = String(body[body.index(after: idx)...])
            return (pattern, options)
        }
        return (body, nil)
    }

    private enum OptionResult: Sendable {
        case ok
        case unsupported(reason: String)
    }

    private static func applyOptions(_ optionString: String, to rule: inout NetworkRule) -> OptionResult {
        var positiveTypes: [String] = []
        var negativeTypes: [String] = []

        for rawToken in optionString.split(separator: ",", omittingEmptySubsequences: true) {
            var token = rawToken.trimmingCharacters(in: .whitespaces)
            if token.isEmpty { continue }

            var negated = false
            if token.hasPrefix("~") {
                negated = true
                token = String(token.dropFirst())
            }

            // `key=value` options.
            if let eq = token.firstIndex(of: "=") {
                let key = String(token[..<eq]).lowercased()
                let value = String(token[token.index(after: eq)...])
                if key == "domain" {
                    let (include, exclude) = parseDomainList(value, separator: "|")
                    if !include.isEmpty { rule.ifDomains = include }
                    if !exclude.isEmpty { rule.unlessDomains = exclude }
                    continue
                }
                if unsupportedOptions.contains(key) {
                    return .unsupported(reason: "option \(key)=")
                }
                return .unsupported(reason: "option \(key)=")
            }

            let key = token.lowercased()

            // Resource-type options.
            if let mapped = Self.resourceTypeMap[key] {
                guard let webkitType = mapped else {
                    return .unsupported(reason: "resource type \(key)")
                }
                if negated { negativeTypes.append(webkitType) } else { positiveTypes.append(webkitType) }
                continue
            }

            switch key {
            case "third-party", "3p":
                rule.loadType = negated ? ["first-party"] : ["third-party"]
            case "first-party", "1p", "strict1p":
                rule.loadType = negated ? ["third-party"] : ["first-party"]
            case "strict3p":
                rule.loadType = ["third-party"]
            case "match-case":
                rule.matchCase = true
            case "important":
                rule.isImportant = true
            case "all":
                break // applies to all types — no restriction
            default:
                if unsupportedOptions.contains(key) {
                    return .unsupported(reason: "option \(key)")
                }
                return .unsupported(reason: "option \(key)")
            }
        }

        // Positive types win; otherwise a negated set means "all but these".
        if !positiveTypes.isEmpty {
            rule.resourceTypes = dedupPreservingOrder(positiveTypes)
        } else if !negativeTypes.isEmpty {
            let excluded = Set(negativeTypes)
            rule.resourceTypes = CBResourceType.all.filter { !excluded.contains($0) }
        }

        return .ok
    }

    /// ABP option name → WebKit `resource-type`. A `nil` value means the type is recognized
    /// but has no WebKit equivalent, so a rule restricted solely to it is unsupported.
    private static let resourceTypeMap: [String: String?] = [
        "script": CBResourceType.script,
        "image": CBResourceType.image,
        "stylesheet": CBResourceType.styleSheet,
        "css": CBResourceType.styleSheet,
        "font": CBResourceType.font,
        "media": CBResourceType.media,
        "xmlhttprequest": CBResourceType.raw, // raw = XHR/fetch
        "xhr": CBResourceType.raw,
        "ping": CBResourceType.ping,          // hyperlink auditing / sendBeacon only
        "beacon": CBResourceType.ping,
        "other": CBResourceType.other,
        "websocket": CBResourceType.websocket,
        "subdocument": CBResourceType.document,
        "frame": CBResourceType.document,
        "document": CBResourceType.document,
        "doc": CBResourceType.document,
        "popup": CBResourceType.popup,
        "image-slice": nil,
        "object": nil,
        "object-subrequest": nil,
        "webrtc": nil,
    ]

    // MARK: Helpers

    /// Parse a domain list (`sep`-separated). `~domain` entries go to the exclude list.
    /// Every returned domain is lowercased and `*`-prefixed so WebKit matches subdomains,
    /// matching ABP's domain-and-subdomains semantics.
    private static func parseDomainList(_ raw: String, separator: Character) -> (include: [String], exclude: [String]) {
        var include: [String] = []
        var exclude: [String] = []
        for part in raw.split(separator: separator, omittingEmptySubsequences: true) {
            var d = part.trimmingCharacters(in: .whitespaces).lowercased()
            if d.isEmpty { continue }
            var excluded = false
            if d.hasPrefix("~") { excluded = true; d = String(d.dropFirst()) }
            if d.isEmpty { continue }
            let prefixed = d.hasPrefix("*") ? d : "*" + d
            if excluded { exclude.append(prefixed) } else { include.append(prefixed) }
        }
        return (include, exclude)
    }

    private static func dedupPreservingOrder(_ items: [String]) -> [String] {
        var seen = Set<String>()
        return items.filter { seen.insert($0).inserted }
    }
}
