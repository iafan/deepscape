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
//      never sees and do nothing.
//
//  Because the worlds are isolated from each other, each script embeds only the rule slice
//  it needs — no rule data is duplicated across the two.
//

import WebKit

enum AdBlockUserScripts {

    /// The isolated content world the cosmetic engine runs in (shared by every browser tab).
    static let cosmeticWorld = WKContentWorld.world(name: "DeepscapeAdBlockCosmetic")

    /// A cosmetic (isolated-world) + scriptlet (page-world) user script for `rules`, or the
    /// ones that are non-empty. Both are injected at documentStart in all frames.
    static func build(from rules: [CosmeticRule]) -> (cosmetic: WKUserScript?, scriptlet: WKUserScript?) {
        // Scriptlets patch page globals; everything else is DOM-only cosmetics.
        let scriptletRules = rules.filter { $0.kind == .scriptlet }
        let cosmeticRules = rules.filter { $0.kind != .scriptlet }

        let cosmetic = cosmeticRules.isEmpty ? nil : makeScript(
            engineResource: "adblock-cosmetic",
            rules: cosmeticRules,
            world: cosmeticWorld
        )
        let scriptlet = scriptletRules.isEmpty ? nil : makeScript(
            engineResource: "adblock-scriptlets",
            rules: scriptletRules,
            world: .page
        )
        return (cosmetic, scriptlet)
    }

    // MARK: - Assembly

    private static func makeScript(engineResource: String, rules: [CosmeticRule], world: WKContentWorld) -> WKUserScript? {
        guard let common = resource("adblock-common"),
              let engine = resource(engineResource),
              let rulesJSON = try? encodeRules(rules) else {
            sessionLog("AdBlockUserScripts: failed to build \(engineResource) script")
            return nil
        }

        // One IIFE: shared helpers, the embedded rule slice, then the engine. The JSON is a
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

    /// Encode the rule slice to the compact JSON the JS engine reads (`kind`, `body`,
    /// `includeDomains`, `excludeDomains`).
    private static func encodeRules(_ rules: [CosmeticRule]) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let data = try encoder.encode(rules)
        return String(decoding: data, as: UTF8.self)
    }

    /// One of the engine's parts from `resources/injected-scripts/adblock/`. These are plain
    /// assembled scripts (no `//#if` debug regions), so `JSPreprocessor.load` just reads the file;
    /// it's the shared reader for the `resources/injected-scripts/` layout (see
    /// `docs/internal/injected-scripts.md`).
    private static func resource(_ name: String) -> String? {
        JSPreprocessor.load("adblock/\(name).js")
    }
}
