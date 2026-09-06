//
//  AdBlockManager.swift
//  Deepscape
//
//  Owns ad blocking for browser tabs: reads uBlock Origin / EasyList filter lists from
//  ~/.deepscape/adblock-rules, converts them (FilterRuleParser + ContentBlockerConverter),
//  compiles the result into cached WKContentRuleLists (tier 1), and keeps live browser tabs
//  in sync when the folder changes. Tier-2 (JS engine) rules are indexed by host for the
//  cosmetic/scriptlet engine (Phases B & C).
//

import CryptoKit
import WebKit

@MainActor
final class AdBlockManager {
    static let shared = AdBlockManager()

    /// Compiled tier-1 lists to add to each browser tab's userContentController.
    private(set) var compiledLists: [WKContentRuleList] = []

    /// Tier-2 cosmetic/scriptlet rules (procedural, scriptlet, style, exception), consumed
    /// by the injected-JS engine. Populated now; used in Phases B & C.
    private(set) var tier2Cosmetics: [CosmeticRule] = []

    /// Identifier prefix for every list we compile, so we can purge our own stale caches
    /// without touching lists other code might register.
    private let identifierPrefix = "ds-adblock-"

    /// WebKit's safe per-list entry ceiling. Larger inputs split across multiple lists.
    private let maxEntriesPerList = 50_000

    /// Bump when the converter's output format changes, so cached compilations are rebuilt.
    /// (v2: $ping/$beacon→ping, $other→other, $websocket→websocket, instead of raw.)
    private let converterVersion = "2"

    private let rulesDir: URL = FileManager.default
        .homeDirectoryForCurrentUser
        .appendingPathComponent(".deepscape/adblock-rules", isDirectory: true)

    private let watcher = FSEventWatcher()
    private let debouncer = FSEventDebouncer()

    /// Browser userContentControllers we've added lists to, so a folder change can refresh
    /// them. Weak so closed tabs don't leak.
    private let controllers = NSHashTable<WKUserContentController>.weakObjects()

    private var started = false

    private init() {}

    // MARK: - Lifecycle

    /// Called once at app launch. Compiles the current rules (async) and starts watching.
    /// The compile runs at `.utility` priority so it yields to the critical startup path —
    /// browser tabs created before it finishes get their lists via `refreshRegisteredControllers`
    /// when it completes.
    func start() {
        guard !started else { return }
        started = true
        debugLog("AdBlockManager: start() — scheduling background compile")
        Task(priority: .utility) { await recompile() }
        startWatching()
    }

    private func startWatching() {
        // Watch the parent so the watch survives the rules dir being created/removed.
        let parent = rulesDir.deletingLastPathComponent().path
        watcher.start(path: parent) { [weak self] paths in
            guard let self else { return }
            let dir = self.rulesDir.path
            guard paths.contains(where: { $0.hasPrefix(dir) }) else { return }
            self.debouncer.debounce(path: dir) {
                Task { await self.recompile() }
            }
        }
    }

    // MARK: - Registration (called from WebView.createWebView for browser tabs)

    /// Add the current compiled lists to a browser tab's controller and remember it for
    /// future refreshes.
    func register(controller: WKUserContentController) {
        controllers.add(controller)
        for list in compiledLists {
            controller.add(list)
        }
    }

    private func refreshRegisteredControllers() {
        for controller in controllers.allObjects {
            controller.removeAllContentRuleLists()
            for list in compiledLists {
                controller.add(list)
            }
        }
    }

    // MARK: - Compilation

