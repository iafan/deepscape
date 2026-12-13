//
//  ContentBlockerConverter.swift
//  Deepscape
//
//  Turns parsed filter rules into WebKit content-blocker entries (tier 1) and collects the
//  rules that need the injected-JS engine instead (tier 2). Pure and WebKit-free.
//

import Foundation

nonisolated struct ConversionStats: Equatable, Sendable {
    var totalLines = 0
    var comments = 0
    var blank = 0
    var networkBlock = 0
    var networkException = 0
    var cosmeticTier1 = 0   // element-hiding rules emitted as css-display-none
    var tier2 = 0           // procedural / scriptlet / style / exception / rewrite → JS engines
    var unsupported = 0
    var errors = 0          // pattern → regex conversion failures
}

nonisolated struct ConversionResult: Sendable {
    /// Network `block` rules (dense, real `urlFilter` patterns), split across block lists by
    /// `BlockListPlanner`.
    var blockEntries: [CBEntry]
    /// Each of `blockEntries`' anchored host (`FilterPatternRegex.anchoredHost`), or nil.
    var blockHosts: [String?]
    /// `css-display-none` element-hiding rules. Each has a `.*` `urlFilter`, which is far more
    /// NFA-expensive to compile than a real pattern, so these go into their **own** lists —
    /// never sharing a compile budget with the network rules (which tipped the hide-heavy tail
    /// chunks over WebKit's NFA ceiling and made them silently fail to compile). They carry no
    /// exceptions: `ignore-previous-rules` exceptions whitelist network requests, not hides.
    var hideEntries: [CBEntry]
    /// `@@` exceptions (`ignore-previous-rules`). One only cancels earlier rules in its own
    /// list, so `BlockListPlanner` puts each in every list holding a block it could cancel.
    var exceptionEntries: [CBEntry]
    /// Each of `exceptionEntries`' anchored host, or nil.
    var exceptionHosts: [String?]
    /// `$important` blocks, which no exception may cancel.
    var importantEntries: [CBEntry]
    /// Rules for the injected-JS engines: cosmetic, scriptlet and request-rewrite.
    var tier2Rules: [InjectedRule]
    var stats: ConversionStats

    /// All entries as one list, in application order (WebKit applies entries top to bottom,
    /// last match wins): blocks, hides, exceptions, then `$important` blocks to override them —
    /// for single-list use and tests.
    var entries: [CBEntry] { blockEntries + hideEntries + exceptionEntries + importantEntries }
}

