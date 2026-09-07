//
//  AdBlockManager.swift
//  Deepscape
//
//  Owns ad blocking for browser tabs: reads uBlock Origin / EasyList filter lists from
//  ~/.deepscape/adblock-rules, converts them (FilterRuleParser + ContentBlockerConverter),
//  compiles the result into cached WKContentRuleLists (tier 1), and keeps live browser tabs
//  in sync when the folder changes. Tier-2 (JS engine) rules are built into two injected
//  WKUserScripts by AdBlockUserScripts — the cosmetic (Phase B) and scriptlet (Phase C)
//  engines — with the parsed rule set cached to disk so a tier-1 cache hit can restore them
//  without re-parsing.
//

import CryptoKit
import WebKit

@MainActor
final class AdBlockManager {
    static let shared = AdBlockManager()

    /// Compiled tier-1 lists to add to each browser tab's userContentController.
    private(set) var compiledLists: [WKContentRuleList] = []

    /// Tier-2 cosmetic/scriptlet rules (procedural, scriptlet, style, exception), consumed
    /// by the injected-JS engine (Phases B & C).
    private(set) var tier2Cosmetics: [CosmeticRule] = []

    /// The tier-2 injected user scripts built from `tier2Cosmetics`: the cosmetic engine
    /// (isolated world) and the scriptlet engine (page world). Added to each browser tab's
    /// controller in `register`. Either may be nil when there are no rules of that kind.
    private(set) var cosmeticUserScript: WKUserScript?
    private(set) var scriptletUserScript: WKUserScript?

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

    /// Disk cache for the parsed tier-2 rule set, keyed by source content hash. Lets a
    /// tier-1 cache hit (which skips conversion entirely) still restore the injected engine
    /// without re-parsing 180k lines. Small — a few hundred KB of JSON.
    private let tier2CacheDir: URL = FileManager.default
        .urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Deepscape/adblock-tier2", isDirectory: true)

    private let watcher = FSEventWatcher()
    private let debouncer = FSEventDebouncer()

    /// Browser userContentControllers we've added lists to, so a folder change can refresh
    /// them. Weak so closed tabs don't leak.
    private let controllers = NSHashTable<WKUserContentController>.weakObjects()

    /// Controllers that already have the tier-2 user scripts. WebKit's user-script API is
    /// all-or-nothing (`removeAllUserScripts` would clobber a tab's other scripts), so we
    /// only ever *add* the tier-2 scripts, and never twice to the same controller. This lets
    /// a tab created before the first compile finished still pick them up once they're built,
    /// without disturbing the logger/find/bridge scripts already installed on it.
    private let tier2Injected = NSHashTable<WKUserContentController>.weakObjects()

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

    /// Add the current compiled lists and tier-2 injected scripts to a browser tab's
    /// controller and remember it for future refreshes.
    func register(controller: WKUserContentController) {
        controllers.add(controller)
        for list in compiledLists {
            controller.add(list)
        }
        injectTier2Scripts(into: controller)
    }

    private func refreshRegisteredControllers() {
        for controller in controllers.allObjects {
            // Tier-1 lists refresh live (the content-rule-list API is list-specific, so this
            // leaves user scripts untouched).
            controller.removeAllContentRuleLists()
            for list in compiledLists {
                controller.add(list)
            }
            // Gap-fill tier-2 scripts onto controllers that registered before the first
            // compile finished. Already-injected controllers keep their (possibly stale)
            // scripts — updating them would mean clobbering the tab's other user scripts, so
            // tier-2 rule *changes* take effect on newly created tabs / the next page load.
            injectTier2Scripts(into: controller)
        }
    }

    /// Add the tier-2 user scripts to `controller` exactly once, if they're built.
    private func injectTier2Scripts(into controller: WKUserContentController) {
        guard cosmeticUserScript != nil || scriptletUserScript != nil else { return }
        guard !tier2Injected.contains(controller) else { return }
        if let cosmetic = cosmeticUserScript { controller.addUserScript(cosmetic) }
        if let scriptlet = scriptletUserScript { controller.addUserScript(scriptlet) }
        tier2Injected.add(controller)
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
            applyTier2([])
            purgeStaleTier2Caches(keeping: nil)
            refreshRegisteredControllers()
            return
        }

