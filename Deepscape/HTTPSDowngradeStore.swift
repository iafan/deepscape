//
//  HTTPSDowngradeStore.swift
//  Deepscape
//
//  Hosts HTTPSUpgradeManager has found to be http-only, kept in an `https_downgraded_hosts`
//  table in the shared `data.db3` (the connection is owned by `Database`). Persisting them means
//  a site whose https port silently drops connections costs the upgrade timeout once per expiry
//  window, rather than once per app launch.
//
//  Mirrors `PermissionStore`'s SQLite idiom. The manager keeps the in-memory copy; this type is
//  only the persistent backing.
//

import Foundation
import SQLite3

final class HTTPSDowngradeStore {
    static let shared = HTTPSDowngradeStore()

    /// The shared `data.db3` connection; all stores query the same handle.
    private var db: OpaquePointer? { Database.shared.handle }
    private let SQLITE_TRANSIENT = Database.transient

    private init() {
        createSchema()
    }

    /// Every host downgraded at or after `cutoff`, with when it was downgraded. Older rows are
    /// deleted on the way, so the table only ever holds hosts still inside the expiry window.
    func load(since cutoff: Date) -> [String: Date] {
        guard let db else { return [:] }
        exec("DELETE FROM https_downgraded_hosts WHERE downgraded_at < \(cutoff.timeIntervalSince1970);")

        let sql = "SELECT host, downgraded_at FROM https_downgraded_hosts;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            sessionLog("HTTPSDowngradeStore: failed to prepare load: \(lastErrorMessage)")
            return [:]
        }
        defer { sqlite3_finalize(stmt) }

        var hosts: [String: Date] = [:]
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let cHost = sqlite3_column_text(stmt, 0) else { continue }
            hosts[String(cString: cHost)] = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 1))
        }
        sessionLog("HTTPSDowngradeStore: loaded \(hosts.count) http-only host(s)")
        return hosts
    }

    func record(host: String, at date: Date) {
        guard let db else { return }
        let sql = """
            INSERT INTO https_downgraded_hosts (host, downgraded_at) VALUES (?, ?)
            ON CONFLICT(host) DO UPDATE SET downgraded_at = excluded.downgraded_at;
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            sessionLog("HTTPSDowngradeStore: failed to prepare record: \(lastErrorMessage)")
            return
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, host, -1, SQLITE_TRANSIENT)
        sqlite3_bind_double(stmt, 2, date.timeIntervalSince1970)
        if sqlite3_step(stmt) != SQLITE_DONE {
            sessionLog("HTTPSDowngradeStore: record failed for \(host): \(lastErrorMessage)")
        }
    }

    // MARK: - Helpers

    private func createSchema() {
        exec("""
            CREATE TABLE IF NOT EXISTS https_downgraded_hosts (
                host          TEXT PRIMARY KEY,
                downgraded_at REAL NOT NULL
            );
            """)
    }

    private func exec(_ sql: String) {
        guard let db else { return }
        if sqlite3_exec(db, sql, nil, nil, nil) != SQLITE_OK {
            sessionLog("HTTPSDowngradeStore: exec failed: \(lastErrorMessage)")
        }
    }

    private var lastErrorMessage: String { Database.shared.lastErrorMessage }
}
