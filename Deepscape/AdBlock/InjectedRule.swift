//
//  InjectedRule.swift
//  Deepscape
//
//  The parsed form of the rules the injected-JS engines apply (and of plain element hiding,
//  which can also compile natively). Produced by FilterRuleParser, routed by
//  ContentBlockerConverter, embedded into the page scripts by AdBlockUserScripts.
//

import Foundation

/// How a `$removeparam` / `$uritransform` network rule rewrites a request's URL. WebKit's content
/// blocker can only block or allow, so these rules run in the page-world engine
/// (`adblock-request-rewrite.js`), which reaches only the page's own XHR and fetch() requests —
/// the parser accepts a rewrite rule only when it applies to `xhr`.
nonisolated struct RequestRewrite: Codable, Equatable, Sendable {
    enum Operation: String, Codable, Equatable, Sendable {
        case removeparam
        case uritransform
    }

    var operation: Operation
    /// removeparam: the parameter to drop — a name, `/regex/flags` tested against `name=value`,
    /// either `~`-negated to keep only matches; empty drops every parameter.
    /// uritransform: `/regex/replacement/flags`, applied to the URL's path, query and fragment;
    /// an empty regex means the rule's own pattern.
    var value: String
    /// The rule's URL pattern as a JS regex source (from `FilterPatternRegex`).
    var urlRegex: String
    var matchCase: Bool = false
    /// `@@` — cancels the non-important rules of the same operation and value (any value, when
    /// its own is empty) for matching requests.
    var isException: Bool = false
    var isImportant: Bool = false
    /// "first-party" / "third-party"; nil matches either.
    var loadType: String? = nil
}

/// A rule applied in the page rather than by the network blocker: element hiding, a scriptlet,
/// or a URL rewrite (`requestRewrite`). Plain element hiding still compiles natively (tier 1);
/// everything else runs in the injected-JS engines (tier 2) — `requiresInjectedEngine` decides.
/// `Codable` so tier-2 rules can be serialized into the injected-JS payload and cached
/// to disk between launches. The `Kind` raw values are the exact strings the JS engines
/// switch on, so keep them in sync with `adblock-cosmetic.js`, `adblock-scriptlets.js` and
/// `adblock-request-rewrite.js`.
nonisolated struct InjectedRule: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Equatable, Sendable {
        /// Plain `##` element hiding — representable natively as `css-display-none` (tier 1).
        case hide
        /// `#@#` exception (un-hide) — tier 2 only.
        case exception
        /// Procedural cosmetic (`:has-text`, `:xpath`, `:has`, …) — tier 2 only.
        case procedural
        /// `##+js(...)` scriptlet — tier 2 only.
        case scriptlet
        /// `#@#+js(...)` exception — keeps the scriptlet it names off its domains, or every
        /// scriptlet for `#@#+js()`. Tier 2 only, resolved by `adblock-scriptlet-runner.js`.
        case scriptletException = "scriptlet-exception"
        /// `#$#` / `#%#` CSS/JS injection — tier 2 only.
        case style
        /// `$removeparam` / `$uritransform` network rule (see `RequestRewrite`) — tier 2 only.
        case requestRewrite = "request-rewrite"
    }

    var kind: Kind
    /// CSS selector, procedural selector, or scriptlet invocation body.
    var body: String
    /// Domains the rule applies to, `*`-prefixed (punycoded), or uBO `/regex/` entries matched
    /// against the hostname; empty means generic (all sites).
    var includeDomains: [String] = []
    /// Domains the rule is excluded on, in the same form.
    var excludeDomains: [String] = []
    /// The URL rewrite of a `requestRewrite` rule, whose `body` is the original filter line.
    var rewrite: RequestRewrite? = nil

    /// Whether the rule runs in the page's content world: scriptlets patch the page's own
    /// globals, and request rewrites wrap its XHR / fetch(). Scriptlet exceptions go with the
    /// scriptlets they cancel.
    var runsInPageWorld: Bool { kind == .scriptlet || kind == .scriptletException || kind == .requestRewrite }

    /// True when this rule must be handled by an injected JS engine (tier 2)
    /// rather than a native `css-display-none` entry (tier 1). The single source of truth
    /// for the tier split — used by both the converter and the lazy tier-2 parse.
    ///
    /// Only plain element-hiding maps to tier 1, and only when it doesn't need both an
    /// include and an exclude domain scope (a WebKit content-blocker trigger can't carry
    /// `if-domain` and `unless-domain` at once) and names no regex domain (which a trigger can't
    /// express, and the injected engine matches itself).
    var requiresInjectedEngine: Bool {
        kind != .hide
            || (!includeDomains.isEmpty && !excludeDomains.isEmpty)
            || (includeDomains + excludeDomains).contains(where: FilterRuleParser.isRegexDomain)
    }

    /// Tier decision that also accounts for `#@#` un-hide exceptions present in the same
    /// source. A tier-1 `css-display-none` entry is force-applied by WebKit and can't be
    /// cancelled by a tier-2 exception, so a plain hide whose selector body exactly matches
    /// an exception body must be **promoted to tier 2**, where `adblock-cosmetic.js` resolves
    /// the un-hide (and any `:style()` restyle) per host. Matching is by body-string equality —
    /// exactly how `#@#` cancellation works in uBO — so a promotion is only ever over-inclusive
    /// in the harmless direction: a promoted hide is still applied correctly in tier 2.
    ///
    /// Both conversion paths (`ContentBlockerConverter.convert` and `.tier2Rules`) call
    /// this with the same exception-body set so the full-compile and tier-1-cache-restore
    /// paths can never disagree about what belongs in tier 2.
    func requiresInjectedEngine(exceptionBodies: Set<String>) -> Bool {
        requiresInjectedEngine || (kind == .hide && exceptionBodies.contains(body))
    }
}
