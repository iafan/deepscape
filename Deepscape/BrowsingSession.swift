//
//  BrowsingSession.swift
//  Deepscape
//
//  A browsing session is the isolation boundary a set of tabs share — cookies,
//  localStorage, cache, credentials. A window references one session and every browser
//  tab created in that window is handed the session's data store, so the tabs share state
//  with each other but not across sessions.
//
//  Not to be confused with `SessionManager`, which persists/restores the set of open
//  *windows* to disk. This file is about *browsing* sessions (default / privacy / named).
//

import WebKit

/// Which browsing session a window (and its tabs) belongs to.
///
/// - `default`:  the normal, persistent session shared by ordinary windows.
/// - `privacy`:  an ephemeral session — nothing is written to disk, and it's isolated from
///               normal browsing (incognito / private mode).
/// - `named`:    a distinct persistent session identified by name (multiple profiles).
///               Not yet surfaced in the UI; reserved for future work.
enum BrowsingSessionKind: Hashable {
    case `default`
    case privacy
    case named(String)
}

/// A single browsing session. Currently its only state is a `WKWebsiteDataStore`, but the
/// type is intentionally the abstraction the rest of the app references (not a bare data
/// store) so future per-session properties — a proxy, per-session settings, a display
/// name — can be added here without touching call sites.
final class BrowsingSession {
    let kind: BrowsingSessionKind

    /// The store tabs in this session read/write. The default (and, for now, any named)
    /// session uses the shared persistent store; a privacy session gets a fresh
    /// non-persistent store that keeps everything in memory — nothing touches disk, and
    /// WebKit gives it its own network process, so it's genuinely isolated from normal tabs.
    let websiteDataStore: WKWebsiteDataStore

    /// True when this session keeps nothing on disk. Drives the small policy differences
    /// beyond the data store — e.g. HTTP credentials use in-memory (`.forSession`)
    /// persistence rather than writing to the shared keychain-backed credential storage.
    var isEphemeral: Bool { !websiteDataStore.isPersistent }

    init(kind: BrowsingSessionKind) {
        self.kind = kind
        switch kind {
        case .default, .named:
            self.websiteDataStore = .default()
        case .privacy:
            self.websiteDataStore = .nonPersistent()
        }
    }
}

/// Owns the app's browsing sessions and vends them by kind. A window looks up its session
/// here; any child of that window reaches it through the window's `WindowController`.
///
/// The privacy session is created on first use and retained for the app's lifetime, so all
/// privacy windows share one ephemeral (in-memory) store — matching how Safari/Chrome
/// private windows share a session with each other but not with normal browsing. It never
/// touches disk regardless.
final class BrowsingSessionManager {
    static let shared = BrowsingSessionManager()

    /// The always-present default persistent session.
    let defaultSession = BrowsingSession(kind: .default)

    private var sessions: [BrowsingSessionKind: BrowsingSession]

    private init() {
        sessions = [.default: defaultSession]
    }

    /// The session for `kind`, creating and retaining it on first request.
    func session(for kind: BrowsingSessionKind) -> BrowsingSession {
        if let existing = sessions[kind] { return existing }
        let session = BrowsingSession(kind: kind)
        sessions[kind] = session
        return session
    }
}

extension BrowsingSession {
    /// Asset-catalog image name for the privacy-mode marker — the single source of truth
    /// shared by the new-tab chooser badge (`TabTypeSelectorPane`) and the tab-pill badge
    /// (`TabStripView`). The asset carries light/dark appearance variants.
    static let privacyIconAssetName = "PrivacyMode"
}
