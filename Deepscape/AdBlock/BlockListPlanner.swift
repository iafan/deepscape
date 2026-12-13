//
//  BlockListPlanner.swift
//  Deepscape
//
//  Splits a conversion's network rules into WebKit content rule lists. A list holds at most
//  `maxEntries` entries (WebKit's NFA compiler fails past a size that varies with content), and
//  an `@@` exception — `ignore-previous-rules` — only cancels earlier blocks in its own list, so
//  every list must carry each exception that could cancel one of its blocks.
//
//  Copying every exception (~4,400) into every list would make those copies three quarters of
//  the compile. Most rules are anchored to a host (`||ads.example.com^`), and
//  an anchored exception can only cancel blocks whose hosts overlap its own — equal, or one a
//  subdomain of the other. So anchored blocks are grouped by host, and each list gets only the
//  anchored exceptions related to its hosts, plus every unanchored exception. Unanchored blocks
//  can match any host, so their lists carry every exception. `$important` blocks go in a list
//  of their own, with no exception that could cancel them.
//

import Foundation

nonisolated enum BlockListPlanner {
    struct List: Equatable, Sendable {
        /// Block entries, applied first.
        var blocks: [CBEntry]
        /// The exceptions that can cancel `blocks`, after them in the list.
        var exceptions: [CBEntry]
    }

    /// `maxUnanchoredBlocks` caps the blocks of a list of unanchored ones (`/ads/*`), which
    /// compile several times slower than anchored blocks: kept smaller, such a list doesn't
    /// hold up a parallel compile.
    static func plan(_ result: ConversionResult, maxEntries: Int, maxUnanchoredBlocks: Int) -> [List] {
        let exceptions = result.exceptionEntries
        let unanchoredExceptions = exceptions.indices.filter { result.exceptionHosts[$0] == nil }

        // Anchored exceptions by host, and by every suffix of their host (which covers a block
        // host they're equal to or a subdomain of).
        var exceptionsByHost: [String: [Int]] = [:]
        var exceptionsUnder: [String: [Int]] = [:]
        for (index, host) in result.exceptionHosts.enumerated() {
            guard let host else { continue }
            exceptionsByHost[host, default: []].append(index)
            for suffix in suffixes(of: host) { exceptionsUnder[suffix, default: []].append(index) }
        }
        var relatedCache: [String: [Int]] = [:]
        func related(to host: String) -> [Int] {
            if let cached = relatedCache[host] { return cached }
            // Exceptions on this host or a subdomain of it, and on any domain above it.
            var indices = exceptionsUnder[host] ?? []
            for suffix in suffixes(of: host).dropFirst() { indices += exceptionsByHost[suffix] ?? [] }
            relatedCache[host] = indices
            return indices
        }

        var lists: [List] = []
        // Anchored blocks, grouped by host — sorting by reversed labels puts a site's
        // subdomains together — so each list relates to few exceptions.
        var anchored: [(key: String, host: String, index: Int)] = []
        var unanchored: [Int] = []
        for (index, host) in result.blockHosts.enumerated() {
            if let host {
                anchored.append((reversedLabels(host), host, index))
            } else {
                unanchored.append(index)
            }
        }
        anchored.sort { $0.key != $1.key ? $0.key < $1.key : $0.index < $1.index }
        var blocks: [CBEntry] = []
        var relatedExceptions = Set<Int>()
        func flush() {
            guard !blocks.isEmpty else { return }
            let indices = unanchoredExceptions + relatedExceptions.sorted()
            lists.append(List(blocks: blocks, exceptions: indices.map { exceptions[$0] }))
            blocks = []
            relatedExceptions = []
        }
        for (_, host, index) in anchored {
            let new = related(to: host).filter { !relatedExceptions.contains($0) }
            let size = blocks.count + 1 + unanchoredExceptions.count + relatedExceptions.count + new.count
            if size > maxEntries { flush() }
            blocks.append(result.blockEntries[index])
            relatedExceptions.formUnion(new)
        }
        flush()

        // Unanchored blocks, each list with every exception — a cost every such list pays in
        // full, so the blocks are spread evenly over as few lists as the cap allows rather than
        // leaving a small remainder list.
        let budget = max(1, min(maxUnanchoredBlocks, maxEntries - exceptions.count))
        let listCount = (unanchored.count + budget - 1) / budget
        for list in 0..<listCount {
            let lower = unanchored.count * list / listCount
            let slice = unanchored[lower..<unanchored.count * (list + 1) / listCount]
            lists.append(List(blocks: slice.map { result.blockEntries[$0] }, exceptions: exceptions))
        }

        for start in stride(from: 0, to: result.importantEntries.count, by: maxEntries) {
            let end = min(start + maxEntries, result.importantEntries.count)
            lists.append(List(blocks: Array(result.importantEntries[start..<end]), exceptions: []))
        }
        return lists
    }

    /// `a.b.c` → `a.b.c`, `b.c`, `c`.
    private static func suffixes(of host: String) -> [String] {
        var result = [host]
        var rest = Substring(host)
        while let dot = rest.firstIndex(of: ".") {
            rest = rest[rest.index(after: dot)...]
            result.append(String(rest))
        }
        return result
    }

    private static func reversedLabels(_ host: String) -> String {
        host.split(separator: ".").reversed().joined(separator: ".")
    }
}
