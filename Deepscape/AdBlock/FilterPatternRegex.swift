//
//  FilterPatternRegex.swift
//  Deepscape
//
//  Translates an Adblock Plus / uBlock Origin network-rule *pattern* into the regular
//  expression WebKit's content blocker expects in `url-filter`.
//
//  WebKit's url-filter is a required regex with a restricted engine: no lookahead,
//  lookbehind, or backreferences (ABP network syntax needs none). We only *emit* the
//  string — WebKit compiles it to a DFA. The translation mirrors the algorithm Apple
//  recommends (https://webkit.org/blog/4062/targeting-domains-with-content-blockers/),
//  re-implemented here (reference: AdGuard SafariConverterLib `SimpleRegex.swift`).
//

import Foundation

nonisolated enum FilterPatternRegex: Sendable {
    /// `||` start marker → domain anchor. Apple's recommended domain-targeting regex.
    private static let regexStartUrl = #"^[^:]+://+([^:/]+\.)?"#
    /// `^` separator, general case.
    private static let regexSeparator = "[/:&?]"
    /// `^` separator at end of pattern — the end of the address also counts as a separator.
    private static let regexEndSeparator = "[/:&?]?"
    /// `^` separator right after a `||` domain anchor.
    private static let regexDomainSeparator = "[/:]"
    /// `*` wildcard.
    private static let regexAny = ".*"

    /// Characters that are literal in ABP patterns but special in regex, so they get escaped.
    /// (`*`, `|`, `^` are ABP metacharacters handled separately; `/` is literal in WebKit's
    /// regex and left unescaped, but still ends the domain-separator context.)
    private static let escaped: Set<Character> = [
        ".", "+", "?", "$", "{", "}", "(", ")", "[", "]", "\\",
    ]

    enum PatternError: Error, Equatable, Sendable {
        case nonASCII
    }

    /// Convert an ABP network-rule pattern (the part before `$options`, without a leading
    /// `@@`) into a WebKit `url-filter` regex.
    ///
    /// A `/regex/` literal pattern is passed through unchanged (see `isRegexLiteral`).
    /// Throws `PatternError.nonASCII` for patterns WebKit cannot match on.
    static func regex(for pattern: String) throws -> String {
        if let inner = regexLiteralBody(pattern) {
            return inner
        }
        if pattern.isEmpty || pattern == "||" || pattern == "|" || pattern == "*" {
            return regexAny
        }

        let chars = Array(pattern)
        var result = ""
        result.reserveCapacity(chars.count * 2)
        // True while the next `^` should use the domain separator — set right after a `||`
        // anchor and cleared by any non-`.` special character or a `:`.
        var useDomainSeparator = false
        var i = 0

        while i < chars.count {
            let c = chars[i]
            let isLast = (i == chars.count - 1)

            if !c.isASCII {
                throw PatternError.nonASCII
            }

            if escaped.contains(c) {
                result.append("\\")
                result.append(c)
                if c != "." { useDomainSeparator = false }
            } else if c == "|" {
                let next: Character? = isLast ? nil : chars[i + 1]
                if i == 0 {
                    if next == "|" {
                        // `||` start marker.
                        result += regexStartUrl
                        useDomainSeparator = true
                        i += 1 // consume the second `|`
                    } else {
                        result += "^" // `|` start anchor
                    }
                } else if next == nil {
                    result += "$" // `|` end anchor
                } else {
                    result += "\\|" // literal `|` mid-pattern
                }
            } else if c == "^" {
                if useDomainSeparator {
                    result += regexDomainSeparator
                    useDomainSeparator = false
                } else if isLast {
                    result += regexEndSeparator
                } else {
                    result += regexSeparator
                }
            } else if c == "*" {
                result += regexAny
                useDomainSeparator = false
            } else if c == "/" {
                // Literal in WebKit's regex, but it moves us past the domain into the path,
                // so a following `^` uses the general separator, not the domain one.
                result.append("/")
                useDomainSeparator = false
            } else {
                if c == ":" { useDomainSeparator = false }
                result.append(c)
            }

            i += 1
        }

        return result
    }

    /// The host a `||host^…` pattern is limited to — it matches only requests to that host or
    /// its subdomains — lowercased, or nil when the pattern can match other hosts too. The host
    /// must be followed by a separator (`^`, `/`, `:`, `?`) or an end anchor: `||example.com`
    /// alone, or followed by `*`, also matches `example.community`.
    static func anchoredHost(_ pattern: String) -> String? {
        guard pattern.hasPrefix("||") else { return nil }
        let rest = pattern.utf8.dropFirst(2)
        guard let hostEnd = rest.firstIndex(where: { !isHostByte($0) }) else { return nil }
        let next = Character(Unicode.Scalar(pattern.utf8[hostEnd]))
        let isEndAnchor = next == "|" && pattern.utf8.index(after: hostEnd) == pattern.utf8.endIndex
        guard isEndAnchor || "^/:?".contains(next) else { return nil }
        let host = String(pattern[rest.startIndex..<hostEnd]).lowercased()
        guard !host.isEmpty, !host.hasPrefix("."), !host.hasSuffix(".") else { return nil }
        return host
    }

    private static func isHostByte(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
             UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "."), UInt8(ascii: "-"), UInt8(ascii: "_"):
            return true
        default:
            return false
        }
    }

    /// True when `pattern` is a `/regex/` literal.
    static func isRegexLiteral(_ pattern: String) -> Bool {
        pattern.count > 2 && pattern.hasPrefix("/") && pattern.hasSuffix("/")
    }

    /// The inner regex of a `/regex/` literal, or nil if `pattern` is not one.
    private static func regexLiteralBody(_ pattern: String) -> String? {
        guard isRegexLiteral(pattern) else { return nil }
        return String(pattern.dropFirst().dropLast())
    }
}
