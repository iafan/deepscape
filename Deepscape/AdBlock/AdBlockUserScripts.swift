//
//  AdBlockUserScripts.swift
//  Deepscape
//
//  Builds the tier-2 injected-JS WKUserScripts (Phases B & C) from the parsed cosmetic /
//  scriptlet rules. This is the shared plumbing behind both engines: it loads the bundled
//  JS resources, embeds the per-world slice of the rule set as a JSON literal, and stamps
//  the correct content world onto each script.
//
//  Two scripts, two worlds — a hard WebKit boundary, not a stylistic choice:
//    • Cosmetic engine  → an *isolated* content world. It only touches the shared DOM
//      (injects <style>, runs a procedural matcher). Isolation keeps our helpers out of
//      `window` so pages can't see or fingerprint them, and keeps anti-adblock scripts from
//      tampering with the observer.
//    • Scriptlet engine → the *page* content world. Its whole job is to make the page's own
//      code observe patched globals (`set-constant`, `abort-current-script`, …), so it must
//      share the page's `window`. In an isolated world it would patch a `window` the page
//      never sees and do nothing. The request-rewrite engine (`$removeparam` /
//      `$uritransform`) shares this script, since it wraps the page's own XHR and fetch().
//
//  Because the worlds are isolated from each other, each script embeds only the rule slice
//  it needs — no rule data is duplicated across the two.
//

import WebKit

enum AdBlockUserScripts {

    /// The isolated content world the cosmetic engine runs in (shared by every browser tab).
    static let cosmeticWorld = WKContentWorld.world(name: "DeepscapeAdBlockCosmetic")

    /// The page-world script's parts, in order. Request rewriting installs its XHR / fetch()
    /// wrappers first, so they sit innermost: the scriptlets' own wrappers
    /// (json-prune-fetch-response, xml-prune, …) see the URL the page asked for, as they would
    /// under a network-level rewrite.
    /// The scriptlet library and the files that add to its `DS_SCRIPTLETS` registry come next,
    /// and the runner last, so every scriptlet is registered before a rule runs.
    static let pageEngines = [
        "adblock-request-rewrite",
        "adblock-scriptlets",
        "adblock-hls-ad-skip",
        "adblock-scriptlet-runner",
    ]

    /// A cosmetic (isolated-world) + scriptlet (page-world) user script for `rules`, or the
    /// ones that are non-empty. Both are injected at documentStart in all frames.
    static func build(from rules: [InjectedRule]) -> (cosmetic: WKUserScript?, scriptlet: WKUserScript?) {
        let pageRules = rules.filter(\.runsInPageWorld)
        let cosmeticRules = rules.filter { !$0.runsInPageWorld }

        let cosmetic = cosmeticRules.isEmpty ? nil : makeScript(
            engineResources: ["adblock-cosmetic"],
            rules: cosmeticRules,
            world: cosmeticWorld
        )
        let scriptlet = pageRules.isEmpty ? nil : makeScript(
            engineResources: pageEngines,
            rules: pageRules,
            world: .page
        )
        return (cosmetic, scriptlet)
    }

    // MARK: - Assembly

    private static func makeScript(engineResources: [String], rules: [InjectedRule], world: WKContentWorld) -> WKUserScript? {
        let engines = engineResources.compactMap(resource)
        guard let common = resource("adblock-common"),
              engines.count == engineResources.count,
              let rulesJSON = try? encodeRules(rules) else {
            sessionLog("AdBlockUserScripts: failed to build \(engineResources.joined(separator: " + ")) script")
            return nil
        }
        let engine = engines.joined(separator: "\n")

        // One IIFE: shared helpers, the embedded rule slice, then the engines. The JSON is a
        // valid JS literal, so it's assigned directly (not via a template literal that would
        // need escaping).
        let source = """
            (function() {
                "use strict";
                var DS_ADBLOCK_HOST = (typeof location !== "undefined" && location.hostname)
                    ? location.hostname.toLowerCase() : "";
                var DS_ADBLOCK_RULES = \(rulesJSON);
            \(common)
            \(engine)
            })();
            """
        return WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: world)
    }

    /// Encode the rule slice to the compact JSON the JS engines read (`kind`, `body`,
    /// `includeDomains`, `excludeDomains`, and a request rewrite's `rewrite`).
    private static func encodeRules(_ rules: [InjectedRule]) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let data = try encoder.encode(rules)
        return String(decoding: data, as: UTF8.self)
    }

    /// One of the engine's parts from `resources/injected-scripts/adblock/`. These are plain
    /// assembled scripts (no `//#if` debug regions), so `JSPreprocessor.load` just reads the file;
    /// it's the shared reader for the `resources/injected-scripts/` layout.
    private static func resource(_ name: String) -> String? {
        JSPreprocessor.load("adblock/\(name).js")
    }
}
