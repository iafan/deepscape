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

nonisolated enum ParsedRule: Equatable, Sendable {
    case empty
    case comment
    case network(NetworkRule)
    case injected(InjectedRule)
    /// A syntactically recognized rule we cannot represent (unsupported option, non-ASCII
    /// pattern, …). Carries a short reason for diagnostics/stats.
    case unsupported(reason: String)
}

/// A network (request-blocking) rule.
nonisolated struct NetworkRule: Equatable, Sendable {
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

// MARK: - Parser

nonisolated enum FilterRuleParser: Sendable {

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
        "csp", "redirect", "redirect-rule", "removeheader", "replace",
        "cookie", "generichide", "specifichide", "elemhide", "genericblock",
        "inline-script", "inline-font", "empty", "mp4", "stealth", "badfilter", "header",
        "permissions", "method", "to", "from", "ipaddress", "denyallow",
        "cname", "app", "network", "extension",
    ]

    /// Every line of `text` parsed, in order. Lines parse independently, so the text is cut at
    /// line breaks into ranges that are split and parsed on all the cores — a full set of lists
    /// is over 200k lines. Lines break at LF, and a CR before it is dropped, so a list saved with
    /// CRLF endings reads the same.
    static func parseLines(_ text: String) -> [ParsedRule] {
        var text = text
        // The workers read the raw bytes: slicing the shared String instead would have every core
        // retaining one buffer, and contending on its reference count cost more than the parsing.
        return text.withUTF8 { bytes in
            let newline = UInt8(ascii: "\n"), carriageReturn = UInt8(ascii: "\r")
            // Several ranges per core, so a core that finishes early picks up another. Range
            // boundaries sit on newlines; a range's lines are those strictly between its two.
            let cores = ProcessInfo.processInfo.activeProcessorCount
            let wanted = max(1, min(bytes.count / 16_384, cores * 4))
            var ranges: [Range<Int>] = []
            var start = 0
            for k in 1..<wanted {
                let guess = max(start, bytes.count * k / wanted)
                guard let cut = bytes[guess...].firstIndex(of: newline) else { break }
                ranges.append(start..<cut)
                start = cut + 1
            }
            ranges.append(start..<bytes.count)

            var chunks = [[ParsedRule]](repeating: [], count: ranges.count)
            chunks.withUnsafeMutableBufferPointer { output in
                let output = output // each iteration writes only its own slot
                DispatchQueue.concurrentPerform(iterations: ranges.count) { index in
                    let range = ranges[index]
                    var rules: [ParsedRule] = []
                    var lineStart = range.lowerBound
                    while true {
                        let lineEnd = bytes[lineStart..<range.upperBound].firstIndex(of: newline)
                            ?? range.upperBound
                        var contentEnd = lineEnd
                        if contentEnd > lineStart, bytes[contentEnd - 1] == carriageReturn { contentEnd -= 1 }
                        let line = UnsafeBufferPointer(rebasing: bytes[lineStart..<contentEnd])
                        rules.append(parse(String(decoding: line, as: UTF8.self)))
                        if lineEnd == range.upperBound { break }
                        lineStart = lineEnd + 1
                    }
                    output[index] = rules
                }
            }
            return chunks.flatMap { $0 }
        }
    }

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
        // The domain list is everything before the marker, the body everything after.
        guard let (marker, range) = findCosmeticMarker(line) else { return nil }

        let domainPart = String(line[..<range.lowerBound])
        let body = String(line[range.upperBound...]).trimmingCharacters(in: .whitespaces)
        if body.isEmpty { return .comment }

        let (include, exclude) = parseDomainList(domainPart, separator: ",")

        var rule = InjectedRule(kind: .hide, body: body, includeDomains: include, excludeDomains: exclude)

        if marker.contains("@") {
            rule.kind = body.hasPrefix("+js(") ? .scriptletException : .exception
        } else if marker == "#$#" || marker == "#%#" || marker == "#$?#" {
            rule.kind = .style
        } else if marker == "#?#" {
            rule.kind = .procedural
        } else { // "##"
            if body.hasPrefix("+js(") {
                rule.kind = .scriptlet
            } else if mayContainProceduralToken(body),
                      proceduralTokens.contains(where: { body.contains($0) }) {
                rule.kind = .procedural
            } else {
                rule.kind = .hide
            }
        }

        return .injected(rule)
    }

    /// The bytes of each of `cosmeticMarkers`, which all start with `#`.
    private static let cosmeticMarkerBytes = cosmeticMarkers.map { Array($0.utf8) }

    /// The earliest cosmetic marker in `line` and its range; of markers starting at the same
    /// place, the longest. Scans the UTF-8 bytes for `#` (every marker starts with one), which
    /// most lines — network rules — don't contain at all; a string search per marker, on every
    /// line, would take most of a list's parsing time.
    private static func findCosmeticMarker(_ line: String) -> (marker: String, range: Range<String.Index>)? {
        let utf8 = line.utf8
        var from = utf8.startIndex
        while let hash = utf8[from...].firstIndex(of: UInt8(ascii: "#")) {
            var best: Int?
            for (index, bytes) in cosmeticMarkerBytes.enumerated() where utf8[hash...].starts(with: bytes) {
                if best.map({ bytes.count > cosmeticMarkerBytes[$0].count }) ?? true { best = index }
            }
            if let best {
                let end = utf8.index(hash, offsetBy: cosmeticMarkerBytes[best].count)
                return (cosmeticMarkers[best], hash..<end)
            }
            from = utf8.index(after: hash)
        }
        return nil
    }

    /// False when `body` can't hold any of `proceduralTokens` — all of them but `-abp-` contain
    /// a `:` — so the token search is skipped for most plain selectors.
    private static func mayContainProceduralToken(_ body: String) -> Bool {
        body.utf8.contains(UInt8(ascii: ":")) || body.contains("-abp-")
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

        var rewrite: (operation: RequestRewrite.Operation, value: String)?
        if let optionString, !optionString.isEmpty {
            switch applyOptions(optionString, to: &rule, rewrite: &rewrite) {
            case .ok: break
            case .unsupported(let reason): return .unsupported(reason: reason)
            }
        }

        // A non-regex pattern with non-ASCII characters can't be turned into a WebKit
        // url-filter; surface it as unsupported rather than throwing later.
        if !FilterPatternRegex.isRegexLiteral(pattern), pattern.contains(where: { !$0.isASCII }) {
            return .unsupported(reason: "non-ASCII pattern")
        }

        // The injected engine matches regex domains itself; WebKit triggers can't.
        if let rewrite { return requestRewriteRule(line, rule, rewrite.operation, rewrite.value) }
        // A regex exclusion dropped would block on the very sites it exempts. A regex inclusion
        // can go when plain ones remain (the rule then just misses the regex's sites), but not
        // when it's the only one — the rule would turn generic and block everywhere.
        if rule.unlessDomains?.contains(where: isRegexDomain) == true {
            return .unsupported(reason: "regex domain exclusion")
        }
        if let include = rule.ifDomains, include.contains(where: isRegexDomain) {
            let plain = include.filter { !isRegexDomain($0) }
            if plain.isEmpty { return .unsupported(reason: "regex domain") }
            rule.ifDomains = plain
        }
        return .network(rule)
    }

    /// A `$removeparam` / `$uritransform` rule as a tier-2 `requestRewrite`. The engine rewrites
    /// only XHR and fetch() URLs, so a rule that doesn't apply to `xhr` (a document navigation,
    /// a script) is unsupported rather than half-applied.
    private static func requestRewriteRule(_ line: String, _ net: NetworkRule,
                                           _ operation: RequestRewrite.Operation, _ value: String) -> ParsedRule {
        guard let types = net.resourceTypes, types.contains(CBResourceType.raw) else {
            return .unsupported(reason: "option \(operation.rawValue) on non-xhr requests")
        }
        guard let urlRegex = try? FilterPatternRegex.regex(for: net.pattern) else {
            return .unsupported(reason: "non-ASCII pattern")
        }
        let rewrite = RequestRewrite(
            operation: operation,
            value: value,
            urlRegex: urlRegex,
            matchCase: net.matchCase,
            isException: net.isException,
            isImportant: net.isImportant,
            loadType: net.loadType?.first
        )
        return .injected(InjectedRule(
            kind: .requestRewrite,
            body: line,
            includeDomains: net.ifDomains ?? [],
            excludeDomains: net.unlessDomains ?? [],
            rewrite: rewrite
        ))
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

    private static func applyOptions(
        _ optionString: String,
        to rule: inout NetworkRule,
        rewrite: inout (operation: RequestRewrite.Operation, value: String)?
    ) -> OptionResult {
        var positiveTypes: [String] = []
        var negativeTypes: [String] = []

        for rawToken in splitOutsideRegex(optionString, separator: ",") {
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
                if let operation = rewriteOperation(key), !negated {
                    rewrite = (operation, value)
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

            // Bare `removeparam` drops every parameter; a bare `uritransform` only means
            // something on an `@@` exception, where it cancels every transform.
            if !negated, let operation = rewriteOperation(key) {
                rewrite = (operation, "")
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

    /// The rewrite an option names; `urltransform` is uBO's older spelling of `uritransform`.
    private static func rewriteOperation(_ key: String) -> RequestRewrite.Operation? {
        key == "urltransform" ? .uritransform : RequestRewrite.Operation(rawValue: key)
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
    /// A plain domain is lowercased, punycoded when non-ASCII (WebKit accepts only ASCII
    /// domains, and a single non-ASCII one fails the whole list's compile), and `*`-prefixed so
    /// WebKit matches subdomains, matching ABP's domain-and-subdomains semantics. A uBO regex domain
    /// (`/^www\.example[0-9]+\.com$/`) is kept as written — see `isRegexDomain`.
    private static func parseDomainList(_ raw: String, separator: Character) -> (include: [String], exclude: [String]) {
        var include: [String] = []
        var exclude: [String] = []
        for part in splitOutsideRegex(raw, separator: separator) {
            var d = part.trimmingCharacters(in: .whitespaces)
            var excluded = false
            if d.hasPrefix("~") { excluded = true; d = String(d.dropFirst()) }
            if d.isEmpty { continue }
            let entry: String
            if isRegexDomain(d) {
                entry = d
            } else {
                d = d.lowercased()
                if !d.allSatisfy(\.isASCII) {
                    guard let encoded = Punycode.encodeDomain(d) else { continue }
                    d = encoded
                }
                entry = d.hasPrefix("*") ? d : "*" + d
            }
            if excluded { exclude.append(entry) } else { include.append(entry) }
        }
        return (include, exclude)
    }

    /// Whether a domain-list entry is a uBO `/regex/` matched against the hostname. WebKit
    /// triggers can't express one, so it's only honored by the injected engines.
    static func isRegexDomain(_ entry: String) -> Bool {
        entry.count > 2 && entry.hasPrefix("/") && entry.hasSuffix("/")
    }

    /// `text` split at `separator`, except inside a `/regex/` value, which may contain the
    /// separator (`domain=/^(a|b)\.com$/`, `{2,5}`). A regex opens with a `/` at the start of a
    /// segment or right after `~`, `=` or `|`, and closes at an unescaped `/` followed by the end,
    /// the separator or `|`.
    static func splitOutsideRegex(_ text: String, separator: Character) -> [Substring] {
        let chars = Array(text)
        var parts: [Substring] = []
        var start = text.startIndex
        var index = text.startIndex
        var inRegex = false
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if inRegex {
                if c == "\\" {
                    i += 1; index = text.index(after: index)
                } else if c == "/" {
                    let next: Character? = i + 1 < chars.count ? chars[i + 1] : nil
                    if next == nil || next == separator || next == "|" { inRegex = false }
                }
            } else if c == separator {
                parts.append(text[start..<index])
                start = text.index(after: index)
            } else if c == "/" {
                let previous: Character? = i > 0 ? chars[i - 1] : nil
                if previous == nil || previous == separator || previous == "~" || previous == "=" || previous == "|" {
                    inRegex = true
                }
            }
            i += 1
            index = text.index(after: index)
        }
        parts.append(text[start..<index])
        return parts.filter { !$0.isEmpty }
    }

    private static func dedupPreservingOrder(_ items: [String]) -> [String] {
        var seen = Set<String>()
        return items.filter { seen.insert($0).inserted }
    }
}
