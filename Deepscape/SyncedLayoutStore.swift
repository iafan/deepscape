//
//  SyncedLayoutStore.swift
//  Deepscape
//
//  What this Mac knows about each file a tab is kept in (`LayoutSync`): a `synced_layouts` table in
//  the shared `data.db3`. None of it can be in the file itself, which may come from elsewhere.
//  Mirrors `PermissionStore`: reads come from a cache, writes go through to the database.
//

import Foundation
import SQLite3

final class SyncedLayoutStore {
    static let shared = SyncedLayoutStore()

    struct Record: Equatable {
        /// What Deepscape last read from the file or wrote to it (`SyncedLayout.contentHash`), which
        /// tells a change made by anything else.
        var contentHash: String?
        /// The commands and pages that may start by themselves (`SyncedLayout.approved`).
        var approved: Set<String> = []
        /// The ports the tab had last, to ask for again.
        var portBase: Int?
    }

    private var cache: [String: Record] = [:]
    private var db: OpaquePointer? { Database.shared.handle }

    private init() {
        createSchema()
        load()
    }

    /// The record of the file at `path`; nil for one this Mac hasn't synced with.
    subscript(path: String) -> Record? { cache[path] }

    /// Change the record of the file at `path`, starting one if there's none.
    func update(_ path: String, _ change: (inout Record) -> Void) {
        var record = cache[path] ?? Record()
        change(&record)
        guard record != cache[path] else { return }
        cache[path] = record
        save(record, path: path)
    }

    private func createSchema() {
        let create = """
            CREATE TABLE IF NOT EXISTS synced_layouts (
                path         TEXT PRIMARY KEY,
                content_hash TEXT,
                approved     TEXT NOT NULL DEFAULT '',
                port_base    INTEGER,
                updated_at   REAL NOT NULL
            );
            """
        guard let db, sqlite3_exec(db, create, nil, nil, nil) == SQLITE_OK else {
            return sessionLog("SyncedLayoutStore: failed to create table: \(Database.shared.lastErrorMessage)")
        }
    }

    private func load() {
        var statement: OpaquePointer?
        let sql = "SELECT path, content_hash, approved, port_base FROM synced_layouts;"
        guard let db, sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            return sessionLog("SyncedLayoutStore: failed to load: \(Database.shared.lastErrorMessage)")
        }
        defer { sqlite3_finalize(statement) }
        func text(_ column: Int32) -> String? { sqlite3_column_text(statement, column).map { String(cString: $0) } }
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let path = text(0) else { continue }
            let hasPorts = sqlite3_column_type(statement, 3) != SQLITE_NULL
            cache[path] = Record(contentHash: text(1),
                                 approved: Set((text(2) ?? "").split(separator: "\n").map(String.init)),
                                 portBase: hasPorts ? Int(sqlite3_column_int64(statement, 3)) : nil)
        }
    }

    private func save(_ record: Record, path: String) {
        var statement: OpaquePointer?
        let sql = """
            INSERT INTO synced_layouts (path, content_hash, approved, port_base, updated_at)
            VALUES (?, ?, ?, ?, ?)
            ON CONFLICT(path) DO UPDATE SET content_hash = excluded.content_hash,
                approved = excluded.approved, port_base = excluded.port_base, updated_at = excluded.updated_at;
            """
        guard let db, sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            return sessionLog("SyncedLayoutStore: failed to prepare: \(Database.shared.lastErrorMessage)")
        }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, path, -1, Database.transient)
        // Left unbound, a parameter is NULL.
        if let hash = record.contentHash { sqlite3_bind_text(statement, 2, hash, -1, Database.transient) }
        sqlite3_bind_text(statement, 3, record.approved.sorted().joined(separator: "\n"), -1, Database.transient)
        if let portBase = record.portBase { sqlite3_bind_int64(statement, 4, Int64(portBase)) }
        sqlite3_bind_double(statement, 5, Date().timeIntervalSince1970)
        if sqlite3_step(statement) != SQLITE_DONE {
            sessionLog("SyncedLayoutStore: failed to save \(path): \(Database.shared.lastErrorMessage)")
        }
    }
}
