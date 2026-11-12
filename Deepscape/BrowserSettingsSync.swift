//
//  BrowserSettingsSync.swift
//  Deepscape
//
//  Keeps open web views in step with Settings. It tracks every web view `WebView.createWebView`
//  builds (browser tabs, plugin pages, popups) and, on each settings write, applies what can
//  change under a live page:
//  - WebKit preferences (`applyPreferences`) take effect immediately — WebKit forwards a
//    preference change to the page's web content process, with no reload.
//  - The user agent (`UserAgent.current`) goes out with the page's next request.
//  - Ad blocking is page-scoped, so `AdBlockManager` defers it to each tab's next main-frame
//    navigation; this only hands it the toggle.
//

import WebKit

final class BrowserSettingsSync {
    static let shared = BrowserSettingsSync()

    /// Every live web view's coordinator. Weak so closed tabs drop out on their own.
    private let coordinators = NSHashTable<WebView.Coordinator>.weakObjects()

    private init() {}

    /// Coordinators of all open web views, for participants that act on each (see `AdBlockManager`).
    var liveCoordinators: [WebView.Coordinator] { coordinators.allObjects }

    /// Track a newly created web view so later settings changes reach it.
    func register(_ coordinator: WebView.Coordinator) {
        coordinators.add(coordinator)
    }

    /// The Settings-driven WebKit preferences, the single source for both a new web view's
    /// configuration and a live update. Writes only changed values: every write to a
    /// `WKPreferences` property sends the whole preference store to the web content process,
    /// and this runs on every settings save.
    static func applyPreferences(to preferences: WKPreferences) {
        // WebKit's default (like Safari's) lets Tab visit only form fields, reaching links and
        // buttons only with Option-Tab — so a keyboard user sees no focus ring on a page of links.
        let tabFocusesLinks = AppSettings.shared.tabFocusesLinks.boolValue
        if preferences.tabFocusesLinks != tabFocusesLinks {
            preferences.tabFocusesLinks = tabFocusesLinks
        }
    }

    /// Apply the current settings to every open web view. Called on each settings write and
    /// idempotent, so an unrelated setting's save changes nothing here.
    func settingsDidChange() {
        // A web view's `configuration` is a copy, but it shares the live `WKPreferences`
        // object, so writing to it reaches the page.
        let userAgent = UserAgent.current
        for coordinator in coordinators.allObjects {
            guard let webView = coordinator.wkWebView else { continue }
            Self.applyPreferences(to: webView.configuration.preferences)
            if webView.customUserAgent != userAgent {
                webView.customUserAgent = userAgent
            }
        }
        AdBlockManager.shared.setEnabled(AppSettings.shared.enableAdblock.boolValue)
    }
}
