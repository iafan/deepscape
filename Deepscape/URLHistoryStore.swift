//
//  URLHistoryStore.swift
//  Deepscape
//
//  The SQLite-backed URL history for the address bar's predictive lookup. Mirrors the
//  `SessionManager` persistence shape: an in-memory representation is the source of truth
//  the URL bar reads synchronously on every keystroke, mutations set a dirty flag, and a
//  periodic timer (plus a final flush at quit) writes changed rows to disk — so the app
//  never touches the database on the typing hot path and writes stay infrequent.
//
//  Storage is `~/.deepscape/browser-history.db3` (SQLite, native on macOS via the system
//  SQLite3 module), created automatically on first launch.
//

import Foundation
import SQLite3

final class URLHistoryStore: URLHistoryProviding, URLHistoryRecording {
    static let shared = URLHistoryStore()

    /// In-memory representation, keyed by the URL's absolute string. The URL bar queries
    /// this directly (through `suggestions`); the database is only the persistent backing.
    private var cache: [String: URLHistoryEntry] = [:]
    /// URLs whose cached entry changed since the last flush — the write set. The timer
    /// writes only these, then clears it, so a quiet interval costs nothing.
    private var dirtyKeys: Set<String> = []

    private var db: OpaquePointer?
    private var flushTimer: Timer?
    /// How often changed history is flushed to disk. Matches `SessionManager`.
    private let flushInterval: TimeInterval = 300  // 5 minutes
    private var isTerminating = false

    /// SQLite wants to copy bound text (the Swift string's buffer is transient).
    private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private var dbURL: URL {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".deepscape", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("browser-history.db3")
    }

    private init() {}

    /// Open (creating if needed) the database, load existing rows into the cache, and start
    /// the periodic flush. Call once at launch.
    func start() {
        openDatabase()
        loadCache()
        startFlushTimerIfNeeded()
    }

    // MARK: - URLHistoryProviding

    func suggestions(for query: String, limit: Int) -> [URLHistoryEntry] {
        URLHistoryRanker.rank(Array(cache.values), query: query, limit: limit)
    }

    // MARK: - URLHistoryRecording

    func recordVisit(url: URL, title: String?) {
        guard shouldRecord(url) else { return }
        let key = url.absoluteString
        let now = Date()

        if var entry = cache[key] {
            entry.hitCount += 1
            entry.lastVisited = now
            if let title, !title.isEmpty { entry.title = title }
            cache[key] = entry
        } else {
            cache[key] = URLHistoryEntry(
                url: url,
                title: title ?? "",
                addedAt: now,
                lastVisited: now,
                hitCount: 1
            )
        }
        dirtyKeys.insert(key)
    }

