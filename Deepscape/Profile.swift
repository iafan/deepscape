//
//  Profile.swift
//  Deepscape
//
//  A profile is the per-tab identity that owns each app-domain's session state — the
//  isolation boundary a set of tabs share. It is deliberately NOT browser-specific: today
//  it holds a browser session (cookies, storage, cache), and it can grow terminal or other
//  per-domain sessions without changing the tabs that reference it.
//
//  A tab carries its own `ProfileKind` (see `Surface.profileKind`); a window's profile only
//  decides which profile *new* tabs get. So a private tab keeps its profile — and its
//  isolation and badge — when dragged to another window.
//
//  Not to be confused with `SessionManager`, which persists/restores the set of open
//  *windows* to disk.
//

import WebKit

/// Which profile a tab belongs to.
///
/// - `default`:  the normal, persistent profile shared by ordinary tabs.
/// - `privacy`:  an ephemeral profile — nothing is written to disk, isolated from normal
///               browsing (incognito / private mode).
/// - `automation`: an ephemeral profile of one automation connection's private windows
///               (`AutomationSession`), isolated from the user's private browsing too.
/// - `named`:    a distinct persistent profile identified by name (multiple profiles).
///               Not yet surfaced in the UI; reserved for future work.
enum ProfileKind: Hashable {
    case `default`
    case privacy
    case automation(UUID)
    case named(String)

    /// Whether the profile keeps nothing on disk and its tabs are never saved.
    var isPrivate: Bool {
        switch self {
        case .privacy, .automation: return true
        case .default, .named: return false
        }
    }

    var isAutomation: Bool {
        if case .automation = self { return true }
        return false
    }
}

/// The browser-domain session inside a profile: the state a set of browser tabs share.
/// Currently just a `WKWebsiteDataStore`, but it's the type browser code references (not a
/// bare data store) so future browser-session state can be added here.
final class BrowserSession {
    /// The store browser tabs in this profile read/write. The default (and, for now, any
    /// named) profile uses the shared persistent store; a privacy profile gets a fresh
    /// non-persistent store that keeps everything in memory — nothing touches disk, and WebKit
    /// gives it its own network process, so it's genuinely isolated from normal tabs.
    let websiteDataStore: WKWebsiteDataStore

    /// True when this session keeps nothing on disk.
    var isEphemeral: Bool { !websiteDataStore.isPersistent }

    init(kind: ProfileKind) {
        switch kind {
        case .default, .named:
            self.websiteDataStore = .default()
        case .privacy, .automation:
            self.websiteDataStore = .nonPersistent()
        }
    }
}

/// A single profile. It owns one per-app-domain session per domain — today just `browser`;
/// a `terminal` (or other) session can be added later without touching call sites, since the
/// rest of the app references the profile, not a bare data store.
final class Profile {
    let kind: ProfileKind

    /// The browser-domain session for this profile.
    let browser: BrowserSession

    // Future: `let terminal: TerminalSession` and other per-domain sessions live here.

    /// True when this profile keeps nothing on disk (its work evaporates when released, and it
    /// is never serialized). Drives history suppression and session-restore exclusion.
    var isEphemeral: Bool { kind.isPrivate }

    init(kind: ProfileKind) {
        self.kind = kind
        self.browser = BrowserSession(kind: kind)
    }
}

extension Profile {
    /// Asset-catalog image name for the privacy-mode marker — the single source of truth
    /// shared by the new-tab chooser badge (`TabTypeSelectorPane`) and the tab-pill badge
    /// (`TabStripView`). The asset carries light/dark appearance variants.
    static let privacyIconAssetName = "PrivacyMode"
}

/// Owns the app's profiles and vends them by kind. A window looks up its default profile
/// here; a tab's own profile is looked up by its `Surface.profileKind`.
///
/// A profile is created on first use and retained for the app's lifetime. So all the user's
/// private tabs share one ephemeral (in-memory) profile — matching how Safari/Chrome private
/// windows share a session with each other but not with normal browsing — and an automation
/// connection's private windows keep theirs after it ends. Neither ever touches disk.
final class ProfileManager {
    static let shared = ProfileManager()

    /// The always-present default persistent profile.
    let defaultProfile = Profile(kind: .default)

    private var profiles: [ProfileKind: Profile]

    private init() {
        profiles = [.default: defaultProfile]
    }

    /// The profile for `kind`, creating and retaining it on first request.
    func profile(for kind: ProfileKind) -> Profile {
        if let existing = profiles[kind] { return existing }
        let profile = Profile(kind: kind)
        profiles[kind] = profile
        return profile
    }
}
