//
//  PermissionStore.swift
//  Deepscape
//
//  Per-origin web permission grants, kept in a `permissions` table in the shared `data.db3`
//  (the connection is owned by `Database`). Deliberately generic: a single table with a
//  `feature` discriminator, so future per-origin grants (camera, mic, geolocation, …) become
//  new rows rather than new files or tables — "every permission an origin holds" is then one
//  `WHERE origin = ?`.
//
//  Mirrors `URLHistoryStore`'s SQLite idiom. Reads are synchronous off the in-memory cache;
//  the DB is the persistent backing.
//

import Foundation
import SQLite3

/// A per-origin decision for one feature. Absent row ⇒ `.default` (undecided).
enum PermissionStatus {
    case `default`
    case granted
    case denied
}

final class PermissionStore {
    static let shared = PermissionStore()

    /// Known feature keys (the `feature` column). Notifications today; others can adopt the
    /// same store later (e.g. replacing `WebView`'s blanket media-capture grant).
    enum Feature: String {
        case notifications
        /// A plugin app owning browser panes; the origin is the app's approval key (see
        /// `OwnedSurfaceApproval`).
        case ownedSurfaces
        /// Local pages reading files outside their own folder; the origin pairs the pages'
        /// folder with the folder they may read (see `FileAccessGrants`).
        case fileAccess
    }

    /// In-memory cache keyed by "origin\u{0}feature", loaded once at open. The consent path
    /// reads this synchronously; writes go through to SQLite immediately (grants are rare).
    private var cache: [String: (status: PermissionStatus, updatedAt: Date)] = [:]

    /// The shared `data.db3` connection; all stores query the same handle.
    private var db: OpaquePointer? { Database.shared.handle }
    private let SQLITE_TRANSIENT = Database.transient

    private init() {
        createSchema()
        loadCache()
    }

    private func key(_ origin: String, _ feature: Feature) -> String { "\(origin)\u{0}\(feature.rawValue)" }

    // MARK: - Read / Write

    func status(origin: String, feature: Feature) -> PermissionStatus {
        cache[key(origin, feature)]?.status ?? .default
    }

    /// Record a decision. `.default` clears the row (forget the decision).
    func set(_ status: PermissionStatus, origin: String, feature: Feature) {
        let k = key(origin, feature)
        if status == .default {
            cache.removeValue(forKey: k)
            delete(origin: origin, feature: feature)
            return
        }
        cache[k] = (status, Date())
        upsert(origin: origin, feature: feature, granted: status == .granted, at: Date())
    }

    /// Every decision recorded for an origin, across features — the query the single-table
    /// schema exists to make trivial. For a future "manage granted sites" UI.
    func permissions(forOrigin origin: String) -> [(feature: Feature, status: PermissionStatus, updatedAt: Date)] {
        cache.compactMap { entry in
            let parts = entry.key.split(separator: "\u{0}", maxSplits: 1)
            guard parts.count == 2, String(parts[0]) == origin,
                  let feature = Feature(rawValue: String(parts[1])) else { return nil }
            return (feature, entry.value.status, entry.value.updatedAt)
        }
    }

    /// Every origin granted a feature — for a feature whose origin key carries the grant's
    /// scope, so a lookup has to examine each grant (see `FileAccessGrants`).
    func grantedOrigins(feature: Feature) -> [String] {
        cache.compactMap { entry in
            let parts = entry.key.split(separator: "\u{0}", maxSplits: 1)
            guard entry.value.status == .granted, parts.count == 2,
                  String(parts[1]) == feature.rawValue else { return nil }
            return String(parts[0])
        }
    }

    // MARK: - Persistence

    private func createSchema() {
        guard let db else { return }
        let create = """
            CREATE TABLE IF NOT EXISTS permissions (
                origin     TEXT NOT NULL,
                feature    TEXT NOT NULL,
                status     INTEGER NOT NULL,
                updated_at REAL NOT NULL,
                PRIMARY KEY (origin, feature)
            );
            """
        if sqlite3_exec(db, create, nil, nil, nil) != SQLITE_OK {
            sessionLog("PermissionStore: failed to create table: \(lastErrorMessage)")
        }
    }

    private func loadCache() {
        guard let db else { return }
        let sql = "SELECT origin, feature, status, updated_at FROM permissions;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            sessionLog("PermissionStore: failed to prepare load: \(lastErrorMessage)")
            return
        }
        defer { sqlite3_finalize(stmt) }

        var loaded = 0
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let cOrigin = sqlite3_column_text(stmt, 0),
                  let cFeature = sqlite3_column_text(stmt, 1),
                  let feature = Feature(rawValue: String(cString: cFeature)) else { continue }
            let origin = String(cString: cOrigin)
            let status: PermissionStatus = sqlite3_column_int64(stmt, 2) != 0 ? .granted : .denied
            let updatedAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 3))
            cache[key(origin, feature)] = (status, updatedAt)
            loaded += 1
        }
        sessionLog("PermissionStore: loaded \(loaded) permission(s)")
    }

    private func upsert(origin: String, feature: Feature, granted: Bool, at date: Date) {
        guard let db else { return }
        let sql = """
            INSERT INTO permissions (origin, feature, status, updated_at)
            VALUES (?, ?, ?, ?)
            ON CONFLICT(origin, feature) DO UPDATE SET
                status = excluded.status,
                updated_at = excluded.updated_at;
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            sessionLog("PermissionStore: failed to prepare upsert: \(lastErrorMessage)")
            return
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, origin, -1, SQLITE_TRANSIENT)
        sqlite3_bind_text(stmt, 2, feature.rawValue, -1, SQLITE_TRANSIENT)
        sqlite3_bind_int64(stmt, 3, granted ? 1 : 0)
        sqlite3_bind_double(stmt, 4, date.timeIntervalSince1970)
        if sqlite3_step(stmt) != SQLITE_DONE {
            sessionLog("PermissionStore: upsert failed for \(origin)/\(feature.rawValue): \(lastErrorMessage)")
        }
    }

    private func delete(origin: String, feature: Feature) {
        guard let db else { return }
        let sql = "DELETE FROM permissions WHERE origin = ? AND feature = ?;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, origin, -1, SQLITE_TRANSIENT)
        sqlite3_bind_text(stmt, 2, feature.rawValue, -1, SQLITE_TRANSIENT)
        sqlite3_step(stmt)
    }

    private var lastErrorMessage: String { Database.shared.lastErrorMessage }
}
