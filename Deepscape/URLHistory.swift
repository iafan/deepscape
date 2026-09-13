//
//  URLHistory.swift
//  Deepscape
//
//  The data model and provider interfaces for URL-bar history / predictive lookup, plus
//  the pure ranking function that turns a typed query into ordered suggestions.
//
//  This file is deliberately dependency-free (Foundation only) so it compiles into both
//  the main app and the DeepscapePreview target: the dumb `URLSuggestionsView` depends on
//  these types, the SQLite-backed `URLHistoryStore` (main app) and a hardcoded stub
//  (preview) both conform to the protocols, and both rank identically because scoring
//  lives here — a single source of truth rather than a copy per provider.
//

import Foundation

/// One remembered location. Mirrors a row of `browser-history.db3`.
struct URLHistoryEntry: Identifiable, Equatable {
    var url: URL
    /// Last known page title. May be empty until a titled visit is recorded.
    var title: String
    /// When this URL was first recorded.
    var addedAt: Date
    /// When it was last visited — drives the recency tie-break.
    var lastVisited: Date
    /// How many times it's been visited — the primary ranking signal.
    var hitCount: Int

    /// Stable identity for SwiftUI lists: the URL is the primary key.
    var id: String { url.absoluteString }
}

/// The read side the URL bar depends on: given what the user has typed, return the best
/// matching remembered locations, already ranked. Synchronous by design — the URL bar
/// queries it on every keystroke, so a conforming store serves from an in-memory cache.
protocol URLHistoryProviding: AnyObject {
    /// Ranked suggestions for `query` (already trimmed by the caller is fine), best first,
    /// capped at `limit`. An empty query yields the most-hit entries; the URL bar doesn't
    /// query with an empty field (it shows no popup until something is typed).
    func suggestions(for query: String, limit: Int) -> [URLHistoryEntry]
}

/// The write side the app uses to grow history as pages are visited. Separate from the
/// read protocol so the dumb view never gets a handle that can mutate history.
protocol URLHistoryRecording: AnyObject {
    /// Record a visit to `url`, bumping its hit count and last-visited time (and creating
    /// the entry on first sight). `title`, when non-nil and non-empty, updates the stored
    /// title. Each call counts one visit, so the caller invokes it once per navigation the
    /// user made explicitly (a committed link/address load), not on every URL change.
    func recordVisit(url: URL, title: String?)
    /// Update just the stored title for an already-recorded URL (a page whose title
    /// arrives after the visit was recorded), without counting another hit.
    func updateTitle(url: URL, title: String)
    /// Forget a history entry entirely (e.g. the user deleted it from the suggestions popup).
    func removeEntry(url: URL)
}

// MARK: - Ranking

/// Pure matching + scoring, shared by every provider so ranking is identical everywhere.
enum URLHistoryRanker {
    /// How a candidate matched the query. The `weight` is a coefficient on the entry's hit
    /// count — so match quality and popularity trade off rather than one strictly overriding
    /// the other: a title match with enough visits can outrank a weaker host match. A prefix
    /// of the host is the strongest signal; a prefix of the title beats a mere substring of
    /// either; a plain substring of the URL or title is the weakest.
    private enum MatchKind {
        case hostPrefix      // query is a prefix of the host ("y" → "youtube.com")
        case titlePrefix     // query is a prefix of the page title
        case hostContains    // query appears inside the host ("tube" → "youtube.com")
        case urlContains     // query appears elsewhere in the URL (path/query)
        case titleContains   // query appears inside the page title

        var weight: Double {
            switch self {
            case .hostPrefix:    return 2.0
            case .titlePrefix:   return 1.5
            case .hostContains:  return 1.1
            case .urlContains:   return 1.0
            case .titleContains: return 1.0
            }
        }
    }

    /// Rank `entries` for `query`, best first, capped at `limit`.
    ///
    /// - An empty query returns the most-hit entries (then most-recent).
    /// - Otherwise each entry is classified by its strongest match (non-matches drop out) and
    ///   scored as `matchKind.weight × log(hitCount + 1)`, so a frequently visited weaker
    ///   match can beat a rarely visited stronger one — but with diminishing returns, so a
    ///   very high visit count can't run away with the ranking. Ties break on most-recent visit.
    static func rank(_ entries: [URLHistoryEntry], query: String, limit: Int) -> [URLHistoryEntry] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()

        guard !q.isEmpty else {
            return Array(entries.sorted { lhs, rhs in
                if lhs.hitCount != rhs.hitCount { return lhs.hitCount > rhs.hitCount }
                return lhs.lastVisited > rhs.lastVisited
            }.prefix(limit))
        }

        let scored: [(entry: URLHistoryEntry, score: Double)] = entries.compactMap { entry in
            guard let kind = matchKind(entry, query: q) else { return nil }
            return (entry, kind.weight * log(Double(entry.hitCount) + 1))
        }

        let ordered = scored.sorted { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.entry.lastVisited > rhs.entry.lastVisited
        }

        return Array(ordered.prefix(limit).map(\.entry))
    }

    /// The strongest way `entry` matches `query` (already lowercased), or nil if it doesn't.
    /// Checks run in descending weight order, so the first hit is the highest-weighted match.
    /// The host is compared with any leading `www.` dropped so "y" matches "www.youtube.com".
    private static func matchKind(_ entry: URLHistoryEntry, query q: String) -> MatchKind? {
        let host = (entry.url.host ?? "").lowercased().deletingWWWPrefix
        let title = entry.title.lowercased()
        if host.hasPrefix(q) { return .hostPrefix }
        if title.hasPrefix(q) { return .titlePrefix }
        if host.contains(q) { return .hostContains }
        if entry.url.absoluteString.lowercased().contains(q) { return .urlContains }
        if title.contains(q) { return .titleContains }
        return nil
    }
}

private extension String {
    /// The host without a leading `www.`, so a prefix query matches the bare domain.
    var deletingWWWPrefix: String {
        hasPrefix("www.") ? String(dropFirst(4)) : self
    }
}
