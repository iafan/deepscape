//
//  AdBlockListCompiler.swift
//  Deepscape
//
//  Compiles converted filter chunks into WKContentRuleLists, and loads a previous compile back
//  from its cache. WebKit compiles one list at a time per process — every store shares one
//  serial queue — so a cold compile of large lists would use a single core for half a minute.
//  The lists are instead compiled by parallel `ds internal-compile-adblock` helper processes
//  into this compiler's store folder, then loaded from it. A list a helper can't compile, or
//  every list when the helpers can't run, is compiled in-process, split in half on failure.
//

import Foundation
import WebKit

@MainActor
enum AdBlockListCompiler {
    /// One list to compile: `core` entries, then a block list's `exceptions` (see
    /// `BlockListPlanner`), which stay with every half when a list is split.
    struct Job: Sendable {
        let identifier: String
        let core: [CBEntry]
        let exceptions: [CBEntry]
        var entries: [CBEntry] { core + exceptions }
    }

    struct Outcome {
        var lists: [WKContentRuleList]
        var identifiers: [String]
        /// Core entries WebKit rejected even alone, so left out.
        var droppedEntries: Int
        var helperCount: Int
        /// Where the compile's time went, for the log.
        var timing: String
    }

    /// The folder this app's compiled lists live in, which the helpers compile into.
    /// Per bundle identifier, so a debug build never shares (or purges) a stable build's lists.
    private static let storeURL: URL = {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return caches.appendingPathComponent(Bundle.main.bundleIdentifier ?? "Deepscape", isDirectory: true)
            .appendingPathComponent("AdBlockRuleLists", isDirectory: true)
    }()

    /// The identifiers of the last complete compile, written once every list of it is in the
    /// store. A list's identifier is its job's (`…-0`, `…-1`, …), with a split job's halves
    /// numbered after the last job, so the set has gaps and only this record tells a complete
    /// compile from an interrupted one.
    private static var manifestURL: URL {
        storeURL.deletingLastPathComponent().appendingPathComponent("AdBlockRuleLists.manifest.json")
    }

    private struct Manifest: Codable {
        var baseIdentifier: String
        var identifiers: [String]
    }

    static let store: WKContentRuleListStore = {
        try? FileManager.default.createDirectory(at: storeURL, withIntermediateDirectories: true)
        return WKContentRuleListStore(url: storeURL) ?? WKContentRuleListStore.default()
    }()

    // MARK: - Cache

    /// The compiled lists of the complete compile for `baseIdentifier`, or nil when there's none.
    static func loadCached(baseIdentifier: String) async -> (lists: [WKContentRuleList], identifiers: [String])? {
        guard let data = try? Data(contentsOf: manifestURL),
              let manifest = try? JSONDecoder().decode(Manifest.self, from: data),
              manifest.baseIdentifier == baseIdentifier, !manifest.identifiers.isEmpty else { return nil }
        var lists: [WKContentRuleList] = []
        for identifier in manifest.identifiers {
            guard let list = await lookUp(identifier) else { return nil }
            lists.append(list)
        }
        return (lists, manifest.identifiers)
    }

    /// Remove every list of ours (`prefix`) not in `wanted`, here and in WebKit's default store,
    /// where a build without a store of its own compiled them.
    static func purge(prefix: String, keeping wanted: Set<String>) async {
        for target in [store, WKContentRuleListStore.default()!] {
            for id in await availableIdentifiers(target) where id.hasPrefix(prefix) && !wanted.contains(id) {
                target.removeContentRuleList(forIdentifier: id) { _ in }
            }
        }
        if wanted.isEmpty { try? FileManager.default.removeItem(at: manifestURL) }
    }

    // MARK: - Compile

