//
//  Database.swift
//  Deepscape
//

import Foundation
import SQLite3

/// The app's single SQLite connection, shared by every store that persists to `data.db3`
/// (URL history, per-origin permissions, …). One connection opened once — `FULLMUTEX`, so
/// calls from different threads serialize on it — rather than a separate file and handle per
/// store. Each store owns its own tables (it creates and queries them through `handle`); this
/// type owns only the connection and the couple of primitives every store shares.
final class Database {
    static let shared = Database()

    /// SQLite copies bound text itself — the Swift string buffer is transient — so every
    /// `sqlite3_bind_text` needs this destructor. Shared so stores bind identically.
    static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    /// The open connection, or nil if it couldn't be opened. Stores prepare their statements
    /// against this and guard on it.
    private(set) var handle: OpaquePointer?

    private init() {
        let path = AppEnvironment.databaseFile.path
        guard sqlite3_open_v2(path, &handle,
                              SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX,
                              nil) == SQLITE_OK else {
            sessionLog("Database: failed to open \(path): \(lastErrorMessage)")
            handle = nil
            return
        }
    }

    /// The last SQLite error text on the connection, for logging a failed prepare/step.
    var lastErrorMessage: String {
        guard let handle, let msg = sqlite3_errmsg(handle) else { return "unknown error" }
        return String(cString: msg)
    }
}