    /// Forget a history entry entirely — drop it from the in-memory cache and delete its row
    /// now (not via the dirty-set flush, which only upserts). A no-op for a URL not in history.
    func removeEntry(url: URL) {
        let key = url.absoluteString
        guard cache.removeValue(forKey: key) != nil else { return }
        dirtyKeys.remove(key)
        guard let db else { return }
        let sql = "DELETE FROM visits WHERE url = ?;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            debugLog("URLHistoryStore: failed to prepare delete: \(lastErrorMessage)")
            return
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, key, -1, SQLITE_TRANSIENT)
        if sqlite3_step(stmt) != SQLITE_DONE {
            debugLog("URLHistoryStore: delete failed for \(key): \(lastErrorMessage)")
        }
    }

    /// Set a title on an already-cached entry without counting a hit — a page whose title
    /// arrived after its visit was recorded. A no-op for a URL not already in history, so a
    /// redirect/auto-open page's title can't create an entry the visit itself wouldn't.
    func updateTitle(url: URL, title: String) {
        guard shouldRecord(url), !title.isEmpty else { return }
        let key = url.absoluteString
        guard var entry = cache[key], entry.title != title else { return }
        entry.title = title
        cache[key] = entry
        dirtyKeys.insert(key)
    }

    /// Only real destinations become history: http/https web pages and file:// paths, and
    /// never a search-results page (the query the user typed, not a place they chose to go).
    private func shouldRecord(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" || scheme == "file" else {
            return false
        }
        if let host = url.host?.lowercased(), host.contains("duckduckgo.com"),
           url.query?.contains("q=") == true {
            return false
        }
        return true
    }

    // MARK: - Persistence

    private func openDatabase() {
        guard sqlite3_open_v2(dbURL.path, &db,
                              SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX,
                              nil) == SQLITE_OK else {
            debugLog("URLHistoryStore: failed to open \(dbURL.path): \(lastErrorMessage)")
            db = nil
            return
        }
        let create = """
            CREATE TABLE IF NOT EXISTS visits (
                url          TEXT PRIMARY KEY,
                title        TEXT NOT NULL DEFAULT '',
                added_at     INTEGER NOT NULL,
                last_visited INTEGER NOT NULL,
                hit_count    INTEGER NOT NULL DEFAULT 0
            );
            """
        if sqlite3_exec(db, create, nil, nil, nil) != SQLITE_OK {
            debugLog("URLHistoryStore: failed to create table: \(lastErrorMessage)")
        }
    }

    /// Load every stored row into the cache. Run once at start.
    private func loadCache() {
        guard let db else { return }
        let sql = "SELECT url, title, added_at, last_visited, hit_count FROM visits;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            debugLog("URLHistoryStore: failed to prepare load: \(lastErrorMessage)")
            return
        }
        defer { sqlite3_finalize(stmt) }

        var loaded = 0
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let cURL = sqlite3_column_text(stmt, 0),
                  let url = URL(string: String(cString: cURL)) else { continue }
            let title = sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? ""
            let addedAt = Date(timeIntervalSince1970: TimeInterval(sqlite3_column_int64(stmt, 2)))
            let lastVisited = Date(timeIntervalSince1970: TimeInterval(sqlite3_column_int64(stmt, 3)))
            let hitCount = Int(sqlite3_column_int64(stmt, 4))
            cache[url.absoluteString] = URLHistoryEntry(
                url: url, title: title, addedAt: addedAt, lastVisited: lastVisited, hitCount: hitCount
            )
            loaded += 1
        }
        debugLog("URLHistoryStore: loaded \(loaded) history entry(ies)")
    }

    private func startFlushTimerIfNeeded() {
        guard flushTimer == nil else { return }
        flushTimer = Timer.scheduledTimer(withTimeInterval: flushInterval, repeats: true) { [weak self] _ in
            self?.flush()
        }
    }

    /// Write the dirty entries to disk if anything changed since the last write.
    private func flush() {
        guard !isTerminating, !dirtyKeys.isEmpty, let db else { return }
        let sql = """
            INSERT INTO visits (url, title, added_at, last_visited, hit_count)
            VALUES (?, ?, ?, ?, ?)
            ON CONFLICT(url) DO UPDATE SET
                title = excluded.title,
                last_visited = excluded.last_visited,
                hit_count = excluded.hit_count;
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            debugLog("URLHistoryStore: failed to prepare upsert: \(lastErrorMessage)")
            return
        }
        defer { sqlite3_finalize(stmt) }

        sqlite3_exec(db, "BEGIN TRANSACTION;", nil, nil, nil)
        var written = 0
        for key in dirtyKeys {
            guard let entry = cache[key] else { continue }
            sqlite3_reset(stmt)
            sqlite3_bind_text(stmt, 1, entry.url.absoluteString, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(stmt, 2, entry.title, -1, SQLITE_TRANSIENT)
            sqlite3_bind_int64(stmt, 3, Int64(entry.addedAt.timeIntervalSince1970))
            sqlite3_bind_int64(stmt, 4, Int64(entry.lastVisited.timeIntervalSince1970))
            sqlite3_bind_int64(stmt, 5, Int64(entry.hitCount))
            if sqlite3_step(stmt) == SQLITE_DONE { written += 1 }
            else { debugLog("URLHistoryStore: upsert failed for \(key): \(lastErrorMessage)") }
        }
        sqlite3_exec(db, "COMMIT;", nil, nil, nil)
        dirtyKeys.removeAll()
        debugLog("URLHistoryStore: flushed \(written) history entry(ies)")
    }

    /// Flush any pending changes and stop writing — call from `applicationWillTerminate`.
    func prepareForTermination() {
        flush()
        flushTimer?.invalidate()
        flushTimer = nil
        isTerminating = true
    }

    private var lastErrorMessage: String {
        guard let db, let msg = sqlite3_errmsg(db) else { return "unknown error" }
        return String(cString: msg)
    }
}
