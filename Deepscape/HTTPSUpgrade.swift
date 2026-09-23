//
//  HTTPSUpgrade.swift
//  Deepscape
//
//  Chrome-style HTTPS upgrading. Plaintext http main-frame navigations are transparently
//  retried over https, with silent fallback to http when https can't be reached (a
//  genuinely http-only site — including one that silently drops connections to its https port,
//  caught by `upgradeTimeout`) or when the server redirects https straight back to the same
//  http path (a server that insists on http for that resource).
//
//  This mirrors Chrome's DEFAULT "HTTPS Upgrades" — silent upgrade + silent fallback, the
//  only user-visible consequence being the "Not secure" address-bar state — not the opt-in
//  HTTPS-First warning interstitial. A general-purpose browser must still let the user reach
//  insecure sites, so this never blocks http; it only prefers https and gives up quietly.
//  (ATS is disabled in Info.plist for the same reason — see NSAllowsArbitraryLoads.)
//
//  Motivating case: docs.appian.com sits behind a TLS-terminating load balancer whose Apache
//  backend doesn't honor X-Forwarded-Proto, so https://docs.appian.com 302-redirects to
//  http://docs.appian.com/suite/help/…/ — a downgrade. Upgrading that http redirect target
//  back to https lands on the working, secure page instead of the insecure one.
//

import Foundation

/// Decides when to prefer https over a plaintext http navigation, and tracks the small amount
/// of state needed to fall back safely. Main-thread only — driven entirely from the
/// WKNavigationDelegate callbacks, which fire on the main thread.
@MainActor
final class HTTPSUpgradeManager {
    static let shared = HTTPSUpgradeManager()

    /// How long an upgraded load may go without a response from the server before it's treated
    /// as unreachable. A server that drops packets to its https port never produces a connection
    /// error, so without this the fallback waits out WebKit's own ~1 min network timeout. Covers
    /// connect + TLS + time to first response header; 3 s is ample for any live https server.
    static let upgradeTimeout: TimeInterval = 3

    /// How long a host stays known-http-only. Bounded so a site that later enables https gets
    /// upgraded again, and a false positive (an https server slower than `upgradeTimeout`) heals.
    private static let downgradeExpiry: TimeInterval = 7 * 24 * 60 * 60

    /// Hosts whose https attempt failed at the connection level (DNS/TLS/refused/timeout), with
    /// when: genuinely http-only, so future navigations skip the upgrade rather than pay a doomed
    /// https attempt on every load. Seeded from `HTTPSDowngradeStore` so this survives relaunch.
    private var downgradedHosts: [String: Date] = HTTPSDowngradeStore.shared
        .load(since: Date().addingTimeInterval(-HTTPSUpgradeManager.downgradeExpiry))

    /// https URLs we synthesized and handed to WebKit, so a provisional failure on one can fall
    /// back to its http original — and ONLY ours: a user's own https load that fails must never
    /// be silently downgraded. Cleared when the load commits or falls back.
    private var pendingUpgrades: Set<String> = []

    /// Recently-upgraded http path keys, to spot an https→http redirect back to the same path
    /// (the server insisting on http for that resource) and let http through instead of looping
    /// https↔http forever.
    private var recentUpgrades: [String: Date] = [:]

    /// How long an upgraded path stays "recent" for loop detection.
    private static let loopWindow: TimeInterval = 10

    /// The https URL to load instead of `url`, or nil to leave `url` untouched. Upgrades only
    /// plaintext http on a non-loopback host that hasn't already proven http-only or just looped.
    func upgradeTarget(for url: URL) -> URL? {
        guard url.scheme?.lowercased() == "http",
              let host = url.host?.lowercased(),
              !Self.isLoopback(host),
              !isDowngraded(host) else { return nil }

        let key = pathKey(for: url)
        pruneRecentUpgrades()
        if let at = recentUpgrades[key], Date().timeIntervalSince(at) < Self.loopWindow {
            // We upgraded this exact path moments ago and it has come back to http — the server
            // wants http here. Don't re-upgrade; let it load over http.
            return nil
        }

        guard var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        comps.scheme = "https"
        // A pinned :80 would break over TLS; drop it so the default https port is used. Any other
        // explicit port is the site's own choice and is kept.
        if comps.port == 80 { comps.port = nil }
        guard let https = comps.url else { return nil }

        recentUpgrades[key] = Date()
        pendingUpgrades.insert(https.absoluteString)
        return https
    }

    /// If `failingURL` is an https load we synthesized, the http URL to fall back to — recording
    /// the host as http-only so we stop upgrading it. Nil for any load we didn't originate, so a
    /// user's failed https navigation surfaces its error normally instead of being downgraded.
    /// `persist` is false for a privacy session, whose browsing must leave nothing on disk; the
    /// host is then remembered only until quit.
    func fallbackTarget(forFailed failingURL: URL?, persist: Bool) -> URL? {
        guard let failingURL,
              pendingUpgrades.remove(failingURL.absoluteString) != nil,
              var comps = URLComponents(url: failingURL, resolvingAgainstBaseURL: false) else { return nil }
        if let host = failingURL.host?.lowercased() {
            let now = Date()
            downgradedHosts[host] = now
            if persist { HTTPSDowngradeStore.shared.record(host: host, at: now) }
        }
        comps.scheme = "http"
        return comps.url
    }

    /// Clear the pending mark once an upgraded load commits — it neither failed nor needs a
    /// fallback, and shouldn't linger to misfire on a later, unrelated failure of the same URL.
    func noteCommitted(_ url: URL?) {
        if let s = url?.absoluteString { pendingUpgrades.remove(s) }
    }

    // MARK: - Helpers

    private func isDowngraded(_ host: String) -> Bool {
        guard let at = downgradedHosts[host] else { return false }
        if Date().timeIntervalSince(at) < Self.downgradeExpiry { return true }
        downgradedHosts[host] = nil
        return false
    }

    private func pathKey(for url: URL) -> String {
        let host = url.host?.lowercased() ?? ""
        let port = url.port.map { ":\($0)" } ?? ""
        return "\(host)\(port)\(url.path)"
    }

    private func pruneRecentUpgrades() {
        let cutoff = Date().addingTimeInterval(-Self.loopWindow)
        recentUpgrades = recentUpgrades.filter { $0.value > cutoff }
    }

    static func isLoopback(_ host: String) -> Bool {
        host == "localhost" || host.hasSuffix(".localhost")
            || host == "127.0.0.1" || host == "::1"
    }
}
