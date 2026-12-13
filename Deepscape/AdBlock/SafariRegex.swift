//
//  SafariRegex.swift
//  Deepscape
//
//  WebKit's content-blocker regex engine accepts only a restricted subset. Compilation is
//  atomic — a single unsupported `url-filter` fails the *entire* list — so every url-filter
//  must be made compatible or dropped before compiling.
//
//  Determined empirically against WKContentRuleListStore (macOS 26):
//    Supported:   literals, `.` `*` `+` `?`, lazy `*?`/`+?`, `^` `$`, `[...]` / `[^...]`
//                 character classes, `(...)` and `(?:...)` groups, escaped literals (`\.`).
//    NOT supported: alternation `|` ("Disjunctions are not supported yet"),
//                 bounded quantifiers `{n}` `{n,m}` `{n,}` ("Arbitrary atom repetitions"),
//                 shorthand classes `\d` `\w` `\s` ("Character class is not supported"),
//                 lookaround `(?=…)` `(?!…)` `(?<=…)` `(?<!…)`, word boundaries `\b` `\B`.
//
//  Patterns produced by `FilterPatternRegex` only ever use the supported subset, so they
//  pass through unchanged. `/regex/` literals copied verbatim from filter lists are the ones
//  that need this: we substitute the shorthand classes (semantics-preserving) and drop
//  anything still using an unsupported construct.
//

import Foundation

nonisolated enum SafariRegex: Sendable {
    /// Return a WebKit-compatible equivalent of `regex`, or nil if it uses a construct WebKit
    /// cannot compile even after safe substitutions (so the rule must be dropped).
    static func makeCompatible(_ regex: String) -> String? {
        var out = ""
        out.reserveCapacity(regex.count + 8)
        let chars = Array(regex)
        var i = 0
        var classDepth = 0 // >0 while inside a `[...]` character class

        while i < chars.count {
            let c = chars[i]

            if c == "\\", i + 1 < chars.count {
                let n = chars[i + 1]
                switch n {
                case "d", "w", "s":
                    out += shorthand(n, inClass: classDepth > 0)
                case "D", "W", "S":
                    // Negated shorthands can't be expressed inside a character class.
                    if classDepth > 0 { return nil }
                    out += shorthand(n, inClass: false)
                case "b", "B":
                    return nil // word boundary — unsupported
                default:
                    out.append("\\"); out.append(n) // escaped literal — keep
                }
                i += 2
                continue
            }

            switch c {
            case "[":
                classDepth += 1; out.append(c)
            case "]":
                if classDepth > 0 { classDepth -= 1 }; out.append(c)
            case "|" where classDepth == 0:
                return nil // alternation — unsupported
            case "{" where classDepth == 0:
                return nil // bounded quantifier — unsupported
            case "(" where classDepth == 0 && i + 1 < chars.count && chars[i + 1] == "?":
                // `(?:` grouping is fine; `(?=` `(?!` `(?<` lookaround is not.
                let third: Character? = i + 2 < chars.count ? chars[i + 2] : nil
                if third == ":" {
                    out += "(?:"; i += 3; continue
                }
                return nil
            default:
                out.append(c)
            }
            i += 1
        }
        return out
    }

    /// Character-class body (inside `[...]`) or a full class (outside) for a shorthand.
    private static func shorthand(_ c: Character, inClass: Bool) -> String {
        switch c {
        case "d": return inClass ? "0-9" : "[0-9]"
        case "w": return inClass ? "A-Za-z0-9_" : "[A-Za-z0-9_]"
        case "s": return inClass ? " \\t\\n\\r\\f" : "[ \\t\\n\\r\\f]"
        case "D": return "[^0-9]"
        case "W": return "[^A-Za-z0-9_]"
        case "S": return "[^ \\t\\n\\r\\f]"
        default: return String(c)
        }
    }
}
