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

    /// Tier-2 rules (procedural, scriptlet, style, exception, request rewrite), consumed
    /// by the injected-JS engines.
    private(set) var tier2Rules: [InjectedRule] = []

    /// The tier-2 injected user scripts built from `tier2Rules`: the cosmetic engine (isolated
    /// world) and the scriptlet + request-rewrite engines (page world). Added to each browser
    /// tab's controller in `register`. Either may be nil when there are no rules of that kind.
    private(set) var cosmeticUserScript: WKUserScript?
    private(set) var scriptletUserScript: WKUserScript?

    /// Identifier prefix for every list we compile, so we can purge our own stale caches
    /// without touching lists other code might register.
    private let identifierPrefix = "ds-adblock-"

    /// Per-list entry caps. WebKit's real NFA ceiling for these rules is well below its
    /// nominal ~50k entry limit and varies with rule content, so both caps sit low enough that
    /// a list almost always compiles on the first try — measured: lists compile reliably around
    /// 12–15k entries and start failing above ~27k. Anything that still overflows is split
    /// further at compile time (see `AdBlockListCompiler`), but that stays a rare safety net
    /// rather than the common path (splitting re-compiles large lists repeatedly, which is slow).
    /// Hides get a slightly lower cap since their `.*` url-filters are the more NFA-expensive kind.
    private nonisolated static let maxBlocksPerList = 15_000
    private nonisolated static let maxHidesPerList = 10_000
    /// Cap on the blocks of a list of unanchored ones (see `BlockListPlanner.plan`): each such
    /// list compiles in ~0.6 s with all exceptions, so it doesn't hold up a parallel compile.
    private nonisolated static let maxUnanchoredBlocksPerList = 2_500

    /// Bump when the converter's output format changes, so cached compilations are rebuilt.
    /// Folded into *both* the tier-1 list identifiers and the tier-2 cache name (via
    /// `tier2CacheName`) so the two tiers always invalidate together.
    private let converterVersion = "11"

    /// Tier-2 disk-cache file name for a given source hash. Shares `converterVersion` with the
    /// tier-1 list identifiers so a converter change can never leave a stale tier-2 cache (which
    /// the tier-1 cache-hit path would otherwise restore verbatim).
    private func tier2CacheName(hash: String) -> String {
        "tier2-\(converterVersion)-\(hash)"
    }

    private let rulesDir: URL = AppEnvironment.supportDir
        .appendingPathComponent("adblock-rules", isDirectory: true)

    /// Disk cache for the parsed tier-2 rule set, keyed by source content hash. Lets a
    /// tier-1 cache hit (which skips conversion entirely) still restore the injected engine
    /// without re-parsing 180k lines. Small — a few hundred KB of JSON.
    private let tier2CacheDir: URL = FileManager.default
        .urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Deepscape/adblock-tier2", isDirectory: true)

    private let watcher = FSEventWatcher()
    private let debouncer = Debouncer()

    /// Live browser tabs under ad blocking, so a folder change (recompile) or a settings toggle
    /// can refresh them: the web views tracked by `BrowserSettingsSync` that `register` marked.
    /// Coordinators (rather than raw controllers) because a live toggle needs the tab's inject
    /// scripts and its per-tab notice state, both of which hang off the coordinator.
    private var coordinators: [WebView.Coordinator] {
        BrowserSettingsSync.shared.liveCoordinators.filter(\.adBlockRegistered)
    }

    /// Whether ad blocking is currently on. Seeded from settings in `start()` and flipped by
    /// `setEnabled` when the user toggles the setting. When off, tabs get no content rule
    /// lists and no tier-2 scripts, but they're still tracked so a later enable reaches them.
    private(set) var enabled = true

    private var started = false

    /// True once the first compile (fresh or from cache) has finished and its lists are
    /// registered. Until then a browser tab's main-frame navigations are held (see
    /// `holdsNavigation`), so no page loads before ad blocking is active. Stays true
    /// afterwards — later recompiles refresh live and don't re-gate.
    private(set) var engineReady = false

    /// Navigations waiting in `awaitEngineReady`, resumed by `releaseHeldNavigations`.
    private var readyWaiters: [CheckedContinuation<Void, Never>] = []

    private init() {}

    /// Whether a main-frame navigation of `coordinator`'s tab to `url` must wait for the first
    /// compile. A page loaded before it ends has no blocking at all until it's reloaded. Internal pages never wait, since no
    /// rule applies to them.
    func holdsNavigation(for coordinator: WebView.Coordinator, to url: URL?) -> Bool {
        coordinator.adBlockRegistered && enabled && !engineReady && isApplicable(to: url)
    }

    /// Suspend until the first compile has finished, or ad blocking is turned off. Every compile
    /// path — cache hit, full compile, empty rules folder — ends in `refreshRegisteredControllers`,
    /// which releases the wait, so it needs no timeout.
    func awaitEngineReady() async {
        guard enabled, !engineReady else { return }
        await withCheckedContinuation { readyWaiters.append($0) }
    }

    private func releaseHeldNavigations() {
        let waiters = readyWaiters
        readyWaiters = []
        if !waiters.isEmpty { sessionLog("AdBlockManager: releasing \(waiters.count) held navigation(s)") }
        for waiter in waiters { waiter.resume() }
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
    /// The compile runs at `.userInitiated` priority — browser tabs hold their page loads until
    /// it finishes (see `holdsNavigation`), so it's work the user is waiting on, and a lower
    /// priority would leave it to the efficiency cores.
    func start() {
        guard !started else { return }
        started = true
        enabled = AppSettings.shared.enableAdblock.boolValue
        // Only compile when ad blocking is on — a disabled launch does no conversion work.
        // The watcher still starts so edits made while off are seen once it's re-enabled.
        if enabled {
            sessionLog("AdBlockManager: start() — enabled, scheduling background compile")
            Task(priority: .userInitiated) { await recompile() }
        } else {
            sessionLog("AdBlockManager: start() — disabled, skipping compile")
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
        sessionLog("AdBlockManager: setEnabled(\(newValue)) — notifying \(coordinators.count) tab(s) (deferred to reload)")
        for coordinator in coordinators {
            coordinator.refreshAdBlockNotice()
        }
        // Turning on: reconcile against the rules folder — the first compile if we launched
        // disabled, or picking up any edits made while off (both were skipped while disabled).
        // Cheap on a warm cache. This does not disturb pages awaiting a reload (see
        // `refreshRegisteredControllers`), only tabs already showing an ad-blocked page.
        if newValue {
            Task(priority: .userInitiated) { await recompile() }
        } else {
            // Held navigations were waiting for blocking that no longer applies.
            releaseHeldNavigations()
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
        sessionLog("AdBlockManager: applying deferred ad-block state (enabled=\(enabled)) to a reloading tab")
        reapplyState(to: coordinator)
    }

    private func startWatching() {
        // Watch the parent so the watch survives the rules dir being created/removed.
        let parent = rulesDir.deletingLastPathComponent().path
        watcher.start(path: parent) { [weak self] paths in
            guard let self else { return }
            let dir = self.rulesDir.path
            guard paths.contains(where: { $0.hasPrefix(dir) }) else { return }
            self.debouncer.debounce(key: dir) {
                // Ignore folder edits while disabled — nothing consumes the result, and a
                // re-enable recompiles from scratch anyway. (recompile() also guards on this.)
                Task { await self.recompile() }
            }
        }
    }

    // MARK: - Registration (called from WebView.createWebView for browser tabs)

    /// Mark a browser tab as under ad blocking (see `coordinators`) and, when it's on, add the
    /// current compiled lists and tier-2 injected scripts to its controller. Marked even when off
    /// so a later `setEnabled(true)` reaches it. Seeds the coordinator's applied state to
    /// the current setting so a freshly created tab shows no stale notice.
    func register(coordinator: WebView.Coordinator) {
        coordinator.adBlockRegistered = true
        coordinator.appliedAdBlockEnabled = enabled
        guard let controller = coordinator.contentController, enabled else { return }
        for list in compiledLists {
            controller.add(list)
        }
        injectTier2Scripts(into: controller, coordinator: coordinator)
    }

    private func refreshRegisteredControllers() {
        // The first compile (fresh or cached) is now done. Held navigations resume once the lists
        // and scripts below are on their controllers, so the pages they load are blocked.
        engineReady = true
        defer { releaseHeldNavigations() }
        guard enabled else { return }
        for coordinator in coordinators {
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
        WebView.reinstallUserScripts(for: coordinator)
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
            sessionLog("AdBlockManager: recompile skipped — ad blocking disabled")
            return
        }

        let t0 = Date()
        sessionLog("AdBlockManager: recompile starting")

        // 1. Read + hash the source files off the main actor. This is cheap, and gives us the
        //    content hash that identifies the compiled cache.
        let dir = rulesDir.path
        let sources = await Task.detached(priority: .userInitiated) { Self.readSources(rulesDirPath: dir) }.value

        guard !sources.combined.isEmpty else {
            sessionLog("AdBlockManager: no rules found in \(rulesDir.path) (read \(Self.ms(since: t0))ms)")
            await AdBlockListCompiler.purge(prefix: identifierPrefix, keeping: [])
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
        //    (or, on a cold cache, re-parse just the tier-2 rules — far cheaper than a full
        //    convert, since it skips all the network-rule regex work).
        if let cached = await AdBlockListCompiler.loadCached(baseIdentifier: baseIdentifier) {
            compiledLists = cached.lists
            await AdBlockListCompiler.purge(prefix: identifierPrefix, keeping: Set(cached.identifiers))

            let tier2Source = tier2CacheName(hash: sources.hash)
            if let cachedTier2 = loadTier2Cache(name: tier2Source) {
                applyTier2(cachedTier2)
                sessionLog("AdBlockManager: tier-2 restored from cache (\(cachedTier2.count) rule(s))")
            } else {
                let combined = sources.combined
                let tier2 = await Task.detached(priority: .userInitiated) {
                    ContentBlockerConverter.tier2Rules(text: combined)
                }.value
                applyTier2(tier2)
                writeTier2Cache(name: tier2Source, rules: tier2)
                sessionLog("AdBlockManager: tier-2 re-parsed on cache miss (\(tier2.count) rule(s))")
            }
            purgeStaleTier2Caches(keeping: tier2Source)
            refreshRegisteredControllers()
            sessionLog("AdBlockManager: ready — \(cached.lists.count) list(s) from cache "
                + "(\(sources.fileCount) file(s), unchanged) — total \(Self.ms(since: t0))ms")
            return
        }

        // 3. Cache miss: parse + convert (off main), then compile each chunk. This is the slow
        //    path (seconds), so surface a small "updating…" panel while it runs.
        AdBlockUpdateOverlay.shared.show()
        AdBlockUpdateOverlay.shared.update(status: "Reading filter lists…", progress: nil)
        defer { AdBlockUpdateOverlay.shared.hide() }
        let combined = sources.combined
        let converted = await Task.detached(priority: .userInitiated) { Self.convert(combined) }.value
        applyTier2(converted.tier2)
        let tier2Source = tier2CacheName(hash: sources.hash)
        writeTier2Cache(name: tier2Source, rules: converted.tier2)
        purgeStaleTier2Caches(keeping: tier2Source)

        // Block lists first, then the hide lists; identifiers follow that order.
        let chunks = converted.blockLists.map { ($0.blocks, $0.exceptions) } + converted.hideChunks.map { ($0, [CBEntry]()) }
        let jobs = chunks.enumerated().map { index, chunk in
            AdBlockListCompiler.Job(identifier: baseIdentifier + String(index), core: chunk.0, exceptions: chunk.1)
        }
        let compileStart = Date()
        let outcome = await AdBlockListCompiler.compile(jobs, baseIdentifier: baseIdentifier) { done, total in
            let fraction = Double(done) / Double(total)
            AdBlockUpdateOverlay.shared.update(
                status: "Compiling filter lists… \(Int((fraction * 100).rounded()))%",
                progress: fraction)
        }
        let compileMs = Self.ms(since: compileStart)

        compiledLists = outcome.lists
        await AdBlockListCompiler.purge(prefix: identifierPrefix, keeping: Set(outcome.identifiers))
        refreshRegisteredControllers()

        let s = converted.stats
        sessionLog("AdBlockManager: ready — \(outcome.lists.count) list(s) compiled (\(converted.blockLists.count) block + \(converted.hideChunks.count) hide) from \(sources.fileCount) file(s) — "
            + "block=\(s.networkBlock) except=\(s.networkException) hide(tier1)=\(s.cosmeticTier1) "
            + "tier2=\(s.tier2) unsupported=\(s.unsupported) regexErrors=\(s.errors) dropped=\(outcome.droppedEntries) — "
            + "parse \(converted.parseMs)ms, convert \(converted.convertMs)ms, "
            + "compile \(compileMs)ms (\(outcome.helperCount) helper(s): \(outcome.timing)), total \(Self.ms(since: t0))ms")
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

    /// Deepscape's own filters, for sites the installed lists can't handle in WebKit.
    private nonisolated static let bundledFiltersURL = Bundle.main.resourceURL?
        .appendingPathComponent("resources/adblock/deepscape-filters.txt")

    /// Read every `.txt` in the rules dir (sorted, merged), then Deepscape's own filters, and hash
    /// the result. Cheap enough to run on every launch; the hash drives the compiled-list cache
    /// lookup, so an app update that changes the bundled filters recompiles. The bundled filters
    /// join only when the folder holds a list, so an empty folder still means no blocking.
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
        if !parts.isEmpty, let url = bundledFiltersURL, let text = try? String(contentsOf: url, encoding: .utf8) {
            parts.append(text)
        }
        let combined = parts.joined(separator: "\n")
        let digest = SHA256.hash(data: Data(combined.utf8))
        let hash = digest.map { String(format: "%02x", $0) }.joined().prefix(16).description
        return Sources(combined: combined, hash: hash, fileCount: files.count)
    }

    private struct Converted: Sendable {
        /// Network lists from `BlockListPlanner`: blocks, then the exceptions that can cancel them.
        /// Kept apart so a list that overflows can be split without stranding an exception from
        /// its blocks.
        var blockLists: [BlockListPlanner.List]
        /// css-display-none hide lists, pre-split at `maxHidesPerList` and split further at
        /// compile time if a list still overflows WebKit's NFA limit. No exceptions.
        var hideChunks: [[CBEntry]]
        var tier2: [InjectedRule]
        var stats: ConversionStats
        var parseMs: Int
        var convertMs: Int
    }

    /// The heavy parse → convert → chunk pipeline. Only runs on a cache miss. JSON encoding is
    /// left to `AdBlockListCompiler` (per list, in parallel), so a list that fails can be split
    /// and re-encoded without redoing the whole pass.
    private nonisolated static func convert(_ combined: String) -> Converted {
        let parseStart = Date()
        let parsed = FilterRuleParser.parseLines(combined)
        let parseMs = ms(since: parseStart)
        let convertStart = Date()
        let result = ContentBlockerConverter.convert(parsed)
        let convertMs = ms(since: convertStart)
        let blockLists = BlockListPlanner.plan(result, maxEntries: maxBlocksPerList,
                                               maxUnanchoredBlocks: maxUnanchoredBlocksPerList)
        var hideChunks: [[CBEntry]] = []
        for start in stride(from: 0, to: result.hideEntries.count, by: maxHidesPerList) {
            let end = min(start + maxHidesPerList, result.hideEntries.count)
            hideChunks.append(Array(result.hideEntries[start..<end]))
        }
        return Converted(
            blockLists: blockLists,
            hideChunks: hideChunks,
            tier2: result.tier2Rules,
            stats: result.stats,
            parseMs: parseMs,
            convertMs: convertMs
        )
    }

    // MARK: - Tier-2 injected engine (Phases B & C)

    /// Store the tier-2 rule set and (re)build the injected user scripts from it. Rebuilds are
    /// cheap (encode a few thousand small rules + string-concat the JS) so it's fine to call
    /// on every recompile.
    private func applyTier2(_ rules: [InjectedRule]) {
        tier2Rules = rules
        let scripts = AdBlockUserScripts.build(from: rules)
        cosmeticUserScript = scripts.cosmetic
        scriptletUserScript = scripts.scriptlet
        let scriptletCount = rules.filter { $0.kind == .scriptlet || $0.kind == .scriptletException }.count
        let rewriteCount = rules.filter { $0.kind == .requestRewrite }.count
        let cosmeticCount = rules.count - scriptletCount - rewriteCount
        sessionLog("AdBlockManager: tier-2 scripts built — cosmetic=\(cosmeticCount) scriptlet=\(scriptletCount) requestRewrite=\(rewriteCount)")
    }

    /// Load the cached parsed tier-2 rules for `name`, or nil on a miss/corrupt file.
    private func loadTier2Cache(name: String) -> [InjectedRule]? {
        let url = tier2CacheDir.appendingPathComponent(name + ".json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode([InjectedRule].self, from: data)
    }

    /// Persist the parsed tier-2 rules for `name` so a future tier-1 cache hit can restore the
    /// engine without re-parsing.
    private func writeTier2Cache(name: String, rules: [InjectedRule]) {
        do {
            try FileManager.default.createDirectory(at: tier2CacheDir, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(rules)
            try data.write(to: tier2CacheDir.appendingPathComponent(name + ".json"), options: .atomic)
        } catch {
            sessionLog("AdBlockManager: failed to write tier-2 cache: \(error.localizedDescription)")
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