    /// Compile `jobs` (identifiers `baseIdentifier` + index), reporting each core entry once as
    /// its list finishes or is dropped, through `progress(done, total)`.
    static func compile(_ jobs: [Job], baseIdentifier: String,
                        progress: @escaping (Int, Int) -> Void) async -> Outcome {
        let total = max(1, jobs.reduce(0) { $0 + $1.core.count })
        var done = 0
        func advance(_ entries: Int) { done += entries; progress(done, total) }
        progress(0, total)

        let jobsByIdentifier = Dictionary(uniqueKeysWithValues: jobs.map { ($0.identifier, $0) })
        var compiled: [String: WKContentRuleList] = [:]
        var failed: [Job] = []
        var helperCount = 0

        var timing = ""
        if let results = await compileInHelpers(jobs, onCompiled: { identifier in
            if let job = jobsByIdentifier[identifier] { advance(job.core.count) }
        }) {
            helperCount = results.helperCount
            let loadStart = Date()
            defer { timing = results.timing + ", load \(ms(since: loadStart))ms" }
            for job in jobs {
                if case .some(.none) = results.outcomes[job.identifier], let list = await lookUp(job.identifier) {
                    compiled[job.identifier] = list
                } else {
                    let reason = results.outcomes[job.identifier].flatMap { $0 } ?? "no result"
                    sessionLog("AdBlockListCompiler: \(job.identifier.suffix(3)) not compiled by a helper (\(reason)) — compiling in-process")
                    failed.append(job)
                }
            }
        } else {
            failed = jobs
        }

        let fallbackStart = Date()
        // In-process, splitting on failure. Halves are numbered after the last job.
        var nextIndex = jobs.count
        var dropped = 0
        var extra: [(String, WKContentRuleList)] = []
        func compileSplitting(core: [CBEntry], exceptions: [CBEntry], identifier: String) async {
            let entries = core + exceptions
            let json = await Task.detached(priority: .userInitiated) {
                (try? ContentBlockerConverter.json(for: entries)) ?? "[]"
            }.value
            do {
                let list = try await compileInProcess(identifier: identifier, json: json)
                extra.append((identifier, list))
                advance(core.count)
            } catch {
                let reason = ((error as NSError).userInfo[NSHelpAnchorErrorKey] as? String) ?? error.localizedDescription
                if core.count > 1 {
                    sessionLog("AdBlockListCompiler: list of \(entries.count) entries rejected (\(reason)) — splitting")
                    let mid = core.count / 2
                    let first = baseIdentifier + String(nextIndex), second = baseIdentifier + String(nextIndex + 1)
                    nextIndex += 2
                    await compileSplitting(core: Array(core[..<mid]), exceptions: exceptions, identifier: first)
                    await compileSplitting(core: Array(core[mid...]), exceptions: exceptions, identifier: second)
                } else {
                    dropped += core.count
                    advance(core.count)
                    let rule = (try? ContentBlockerConverter.json(for: core)) ?? "?"
                    sessionLog("AdBlockListCompiler: dropped \(rule) — \(reason)")
                }
            }
        }
        for job in failed {
            await compileSplitting(core: job.core, exceptions: job.exceptions, identifier: job.identifier)
        }

        // Jobs in order, then any split halves.
        var lists: [WKContentRuleList] = []
        var identifiers: [String] = []
        for job in jobs {
            if let list = compiled[job.identifier] { lists.append(list); identifiers.append(job.identifier) }
        }
        for (identifier, list) in extra { lists.append(list); identifiers.append(identifier) }

        writeManifest(Manifest(baseIdentifier: baseIdentifier, identifiers: identifiers))
        if !failed.isEmpty { timing += (timing.isEmpty ? "" : ", ") + "in-process \(ms(since: fallbackStart))ms" }
        return Outcome(lists: lists, identifiers: identifiers, droppedEntries: dropped,
                       helperCount: helperCount, timing: timing)
    }

    private static func writeManifest(_ manifest: Manifest) {
        guard let data = try? JSONEncoder().encode(manifest) else { return }
        try? data.write(to: manifestURL, options: .atomic)
    }

    // MARK: - Helper processes

    /// Each job's outcome — nil for compiled, else WebKit's reason — from parallel
    /// `ds internal-compile-adblock` helpers, calling `onCompiled` as each list finishes. Nil
    /// when the helpers can't run at all (no `ds` in the bundle, no temporary folder).
    private static func compileInHelpers(
        _ jobs: [Job], onCompiled: @escaping (String) -> Void
    ) async -> (outcomes: [String: String?], helperCount: Int, timing: String)? {
        let ds = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/ds")
        guard FileManager.default.isExecutableFile(atPath: ds.path), !jobs.isEmpty else {
            sessionLog("AdBlockListCompiler: no ds helper at \(ds.path) — compiling in-process")
            return nil
        }
        let workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ds-adblock-\(UUID().uuidString)", isDirectory: true)
        do { try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true) }
        catch { return nil }
        defer { try? FileManager.default.removeItem(at: workDir) }

        // Encode and write every list's JSON in parallel; a job whose file can't be written is
        // left out of the helpers' queue and so falls back to in-process.
        let writeStart = Date()
        let files = await Task.detached(priority: .userInitiated) { writeJobFiles(jobs, to: workDir) }.value
        let writeMs = ms(since: writeStart)

        // Largest lists first, each to whichever helper is free next.
        let queue = JobQueue(jobs.filter { files[$0.identifier] != nil }
            .sorted { $0.entries.count > $1.entries.count }
            .map { ($0.identifier, files[$0.identifier]!) })
        let helperCount = min(queue.count, maxHelpers)