        let baseIdentifier = "\(identifierPrefix)\(converterVersion)-\(sources.hash)-"

        // 2. Fast path: if the compiled lists for this exact content already exist on disk,
        //    load them and skip the expensive conversion entirely. The tier-2 rules for the
        //    injected engine aren't in those lists, so restore them from the tier-2 disk cache
        //    (or, on a cold cache, re-parse just the cosmetics — far cheaper than a full
        //    convert, since it skips all the network-rule regex work).
        if let cached = await loadCachedLists(baseIdentifier: baseIdentifier) {
            compiledLists = cached.lists
            await purgeStaleCaches(keeping: Set(cached.identifiers))

            let tier2Source = "tier2-\(sources.hash)"
            if let cachedTier2 = loadTier2Cache(name: tier2Source) {
                applyTier2(cachedTier2)
                debugLog("AdBlockManager: tier-2 restored from cache (\(cachedTier2.count) rule(s))")
            } else {
                let combined = sources.combined
                let tier2 = await Task.detached(priority: .utility) {
                    ContentBlockerConverter.tier2Cosmetics(text: combined)
                }.value
                applyTier2(tier2)
                writeTier2Cache(name: tier2Source, rules: tier2)
                debugLog("AdBlockManager: tier-2 re-parsed on cache miss (\(tier2.count) rule(s))")
            }
            purgeStaleTier2Caches(keeping: tier2Source)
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
        applyTier2(converted.tier2)
        let tier2Source = "tier2-\(sources.hash)"
        writeTier2Cache(name: tier2Source, rules: converted.tier2)
        purgeStaleTier2Caches(keeping: tier2Source)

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

    // MARK: - Tier-2 injected engine (Phases B & C)

    /// Store the tier-2 rule set and (re)build the injected user scripts from it. Rebuilds are
    /// cheap (encode a few thousand small rules + string-concat the JS) so it's fine to call
    /// on every recompile.
    private func applyTier2(_ rules: [CosmeticRule]) {
        tier2Cosmetics = rules
        let scripts = AdBlockUserScripts.build(from: rules)
        cosmeticUserScript = scripts.cosmetic
        scriptletUserScript = scripts.scriptlet
        let cosmeticCount = rules.filter { $0.kind != .scriptlet }.count
        let scriptletCount = rules.count - cosmeticCount
        debugLog("AdBlockManager: tier-2 scripts built — cosmetic=\(cosmeticCount) scriptlet=\(scriptletCount)")
    }

    /// Load the cached parsed tier-2 rules for `name`, or nil on a miss/corrupt file.
    private func loadTier2Cache(name: String) -> [CosmeticRule]? {
        let url = tier2CacheDir.appendingPathComponent(name + ".json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode([CosmeticRule].self, from: data)
    }

    /// Persist the parsed tier-2 rules for `name` so a future tier-1 cache hit can restore the
    /// engine without re-parsing.
    private func writeTier2Cache(name: String, rules: [CosmeticRule]) {
        do {
            try FileManager.default.createDirectory(at: tier2CacheDir, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(rules)
            try data.write(to: tier2CacheDir.appendingPathComponent(name + ".json"), options: .atomic)
        } catch {
            debugLog("AdBlockManager: failed to write tier-2 cache: \(error.localizedDescription)")
        }
    }

    /// Remove tier-2 cache files other than `keeping` (pass nil to clear them all).
    private func purgeStaleTier2Caches(keeping: String?) {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(atPath: tier2CacheDir.path) else { return }
        let keepFile = keeping.map { $0 + ".json" }
        for entry in entries where entry.hasSuffix(".json") && entry != keepFile {
            try? fm.removeItem(at: tier2CacheDir.appendingPathComponent(entry))
        }
    }

}