    private func recompile() async {
        let t0 = Date()
        debugLog("AdBlockManager: recompile starting")

        // 1. Read + hash the source files off the main actor. This is cheap, and gives us the
        //    content hash that identifies the compiled cache.
        let dir = rulesDir.path
        let sources = await Task.detached(priority: .utility) { Self.readSources(rulesDirPath: dir) }.value

        guard !sources.combined.isEmpty else {
            debugLog("AdBlockManager: no rules found in \(rulesDir.path) (read \(Self.ms(since: t0))ms)")
            await purgeStaleCaches(keeping: [])
            compiledLists = []
            tier2Cosmetics = []
            refreshRegisteredControllers()
            return
        }

        let baseIdentifier = "\(identifierPrefix)\(converterVersion)-\(sources.hash)-"

        // 2. Fast path: if the compiled lists for this exact content already exist on disk,
        //    load them and skip the expensive conversion entirely. (tier-2 cosmetic rules are
        //    not needed in tier 1; they are parsed on demand for the JS engine in Phase B.)
        if let cached = await loadCachedLists(baseIdentifier: baseIdentifier) {
            compiledLists = cached.lists
            await purgeStaleCaches(keeping: Set(cached.identifiers))
            refreshRegisteredControllers()
            debugLog("AdBlockManager: ready — \(cached.lists.count) list(s) from cache "
                + "(\(sources.fileCount) file(s), unchanged) — total \(Self.ms(since: t0))ms")
            return
        }

        // 3. Cache miss: parse + convert + encode (off main), then compile each chunk.
        let cap = maxEntriesPerList
        let combined = sources.combined
        let convStart = Date()
        let converted = await Task.detached(priority: .utility) { Self.convert(combined, maxEntriesPerList: cap) }.value
        let convMs = Self.ms(since: convStart)
        tier2Cosmetics = converted.tier2

        let store = WKContentRuleListStore.default()!
        var lists: [WKContentRuleList] = []
        var wantedIdentifiers: [String] = []
        let compileStart = Date()

        for (index, json) in converted.chunksJSON.enumerated() {
            let identifier = baseIdentifier + String(index)
            wantedIdentifiers.append(identifier)
            let stepStart = Date()
            do {
                if let compiled = try await compile(store: store, identifier: identifier, json: json) {
                    lists.append(compiled)
                    debugLog("AdBlockManager: chunk \(index) compiled — \(json.utf8.count / 1024)KB JSON (\(Self.ms(since: stepStart))ms)")
                }
            } catch {
                debugLog("AdBlockManager: failed to compile chunk \(index): \(error.localizedDescription)")
            }
        }
        let compileMs = Self.ms(since: compileStart)

        compiledLists = lists
        await purgeStaleCaches(keeping: Set(wantedIdentifiers))
        refreshRegisteredControllers()

        let s = converted.stats
        debugLog("AdBlockManager: ready — \(lists.count) list(s) compiled from \(sources.fileCount) file(s) — "
            + "block=\(s.networkBlock) except=\(s.networkException) hide(tier1)=\(s.cosmeticTier1) "
            + "tier2=\(s.cosmeticTier2) unsupported=\(s.unsupported) regexErrors=\(s.errors) — "
            + "read+convert \(convMs)ms, compile \(compileMs)ms, total \(Self.ms(since: t0))ms")
    }

    /// Load the compiled lists for `baseIdentifier` (`…-0`, `…-1`, …) from the store without
    /// converting, or nil if none are cached (a cache miss).
    private func loadCachedLists(baseIdentifier: String) async -> (lists: [WKContentRuleList], identifiers: [String])? {
        let store = WKContentRuleListStore.default()!
        let available = Set(await availableIdentifiers(store: store))
        guard available.contains(baseIdentifier + "0") else { return nil }
        var lists: [WKContentRuleList] = []
        var identifiers: [String] = []
        var index = 0
        while available.contains(baseIdentifier + String(index)) {
            let identifier = baseIdentifier + String(index)
            guard let list = try? await lookUp(store: store, identifier: identifier) else { break }
            lists.append(list)
            identifiers.append(identifier)
            index += 1
        }
        return lists.isEmpty ? nil : (lists, identifiers)
    }

    /// Whole milliseconds elapsed since `date`, for timing logs.
    private nonisolated static func ms(since date: Date) -> Int {
        Int((Date().timeIntervalSince(date) * 1000).rounded())
    }

    private struct Sources: Sendable {
        var combined: String
        var hash: String
        var fileCount: Int
    }

