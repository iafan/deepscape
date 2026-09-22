//
//  JSPreprocessor.swift
//  Deepscape
//
//  Compile-time-ish stripping of injected content scripts. A script stored under
//  `resources/injected-scripts/<name>/script.js` fences its optional (typically debug-only) code
//  in `//#if <NAME>` … `//#endif` regions; loading it through `strip(_:defines:)` keeps a region
//  only when its `NAME` is defined true, so the code a page receives is a real function of the
//  Swift flags — not a runtime `if (DEBUG)` guard over code that ships regardless. The markers are
//  plain `//` comments, so the source file stays valid, lintable JS on its own.
//
//  See `HintNavigation` for the first consumer and the `Bundle`/`static let` lazy-load pattern,
//  and `docs/internal/injected-scripts.md` for the convention and how to migrate a script.
//

import Foundation

enum JSPreprocessor {
    /// Return `source` with each `//#if <NAME>` … `//#endif` region resolved: kept (its marker
    /// lines removed) when `defines[NAME] == true`, dropped whole otherwise (false or absent).
    /// Regions nest — one inside a stripped region stays stripped regardless of its own flag. An
    /// `//#endif` with no open region is ignored; an unclosed region simply ends at EOF.
    static func strip(_ source: String, defines: [String: Bool]) -> String {
        var out: [String] = []
        // Stack of "emitting?" states, one per open region; the base `true` is the top level. A
        // region ANDs its flag with its parent's state, so nesting can only narrow emission.
        var emit: [Bool] = [true]
        for line in source.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("//#if ") {
                let name = String(trimmed.dropFirst("//#if ".count)).trimmingCharacters(in: .whitespaces)
                emit.append((emit.last ?? true) && (defines[name] ?? false))
            } else if trimmed == "//#endif" {
                if emit.count > 1 { emit.removeLast() }
            } else if emit.last ?? true {
                out.append(line)
            }
        }
        return out.joined(separator: "\n")
    }

    /// Read a file under `resources/injected-scripts/` and strip its `//#if` regions against
    /// `defines`. `relativePath` is the path below that root (e.g. "hint-navigation/script.js" or
    /// "adblock/adblock-common.js"). Returns nil if the file is missing, so callers that assemble
    /// several parts can bail cleanly. With no markers (and/or no defines) the strip is a no-op.
    static func load(_ relativePath: String, defines: [String: Bool] = [:]) -> String? {
        guard let url = Bundle.main.resourceURL?
                .appendingPathComponent("resources/injected-scripts/\(relativePath)"),
              let template = try? String(contentsOf: url, encoding: .utf8) else {
            return nil
        }
        return strip(template, defines: defines)
    }

    /// A single-file script at `resources/injected-scripts/<name>/script.js`, stripped against
    /// `defines`. Returns "" (and logs) if the resource is missing — a script that fails to load
    /// leaves its feature inert rather than crashing.
    static func loadScript(_ name: String, defines: [String: Bool] = [:]) -> String {
        guard let source = load("\(name)/script.js", defines: defines) else {
            sessionLog("JSPreprocessor: failed to load injected script \"\(name)\"")
            return ""
        }
        return source
    }
}