        var outcomes: [String: String?] = [:]
        let helpersStart = Date()
        var firstResultMs: Int?
        let onCompiled: (String) -> Void = { identifier in
            if firstResultMs == nil { firstResultMs = ms(since: helpersStart) }
            onCompiled(identifier)
        }
        await withTaskGroup(of: [String: String?].self) { group in
            for _ in 0..<helperCount {
                group.addTask { await runHelper(ds, queue: queue, onCompiled: onCompiled) }
            }
            for await results in group { outcomes.merge(results) { first, _ in first } }
        }
        let timing = "encode+write \(writeMs)ms, helpers \(ms(since: helpersStart))ms (first list after \(firstResultMs ?? 0)ms)"
        return (outcomes, helperCount, timing)
    }

    /// The helpers run on the performance cores only: a list compiled on an efficiency core
    /// takes about three times as long, and the slowest list sets the compile's length.
    private static let maxHelpers: Int = {
        var cores: Int32 = 0
        var size = MemoryLayout<Int32>.size
        if sysctlbyname("hw.perflevel0.physicalcpu", &cores, &size, nil, 0) == 0, cores > 0 { return Int(cores) }
        return max(1, ProcessInfo.processInfo.activeProcessorCount)
    }()

    /// The lists still to compile, which the helpers take from one at a time.
    private final class JobQueue {
        private var pending: [(identifier: String, file: URL)]
        init(_ pending: [(identifier: String, file: URL)]) { self.pending = pending.reversed() }
        var count: Int { pending.count }
        func take() -> (identifier: String, file: URL)? { pending.popLast() }
    }

    /// Each job's JSON file, written in parallel.
    private nonisolated static func writeJobFiles(_ jobs: [Job], to dir: URL) -> [String: URL] {
        var urls = [URL?](repeating: nil, count: jobs.count)
        urls.withUnsafeMutableBufferPointer { buffer in
            let output = buffer // each iteration writes only its own slot
            DispatchQueue.concurrentPerform(iterations: jobs.count) { index in
                let job = jobs[index]
                let url = dir.appendingPathComponent("\(job.identifier).json")
                guard let json = try? ContentBlockerConverter.json(for: job.entries),
                      (try? json.write(to: url, atomically: false, encoding: .utf8)) != nil else { return }
                output[index] = url
            }
        }
        var files: [String: URL] = [:]
        for (job, url) in zip(jobs, urls) { if let url { files[job.identifier] = url } }
        return files
    }

    /// Run one helper until the queue is empty: hand it a list, wait for its result line, hand it
    /// the next. A helper that dies leaves the list it held unreported (and so compiled
    /// in-process); the rest of the queue goes to the other helpers.
    private static func runHelper(_ ds: URL, queue: JobQueue,
                                  onCompiled: @escaping (String) -> Void) async -> [String: String?] {
        let process = Process()
        process.executableURL = ds
        process.arguments = ["internal-compile-adblock", "--store", storeURL.path]
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        // Pages wait on this compile; keep the helpers off the efficiency cores.
        process.qualityOfService = .userInitiated
        // A write to a helper that has died fails instead of raising SIGPIPE, which would kill
        // the app.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        do { try process.run() } catch {
            sessionLog("AdBlockListCompiler: couldn't start ds helper — \(error.localizedDescription)")
            return [:]
        }
        // A helper stuck in WebKit would otherwise hold every page load (see
        // `AdBlockManager.holdsNavigation`); its lists then compile in-process instead.
        let watchdog = Task {
            try? await Task.sleep(nanoseconds: 180 * 1_000_000_000)
            if !Task.isCancelled, process.isRunning {
                sessionLog("AdBlockListCompiler: ds helper \(process.processIdentifier) timed out — stopping it")
                process.terminate()
            }
        }
        defer {
            watchdog.cancel()
            try? input.fileHandleForWriting.close()
        }

        var results: [String: String?] = [:]
        var lines = output.fileHandleForReading.bytes.lines.makeAsyncIterator()
        while let job = queue.take() {
            guard (try? input.fileHandleForWriting.write(contentsOf: Data("\(job.identifier)=\(job.file.path)\n".utf8))) != nil,
                  let line = try? await lines.next() else {
                sessionLog("AdBlockListCompiler: ds helper \(process.processIdentifier) stopped before compiling \(job.identifier.suffix(3))")
                break
            }
            let parts = line.split(separator: " ", maxSplits: 2).map(String.init)
            guard parts.count >= 2, parts[1] == job.identifier else { continue }
            if parts[0] == "ok" {
                results[job.identifier] = .some(nil)
                onCompiled(job.identifier)
            } else {
                results[job.identifier] = .some(parts.count > 2 ? parts[2] : "failed")
            }
        }
        return results
    }

    private nonisolated static func ms(since date: Date) -> Int {
        Int((Date().timeIntervalSince(date) * 1000).rounded())
    }

    // MARK: - WKContentRuleListStore

    private static func lookUp(_ identifier: String) async -> WKContentRuleList? {
        await withCheckedContinuation { continuation in
            // A missing list reports an error; either way there's no list to use.
            store.lookUpContentRuleList(forIdentifier: identifier) { list, _ in
                continuation.resume(returning: list)
            }
        }
    }

    private static func compileInProcess(identifier: String, json: String) async throws -> WKContentRuleList {
        try await withCheckedThrowingContinuation { continuation in
            store.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: json) { list, error in
                if let list { continuation.resume(returning: list) }
                else { continuation.resume(throwing: error ?? CocoaError(.featureUnsupported)) }
            }
        }
    }

    private static func availableIdentifiers(_ target: WKContentRuleListStore) async -> [String] {
        await withCheckedContinuation { continuation in
            target.getAvailableContentRuleListIdentifiers { ids in
                continuation.resume(returning: ids ?? [])
            }
        }
    }
}
