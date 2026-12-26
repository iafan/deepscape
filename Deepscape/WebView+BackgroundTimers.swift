//
//  WebView+BackgroundTimers.swift
//  Deepscape
//
//  WebKit runs the timers of a page that isn't showing about once a second, which saves energy in a
//  tab nobody uses but stalls one a program is working in (see `SurfaceControlStore`). Animation
//  frames stay off in a hidden page either way.
//

import WebKit

extension WKWebView {
    /// Whether timers slow down while the page is hidden. On unless turned off here.
    func setSlowsHiddenTimers(_ slows: Bool) {
        // Private, and an unknown key raises an exception, so it's looked up first.
        let preferences = configuration.preferences
        guard preferences.responds(to: Selector(("_setHiddenPageDOMTimerThrottlingEnabled:"))) else { return }
        preferences.setValue(slows, forKey: "hiddenPageDOMTimerThrottlingEnabled")
    }
}