nonisolated enum ContentBlockerConverter: Sendable {

    /// Cap on selectors joined into a single `css-display-none` entry, so one giant selector
    /// can't trip a WebKit selector-length limit.
    private static let maxSelectorsPerEntry = 2000

    /// Convert already-parsed rules. Combines element-hiding selectors that share the same
    /// domain scope into few `css-display-none` entries.
    static func convert(_ rules: [ParsedRule]) -> ConversionResult {
        var stats = ConversionStats()
        var network = NetworkEntries()
        var tier2: [InjectedRule] = []

        // Pre-scan: collect every `#@#` un-hide exception body so a plain hide with a matching
        // body is routed to tier 2 instead of an uncancellable tier-1 css-display-none entry
        // (see `InjectedRule.requiresInjectedEngine(exceptionBodies:)`).
        let exceptionBodies = Self.exceptionBodies(in: rules)

        // Element-hiding selectors grouped by domain scope (preserving first-seen order).
        var hideGroupOrder: [HideKey] = []
        var hideGroups: [HideKey: [String]] = [:]

        let urlFilters = networkURLFilters(rules)
        for (index, rule) in rules.enumerated() {
            stats.totalLines += 1
            switch rule {
            case .empty:
                stats.blank += 1
            case .comment:
                stats.comments += 1
            case .unsupported:
                stats.unsupported += 1
            case .network(let net):
                convertNetwork(net, urlFilter: urlFilters[index], into: &network, stats: &stats)
            case .injected(let cos):
                convertInjected(cos, exceptionBodies: exceptionBodies,
                                hideGroupOrder: &hideGroupOrder, hideGroups: &hideGroups,
                                tier2: &tier2, stats: &stats)
            }
        }

        // Build css-display-none entries from the grouped selectors.
        var hideEntries: [CBEntry] = []
        for key in hideGroupOrder {
            guard let selectors = hideGroups[key] else { continue }
            for chunk in stride(from: 0, to: selectors.count, by: maxSelectorsPerEntry) {
                let slice = selectors[chunk..<min(chunk + maxSelectorsPerEntry, selectors.count)]
                let trigger = CBTrigger(
                    urlFilter: ".*",
                    ifDomain: key.ifDomains.isEmpty ? nil : key.ifDomains,
                    unlessDomain: key.unlessDomains.isEmpty ? nil : key.unlessDomains
                )
                hideEntries.append(CBEntry(
                    trigger: trigger,
                    action: CBAction(type: .cssDisplayNone, selector: slice.joined(separator: ", "))
                ))
            }
        }

        return ConversionResult(
            blockEntries: network.blocks,
            blockHosts: network.blockHosts,
            hideEntries: hideEntries,
            exceptionEntries: network.exceptions,
            exceptionHosts: network.exceptionHosts,
            importantEntries: network.important,
            tier2Rules: tier2,
            stats: stats
        )
    }

    /// Convert a whole filter list from text in one call.
    static func convert(text: String) -> ConversionResult {
        convert(FilterRuleParser.parseLines(text))
    }

    /// Extract only the tier-2 rules (procedural / scriptlet / style / exception / request
    /// rewrite / dual-scoped hides) from filter text, skipping all the network-rule regex
    /// conversion.
    /// Much cheaper than a full `convert` — used to repopulate the injected-JS engine on a
    /// tier-1 cache hit without recompiling anything. Shares `requiresInjectedEngine` with
    /// `convert`, so the two can never disagree about what belongs in tier 2.
    static func tier2Rules(text: String) -> [InjectedRule] {
        let injected = FilterRuleParser.parseLines(text).compactMap { rule -> InjectedRule? in
            if case .injected(let cos) = rule { return cos }
            return nil
        }
        // Mirror `convert`'s two-pass exception-body pre-scan so both paths route the same
        // hides to tier 2 (see the invariant in `requiresInjectedEngine(exceptionBodies:)`).
        let exceptionBodies = Set(injected.lazy.filter { $0.kind == .exception }.map { $0.body })
        return injected.filter { $0.requiresInjectedEngine(exceptionBodies: exceptionBodies) }
    }

    /// Collect the selector bodies of all `#@#` un-hide exceptions in `rules`. A plain hide
    /// with a matching body is promoted from tier 1 to tier 2 (see `convertInjected`).
    private static func exceptionBodies(in rules: [ParsedRule]) -> Set<String> {
        var bodies = Set<String>()
        for rule in rules {
            if case .injected(let cos) = rule, cos.kind == .exception { bodies.insert(cos.body) }
        }
        return bodies
    }

    /// Encode entries to the JSON string WebKit's compiler consumes.
    static func json(for entries: [CBEntry]) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let data = try encoder.encode(entries)
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: - Network

    /// Each network rule's WebKit `url-filter` (nil for any other rule, or for a pattern that
    /// can't become one), aligned with `rules`. Building the regex is most of a conversion's
    /// work and independent per rule, so it's spread across the cores.
    private static func networkURLFilters(_ rules: [ParsedRule]) -> [String?] {
        var filters = [String?](repeating: nil, count: rules.count)
        let chunkCount = min(rules.count, ProcessInfo.processInfo.activeProcessorCount * 4)
        guard chunkCount > 0 else { return filters }
        let chunkSize = (rules.count + chunkCount - 1) / chunkCount
        filters.withUnsafeMutableBufferPointer { buffer in
            let output = buffer // each iteration writes only its own range
            DispatchQueue.concurrentPerform(iterations: chunkCount) { chunk in
                let lower = chunk * chunkSize
                for index in lower..<min(lower + chunkSize, rules.count) {
                    guard case .network(let net) = rules[index] else { continue }
                    output[index] = urlFilter(for: net.pattern)
                }
            }
        }
        return filters
    }

    /// The WebKit `url-filter` for a network pattern, or nil when it has none: a pattern that
    /// can't be translated, or a `/regex/` literal using a construct WebKit's regex engine
    /// lacks (alternation, `{n}` quantifiers, …) — one bad url-filter fails the whole list.
    private static func urlFilter(for pattern: String) -> String? {
        guard let raw = try? FilterPatternRegex.regex(for: pattern) else { return nil }
        return SafariRegex.makeCompatible(raw)
    }

    /// The network entries of a conversion, by role (see `ConversionResult`).
    private struct NetworkEntries {
        var blocks: [CBEntry] = []
        var blockHosts: [String?] = []
        var exceptions: [CBEntry] = []
        var exceptionHosts: [String?] = []
        var important: [CBEntry] = []
    }

    private static func convertNetwork(_ net: NetworkRule,
                                       urlFilter: String?,
                                       into network: inout NetworkEntries,
                                       stats: inout ConversionStats) {
        guard let urlFilter else {
            stats.errors += 1
            return
        }

        // WebKit forbids if-domain and unless-domain on the same trigger. Prefer includes.
        let ifDomains = net.ifDomains
        let unlessDomains = ifDomains != nil ? nil : net.unlessDomains

        let trigger = CBTrigger(
            urlFilter: urlFilter,
            urlFilterIsCaseSensitive: net.matchCase ? true : nil,
            ifDomain: ifDomains,
            unlessDomain: unlessDomains,
            resourceType: net.resourceTypes,
            loadType: net.loadType
        )

        if net.isException {
            network.exceptions.append(CBEntry(trigger: trigger, action: CBAction(type: .ignorePreviousRules)))
            network.exceptionHosts.append(FilterPatternRegex.anchoredHost(net.pattern))
            stats.networkException += 1
        } else {
            let entry = CBEntry(trigger: trigger, action: CBAction(type: .block))
            if net.isImportant {
                network.important.append(entry)
            } else {
                network.blocks.append(entry)
                network.blockHosts.append(FilterPatternRegex.anchoredHost(net.pattern))
            }
            stats.networkBlock += 1
        }
    }

    // MARK: - Cosmetic

    private struct HideKey: Hashable, Sendable {
        let ifDomains: [String]
        let unlessDomains: [String]
    }

    private static func convertInjected(_ cos: InjectedRule,
                                        exceptionBodies: Set<String>,
                                        hideGroupOrder: inout [HideKey],
                                        hideGroups: inout [HideKey: [String]],
                                        tier2: inout [InjectedRule],
                                        stats: inout ConversionStats) {
        // Anything the native content blocker can't express — or a hide an `#@#` exception
        // must be able to cancel — goes to the injected engine.
        guard !cos.requiresInjectedEngine(exceptionBodies: exceptionBodies) else {
            tier2.append(cos)
            stats.tier2 += 1
            return
        }

        let key = HideKey(ifDomains: cos.includeDomains.sorted(),
                          unlessDomains: cos.excludeDomains.sorted())
        if hideGroups[key] == nil {
            hideGroups[key] = []
            hideGroupOrder.append(key)
        }
        hideGroups[key]?.append(cos.body)
        stats.cosmeticTier1 += 1
    }
}