    /// Read every `.txt` in the rules dir (sorted, merged) and hash the result. Cheap enough
    /// to run on every launch; the hash drives the compiled-list cache lookup.
    private nonisolated static func readSources(rulesDirPath: String) -> Sources {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: rulesDirPath) else {
            return Sources(combined: "", hash: "", fileCount: 0)
        }
        let files = names.filter { $0.hasSuffix(".txt") }.sorted()
        var parts: [String] = []
        for name in files {
            let url = URL(fileURLWithPath: rulesDirPath).appendingPathComponent(name)
            if let text = try? String(contentsOf: url, encoding: .utf8) {
                parts.append(text)
            }
        }
        let combined = parts.joined(separator: "\n")
        let digest = SHA256.hash(data: Data(combined.utf8))
        let hash = digest.map { String(format: "%02x", $0) }.joined().prefix(16).description
        return Sources(combined: combined, hash: hash, fileCount: files.count)
    }

    private struct Converted: Sendable {
        var chunksJSON: [String]
        var tier2: [CosmeticRule]
        var stats: ConversionStats
    }

    /// The heavy parse → convert → chunk → JSON-encode pipeline. Only runs on a cache miss.
    private nonisolated static func convert(_ combined: String, maxEntriesPerList: Int) -> Converted {
        let result = ContentBlockerConverter.convert(text: combined)
        var chunksJSON: [String] = []
        for chunk in result.chunkedEntries(maxPerList: maxEntriesPerList) {
            if let json = try? ContentBlockerConverter.json(for: chunk) {
                chunksJSON.append(json)
            }
        }
        return Converted(chunksJSON: chunksJSON, tier2: result.tier2Cosmetics, stats: result.stats)
    }

    // MARK: - WKContentRuleListStore async wrappers

    private func lookUp(store: WKContentRuleListStore, identifier: String) async throws -> WKContentRuleList? {
        try await withCheckedThrowingContinuation { continuation in
            store.lookUpContentRuleList(forIdentifier: identifier) { list, error in
                // A cache miss reports an error; treat it as "not found" rather than failing.
                if let list { continuation.resume(returning: list) }
                else if error != nil { continuation.resume(returning: nil) }
                else { continuation.resume(returning: nil) }
            }
        }
    }

    private func compile(store: WKContentRuleListStore, identifier: String, json: String) async throws -> WKContentRuleList? {
        try await withCheckedThrowingContinuation { continuation in
            store.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: json) { list, error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume(returning: list) }
            }
        }
    }

    private func availableIdentifiers(store: WKContentRuleListStore) async -> [String] {
        await withCheckedContinuation { continuation in
            store.getAvailableContentRuleListIdentifiers { ids in
                continuation.resume(returning: ids ?? [])
            }
        }
    }

    private func purgeStaleCaches(keeping wanted: Set<String>) async {
        let store = WKContentRuleListStore.default()!
        let identifiers = await availableIdentifiers(store: store)
        for id in identifiers where id.hasPrefix(identifierPrefix) && !wanted.contains(id) {
            store.removeContentRuleList(forIdentifier: id) { _ in }
        }
    }

    // MARK: - Tier-2 lookup (used by the JS engine in Phases B & C)

    /// Tier-2 cosmetic rules that apply to `host` (generic rules plus domain-scoped rules
    /// whose include list matches and whose exclude list does not).
    func tier2Rules(forHost host: String) -> [CosmeticRule] {
        let host = host.lowercased()
        return tier2Cosmetics.filter { rule in
            if rule.excludeDomains.contains(where: { Self.host(host, matches: $0) }) { return false }
            if rule.includeDomains.isEmpty { return true }
            return rule.includeDomains.contains(where: { Self.host(host, matches: $0) })
        }
    }

    /// True when `host` equals the domain (a `*`-prefixed entry) or is a subdomain of it.
    private static func host(_ host: String, matches domainEntry: String) -> Bool {
        let d = domainEntry.hasPrefix("*") ? String(domainEntry.dropFirst()) : domainEntry
        return host == d || host.hasSuffix("." + d)
    }
}
