//
//  ContentBlockerConverter.swift
//  Deepscape
//
//  Turns parsed filter rules into WebKit content-blocker entries (tier 1) and collects the
//  rules that need the injected-JS engine instead (tier 2). Pure and WebKit-free.
//

import Foundation

struct ConversionStats: Equatable, Sendable {
    var totalLines = 0
    var comments = 0
    var blank = 0
    var networkBlock = 0
    var networkException = 0
    var cosmeticTier1 = 0   // element-hiding rules emitted as css-display-none
    var cosmeticTier2 = 0   // procedural / scriptlet / style / exception → JS engine
    var unsupported = 0
    var errors = 0          // pattern → regex conversion failures
}

struct ConversionResult: Sendable {
    /// Splittable entries: `block` rules followed by `css-display-none` rules. These may be
    /// spread across multiple compiled lists.
    var primaryEntries: [CBEntry]
    /// Override entries that must be appended to *every* list: `ignore-previous-rules`
    /// exceptions (whitelist) then `$important` blocks. `ignore-previous-rules` only affects
    /// earlier rules in the same list, so exceptions must sit in the same list as the blocks
    /// they whitelist — duplicating this small set into each chunk preserves that semantics
    /// across a split (see `chunkedEntries`).
    var overrideEntries: [CBEntry]
    /// Cosmetic rules for the injected-JS engine (Phases B & C).
    var tier2Cosmetics: [CosmeticRule]
    var stats: ConversionStats

    /// All entries as one list, in application order — for single-list use and tests.
    var entries: [CBEntry] { primaryEntries + overrideEntries }

    /// Split into lists of at most `maxPerList` entries, appending the override set to each
    /// so exceptions and `$important` blocks apply within every list.
    func chunkedEntries(maxPerList: Int) -> [[CBEntry]] {
        let budget = max(1, maxPerList - overrideEntries.count)
        if primaryEntries.isEmpty {
            return overrideEntries.isEmpty ? [] : [overrideEntries]
        }
        var chunks: [[CBEntry]] = []
        for start in stride(from: 0, to: primaryEntries.count, by: budget) {
            let slice = primaryEntries[start..<min(start + budget, primaryEntries.count)]
            chunks.append(Array(slice) + overrideEntries)
        }
        return chunks
    }
}

enum ContentBlockerConverter: Sendable {

    /// Cap on selectors joined into a single `css-display-none` entry, so one giant selector
    /// can't trip a WebKit selector-length limit.
    private static let maxSelectorsPerEntry = 2000

    /// Convert already-parsed rules. Combines element-hiding selectors that share the same
    /// domain scope into few `css-display-none` entries.
    static func convert(_ rules: [ParsedRule]) -> ConversionResult {
        var stats = ConversionStats()
        var blockEntries: [CBEntry] = []
        var exceptionEntries: [CBEntry] = []
        var importantBlockEntries: [CBEntry] = []
        var tier2: [CosmeticRule] = []

        // Element-hiding selectors grouped by domain scope (preserving first-seen order).
        var hideGroupOrder: [HideKey] = []
        var hideGroups: [HideKey: [String]] = [:]

        for rule in rules {
            stats.totalLines += 1
            switch rule {
            case .empty:
                stats.blank += 1
            case .comment:
                stats.comments += 1
            case .unsupported:
                stats.unsupported += 1
            case .network(let net):
                convertNetwork(net, into: &blockEntries, exceptions: &exceptionEntries,
                               important: &importantBlockEntries, stats: &stats)
            case .cosmetic(let cos):
                convertCosmetic(cos, hideGroupOrder: &hideGroupOrder, hideGroups: &hideGroups,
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

        // Application order (WebKit applies entries top-to-bottom, last match wins):
        // block → css-display-none → exceptions (whitelist) → $important blocks (override).
        return ConversionResult(
            primaryEntries: blockEntries + hideEntries,
            overrideEntries: exceptionEntries + importantBlockEntries,
            tier2Cosmetics: tier2,
            stats: stats
        )
    }

    /// Convert a whole filter list from text in one call.
    static func convert(text: String) -> ConversionResult {
        let rules = text.split(separator: "\n", omittingEmptySubsequences: false).map {
            FilterRuleParser.parse(String($0))
        }
        return convert(rules)
    }

    /// Extract only the tier-2 cosmetic rules (procedural / scriptlet / style / exception /
    /// dual-scoped hides) from filter text, skipping all the network-rule regex conversion.
    /// Much cheaper than a full `convert` — used to repopulate the injected-JS engine on a
    /// tier-1 cache hit without recompiling anything. Shares `requiresInjectedEngine` with
    /// `convert`, so the two can never disagree about what belongs in tier 2.
    static func tier2Cosmetics(text: String) -> [CosmeticRule] {
        var out: [CosmeticRule] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if case .cosmetic(let cos) = FilterRuleParser.parse(String(line)), cos.requiresInjectedEngine {
                out.append(cos)
            }
        }
        return out
    }

    /// Encode entries to the JSON string WebKit's compiler consumes.
    static func json(for entries: [CBEntry]) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let data = try encoder.encode(entries)
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: - Network

    private static func convertNetwork(_ net: NetworkRule,
                                       into blocks: inout [CBEntry],
                                       exceptions: inout [CBEntry],
                                       important: inout [CBEntry],
                                       stats: inout ConversionStats) {
        let rawFilter: String
        do {
            rawFilter = try FilterPatternRegex.regex(for: net.pattern)
        } catch {
            stats.errors += 1
            return
        }
        // Drop patterns WebKit's regex engine can't compile (mostly `/regex/` literals using
        // alternation, `{n}` quantifiers, etc.) — one bad url-filter fails the whole list.
        guard let urlFilter = SafariRegex.makeCompatible(rawFilter) else {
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
            exceptions.append(CBEntry(trigger: trigger, action: CBAction(type: .ignorePreviousRules)))
            stats.networkException += 1
        } else {
            let entry = CBEntry(trigger: trigger, action: CBAction(type: .block))
            if net.isImportant { important.append(entry) } else { blocks.append(entry) }
            stats.networkBlock += 1
        }
    }

    // MARK: - Cosmetic

    private struct HideKey: Hashable, Sendable {
        let ifDomains: [String]
        let unlessDomains: [String]
    }

    private static func convertCosmetic(_ cos: CosmeticRule,
                                        hideGroupOrder: inout [HideKey],
                                        hideGroups: inout [HideKey: [String]],
                                        tier2: inout [CosmeticRule],
                                        stats: inout ConversionStats) {
        // Anything the native content blocker can't express goes to the injected engine.
        guard !cos.requiresInjectedEngine else {
            tier2.append(cos)
            stats.cosmeticTier2 += 1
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
