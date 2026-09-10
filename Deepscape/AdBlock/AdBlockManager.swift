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

    /// Per-list entry caps. WebKit's real NFA ceiling for these rules is well below its
    /// nominal ~50k entry limit and varies with rule content, so both caps sit low enough that
    /// a list almost always compiles on the first try — measured: lists compile reliably around
    /// 12–15k entries and start failing above ~27k. Anything that still overflows is split
    /// further at compile time (see `recompile`), but that stays a rare safety net rather than
    /// the common path (splitting re-compiles large lists repeatedly, which is slow). Hides get
    /// a slightly lower cap since their `.*` url-filters are the more NFA-expensive kind.
    private let maxBlocksPerList = 15_000
    private let maxHidesPerList = 10_000

    /// Bump when the converter's output format changes, so cached compilations are rebuilt.
    /// Folded into *both* the tier-1 list identifiers and the tier-2 cache name (via
    /// `tier2CacheName`) so the two tiers always invalidate together.
    private let converterVersion = "7"

    /// Tier-2 disk-cache file name for a given source hash. Shares `converterVersion` with the
    /// tier-1 list identifiers so a converter change can never leave a stale tier-2 cache (which
    /// the tier-1 cache-hit path would otherwise restore verbatim).
    private func tier2CacheName(hash: String) -> String {
        "tier2-\(converterVersion)-\(hash)"
    }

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

    /// Live browser coordinators we've applied ad blocking to, so a folder change (recompile)
    /// or a settings toggle can refresh them. Weak so closed tabs don't leak. A coordinator
    /// (rather than a raw controller) is tracked because a live toggle needs the tab's inject
    /// scripts and its per-tab notice state, both of which hang off the coordinator.
    private let coordinators = NSHashTable<WebView.Coordinator>.weakObjects()

    /// Whether ad blocking is currently on. Seeded from settings in `start()` and flipped by
    /// `setEnabled` when the user toggles the setting. When off, tabs get no content rule
    /// lists and no tier-2 scripts, but they're still tracked so a later enable reaches them.
    private(set) var enabled = true

    private var started = false

    /// True once the first compile (fresh or from cache) has finished and its lists are
    /// registered. Browser tabs gate their initial navigation on this so the very first page
    /// load isn't served before ad blocking is active (see `awaitEngineReady`). Stays true
    /// afterwards — later recompiles refresh live and don't re-gate.
    private(set) var engineReady = false

    private init() {}

    /// Suspend until the first compile has finished (so the initial navigation is protected),
    /// or until `timeout` elapses as a safety valve if a compile stalls or fails. Polls a flag
    /// rather than parking a continuation — this is called once per tab at most, and a warm
    /// cache flips the flag within a couple hundred ms. Returns immediately once ready.
    func awaitEngineReady(timeout: TimeInterval = 12) async {
        if engineReady { return }
        let deadline = Date().addingTimeInterval(timeout)
        while !engineReady && Date() < deadline {
            try? await Task.sleep(nanoseconds: 50_000_000) // 50ms
        }
    }

    /// Whether ad-block rules are applicable to content at `url`. Internal / local pages
    /// (`deepscape://`, `file:`, `data:`, `about:`, `localhost`, raw IPs) carry no third-party
    /// ads and are never matched by the rules, so ad blocking is a no-op there regardless of
    /// the setting. This is the single authority for that policy — it defers to the one
    /// `isInternalURL` classifier rather than re-listing schemes — so the reload notice (and
    /// any other page-scoped decision) never diverges or duplicates the scheme list.
    func isApplicable(to url: URL?) -> Bool {
        !WebView.Coordinator.isInternalURL(url)
    }

    // MARK: - Lifecycle

    /// Called once at app launch. Compiles the current rules (async) and starts watching.
    /// The compile runs at `.utility` priority so it yields to the critical startup path —
    /// browser tabs created before it finishes get their lists via `refreshRegisteredControllers`
    /// when it completes.
    func start() {
        guard !started else { return }
        started = true
        enabled = AppSettings.shared.enableAdblock.boolValue
        // Only compile when ad blocking is on — a disabled launch does no conversion work.
        // The watcher still starts so edits made while off are seen once it's re-enabled.
        if enabled {
            debugLog("AdBlockManager: start() — enabled, scheduling background compile")
            Task(priority: .utility) { await recompile() }
        } else {
            debugLog("AdBlockManager: start() — disabled, skipping compile")
        }
        startWatching()
    }

    /// Apply an enable/disable toggle from Settings. Deliberately touches **no** live tab's
    /// content controller: ad blocking is all-or-nothing *per page*, so a page that's already
    /// loaded keeps its behavior entirely until it reloads — never a mix of the old and new
    /// setting. Each tab reconfigures itself lazily, at the start of its next main-frame
    /// navigation (`applyPendingStateIfNeeded`), so the page that loads next is fully under
    /// the new setting. Here we only surface the "reload to apply" notice on every affected
    /// tab. Idempotent: a no-op when the flag is unchanged, so it's safe to call on every
    /// settings write.
    func setEnabled(_ newValue: Bool) {
        guard newValue != enabled else { return }
        enabled = newValue
        debugLog("AdBlockManager: setEnabled(\(newValue)) — notifying \(coordinators.allObjects.count) tab(s) (deferred to reload)")
        for coordinator in coordinators.allObjects {
            coordinator.refreshAdBlockNotice()
        }
        // Turning on: reconcile against the rules folder — the first compile if we launched
        // disabled, or picking up any edits made while off (both were skipped while disabled).
        // Cheap on a warm cache. This does not disturb pages awaiting a reload (see
        // `refreshRegisteredControllers`), only tabs already showing an ad-blocked page.
        if newValue {
            Task(priority: .utility) { await recompile() }
        }
    }

    /// Called by a browser tab just before a new main-frame navigation. When the tab's applied
    /// state is out of sync with the current setting (a toggle happened since its page loaded),
    /// reconfigure its controller *now* so the page about to load is fully under the current
    /// setting. A no-op otherwise — including for the initial load of a fresh tab, which
    /// `register` already put in sync. The `didCommit` that follows records the new applied
    /// state, clearing the notice.
    func applyPendingStateIfNeeded(for coordinator: WebView.Coordinator) {
        guard coordinator.adBlockRegistered, coordinator.appliedAdBlockEnabled != enabled else { return }
        debugLog("AdBlockManager: applying deferred ad-block state (enabled=\(enabled)) to a reloading tab")
        reapplyState(to: coordinator)
    }

    private func startWatching() {
        // Watch the parent so the watch survives the rules dir being created/removed.
        let parent = rulesDir.deletingLastPathComponent().path
        watcher.start(path: parent) { [weak self] paths in
            guard let self else { return }
            let dir = self.rulesDir.path
            guard paths.contains(where: { $0.hasPrefix(dir) }) else { return }
            self.debouncer.debounce(path: dir) {
                // Ignore folder edits while disabled — nothing consumes the result, and a
                // re-enable recompiles from scratch anyway. (recompile() also guards on this.)
                Task { await self.recompile() }
            }
        }
    }

    // MARK: - Registration (called from WebView.createWebView for browser tabs)

    /// Track a browser tab's coordinator and, when ad blocking is on, add the current
    /// compiled lists and tier-2 injected scripts to its controller. Tracked even when off
    /// so a later `setEnabled(true)` reaches it. Seeds the coordinator's applied state to
    /// the current setting so a freshly created tab shows no stale notice.
    func register(coordinator: WebView.Coordinator) {
        coordinators.add(coordinator)
        coordinator.adBlockRegistered = true
        coordinator.appliedAdBlockEnabled = enabled
        guard let controller = coordinator.contentController, enabled else { return }
        for list in compiledLists {
            controller.add(list)
        }
        injectTier2Scripts(into: controller, coordinator: coordinator)
    }

    private func refreshRegisteredControllers() {
        // The first compile (fresh or cached) is now done and its lists are being applied —
        // release any tab whose initial navigation is gated on `awaitEngineReady`.
        engineReady = true
        guard enabled else { return }
        for coordinator in coordinators.allObjects {
            guard let controller = coordinator.contentController else { continue }
            // Skip tabs still awaiting a reload after an enable toggle: their page loaded
            // while blocking was off and must stay fully unblocked until it reloads (which
            // reconfigures it via `applyPendingStateIfNeeded`). Only tabs already in the
            // enabled state get a live rule refresh — the "edits picked up live" behavior,
            // which keeps a page fully-on, just with updated rules.
            guard coordinator.appliedAdBlockEnabled == enabled else { continue }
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
            injectTier2Scripts(into: controller, coordinator: coordinator)
        }
    }

    /// Add the tier-2 user scripts to `controller` exactly once, if they're built, recording
    /// the fact on the coordinator so a recompile's gap-fill doesn't double-inject.
    private func injectTier2Scripts(into controller: WKUserContentController, coordinator: WebView.Coordinator) {
        guard cosmeticUserScript != nil || scriptletUserScript != nil else { return }
        guard !coordinator.tier2ScriptsInjected else { return }
        if let cosmetic = cosmeticUserScript { controller.addUserScript(cosmetic) }
        if let scriptlet = scriptletUserScript { controller.addUserScript(scriptlet) }
        coordinator.tier2ScriptsInjected = true
    }

    /// Fully reconfigure one tab's controller to the current `enabled` state — called from
    /// `applyPendingStateIfNeeded` at the start of the navigation that adopts a toggled
    /// setting (and only there, since it's the one path that must *remove* the tier-2 scripts,
    /// not just add them). Tier-1 lists are swapped wholesale; the tier-2 scripts are rebuilt
    /// by reinstalling the tab's entire user-script set (WebKit offers no way to remove a
    /// single script), preserving the tab's own inject scripts. It's invoked as the new page
    /// is about to load, so that page is fully under the new setting while the page navigated
    /// away from stayed fully under the old one.
    private func reapplyState(to coordinator: WebView.Coordinator) {
        guard let controller = coordinator.contentController else { return }
        controller.removeAllContentRuleLists()
        if enabled {
            for list in compiledLists { controller.add(list) }
        }
        coordinator.tier2ScriptsInjected = false
        WebView.reinstallUserScripts(on: controller, injectScripts: coordinator.currentInjectScripts)
        if enabled {
            injectTier2Scripts(into: controller, coordinator: coordinator)
        }
    }

    // MARK: - Compilation

    private func recompile() async {
        // Single choke point: never do conversion work while ad blocking is off. Covers the
        // folder watcher firing on an edit made while disabled; `setEnabled(true)` flips this
        // before it schedules a compile, and `start()` only schedules one when enabled.
        guard enabled else {
            debugLog("AdBlockManager: recompile skipped — ad blocking disabled")
            return
        }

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

            let tier2Source = tier2CacheName(hash: sources.hash)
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

        // 3. Cache miss: parse + convert (off main), then compile each chunk. This is the slow
        //    path (seconds), so surface a small "updating…" panel while it runs.
        AdBlockUpdateOverlay.shared.show()
        AdBlockUpdateOverlay.shared.update(status: "Reading filter lists…", progress: nil)
        defer { AdBlockUpdateOverlay.shared.hide() }
        let maxBlocks = maxBlocksPerList
        let maxHides = maxHidesPerList
        let combined = sources.combined
        let convStart = Date()
        let converted = await Task.detached(priority: .utility) { Self.convert(combined, maxBlocks: maxBlocks, maxHides: maxHides) }.value
        let convMs = Self.ms(since: convStart)
        applyTier2(converted.tier2)
        let tier2Source = tier2CacheName(hash: sources.hash)
        writeTier2Cache(name: tier2Source, rules: converted.tier2)
        purgeStaleTier2Caches(keeping: tier2Source)

        let store = WKContentRuleListStore.default()!
        var lists: [WKContentRuleList] = []
        var wantedIdentifiers: [String] = []
        var nextIndex = 0
        var droppedEntries = 0
        let compileStart = Date()

        // Progress reporting for the overlay, by ENTRY count — stable regardless of how many
        // lists the split-on-failure produces (chunk count is not). Every core entry is counted
        // exactly once (splitting partitions a chunk's core; a drop still counts it), so the
        // fraction advances monotonically to 1.
        let totalCoreEntries = max(1, converted.blockChunks.reduce(0) { $0 + $1.count }
            + converted.hideChunks.reduce(0) { $0 + $1.count })
        var compiledCoreEntries = 0
        func reportProgress() {
            let fraction = Double(compiledCoreEntries) / Double(totalCoreEntries)
            AdBlockUpdateOverlay.shared.update(
                status: "Compiling filter lists… \(Int((fraction * 100).rounded()))%",
                progress: fraction)
        }
        reportProgress()

        // Compile `core` (+ `overrides`, appended so every block list keeps its exceptions) as
        // one list. If WebKit rejects it (NFA over the limit), split `core` in half and retry
        // each half — the overrides ride along with each — down to a single entry, then drop it
        // (loudly). Splitting `core` rather than the whole list is what lets a block list split
        // without ever stranding an exception from the blocks it whitelists.
        func compileChunk(core: [CBEntry], overrides: [CBEntry]) async {
            let entries = core + overrides
            let identifier = baseIdentifier + String(nextIndex)
            let stepStart = Date()
            let json = await Task.detached(priority: .utility) {
                (try? ContentBlockerConverter.json(for: entries)) ?? "[]"
            }.value
            do {
                if let compiled = try await compile(store: store, identifier: identifier, json: json) {
                    lists.append(compiled)
                    wantedIdentifiers.append(identifier)
                    nextIndex += 1
                    compiledCoreEntries += core.count
                    reportProgress()
                    debugLog("AdBlockManager: list \(identifier.suffix(2)) compiled — \(entries.count) entries, \(json.utf8.count / 1024)KB (\(Self.ms(since: stepStart))ms)")
                }
            } catch {
                if core.count > 1 {
                    let mid = core.count / 2
                    debugLog("AdBlockManager: list (\(entries.count) entries) over NFA limit — splitting: \(error.localizedDescription)")
                    await compileChunk(core: Array(core[..<mid]), overrides: overrides)
                    await compileChunk(core: Array(core[mid...]), overrides: overrides)
                } else {
                    droppedEntries += core.count
                    compiledCoreEntries += core.count // count it so progress still reaches 100%
                    reportProgress()
                    debugLog("AdBlockManager: dropped \(core.count) entr(ies) — \(error.localizedDescription)")
                }
            }
        }

        for chunk in converted.blockChunks {
            await compileChunk(core: chunk, overrides: converted.overrides)
        }
        for chunk in converted.hideChunks {
            await compileChunk(core: chunk, overrides: [])
        }
        let compileMs = Self.ms(since: compileStart)

        compiledLists = lists
        await purgeStaleCaches(keeping: Set(wantedIdentifiers))
        refreshRegisteredControllers()

        let s = converted.stats
        debugLog("AdBlockManager: ready — \(lists.count) list(s) compiled (\(converted.blockChunks.count) block + \(converted.hideChunks.count)+ hide) from \(sources.fileCount) file(s) — "
            + "block=\(s.networkBlock) except=\(s.networkException) hide(tier1)=\(s.cosmeticTier1) "
            + "tier2=\(s.cosmeticTier2) unsupported=\(s.unsupported) regexErrors=\(s.errors) dropped=\(droppedEntries) — "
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
        /// Pure network-block slices. The override set is appended to each at compile time so a
        /// block list that overflows can be split without stranding an exception from its blocks.
        var blockChunks: [[CBEntry]]
        /// css-display-none hide lists, pre-split at `maxHidesPerList` and split further at
        /// compile time if a list still overflows WebKit's NFA limit. No overrides.
        var hideChunks: [[CBEntry]]
        /// `ignore-previous-rules` exceptions + `$important` blocks, appended to every block list.
        var overrides: [CBEntry]
        var tier2: [CosmeticRule]
        var stats: ConversionStats
    }

    /// The heavy parse → convert → chunk pipeline. Only runs on a cache miss. JSON encoding is
    /// deferred to the compile loop (per chunk, off the main actor) so a chunk that fails can
    /// be split and re-encoded without redoing the whole pass.
    private nonisolated static func convert(_ combined: String, maxBlocks: Int, maxHides: Int) -> Converted {
        let result = ContentBlockerConverter.convert(text: combined)
        // Reserve room in each block list for the override set that gets appended at compile time.
        let blockBudget = max(1, maxBlocks - result.overrideEntries.count)
        var blockChunks: [[CBEntry]] = []
        for start in stride(from: 0, to: result.blockEntries.count, by: blockBudget) {
            let end = min(start + blockBudget, result.blockEntries.count)
            blockChunks.append(Array(result.blockEntries[start..<end]))
        }
        // No block rules but there are overrides → still emit one list (of just the overrides).
        if blockChunks.isEmpty && !result.overrideEntries.isEmpty { blockChunks = [[]] }
        var hideChunks: [[CBEntry]] = []
        for start in stride(from: 0, to: result.hideEntries.count, by: maxHides) {
            let end = min(start + maxHides, result.hideEntries.count)
            hideChunks.append(Array(result.hideEntries[start..<end]))
        }
        return Converted(
            blockChunks: blockChunks,
            hideChunks: hideChunks,
            overrides: result.overrideEntries,
            tier2: result.tier2Cosmetics,
            stats: result.stats
        )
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
