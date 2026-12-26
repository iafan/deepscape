//
//  AutomationPage+Reading.swift
//  Deepscape
//
//  Reads a controlled page, and waits for something to be on it, with `AutomationPageScript`.
//

import WebKit

extension AutomationPage {
    enum Format: String { case outline, text, html }

    enum Condition {
        case selector(String), text(String), url(String)
        case loaded
    }

    /// The most characters `read` returns.
    private static let readLimit = 100_000

    /// What the page, or the one element matching `selector`, says.
    func read(_ format: Format, selector: String?) async throws -> [String: Any] {
        let control = SurfaceControlStore.shared
        var options: [String: Any] = ["format": format.rawValue, "limit": Self.readLimit,
                                      "start": control.nextRef(surfaceID)]
        options["selector"] = selector
        let found = try await callScript("__dsPage.read(options)", options)
        if let next = found["nextRef"] as? Int { control.setNextRef(next, surfaceID) }
        var result = identity
        result["content"] = found["content"]
        result["truncated"] = found["truncated"]
        return result
    }

    /// Waits until `condition` holds or, with `gone`, until it doesn't. It can come true in this page
    /// or in one it leads to.
    func wait(for condition: Condition, gone: Bool) async throws -> [String: Any] {
        while true {
            try checkHealth()
            let holds: Bool
            switch condition {
            case .url(let part): holds = (webView.url?.absoluteString.contains(part) ?? false) != gone
            case .loaded: holds = !webView.isLoading && coordinator.uncommittedLoad?.navigation == nil
            case .selector(let selector): holds = try await isThere(["selector": selector], gone: gone)
            case .text(let text): holds = try await isThere(["text": text], gone: gone)
            }
            if holds { return identity }
            try await pause(waitingFor: Self.description(condition, gone: gone))
        }
    }

    /// Watches the current page for a while; false when that's over, or the page went away.
    private func isThere(_ what: [String: Any], gone: Bool) async throws -> Bool {
        let watch = min(2, max(0, deadline.timeIntervalSinceNow))
        var page = self
        // Longer than the script's own limit, for a page too busy to keep it.
        page.deadline = Date() + watch + 1
        let options = what.merging(["gone": gone, "milliseconds": watch * 1000]) { $1 }
        do {
            return try await page.callScript("__dsPage.wait(options)", options)["found"] as? Bool == true
        } catch let error as AutomationError where ["navigated", "script-error", "timeout"].contains(error.code) {
            return false
        }
    }

    private static func description(_ condition: Condition, gone: Bool) -> String {
        let what = switch condition {
        case .selector(let selector): "“\(selector)”"
        case .text(let text): "the text “\(text)”"
        case .url(let part): "an address with “\(part)”"
        case .loaded: "the page to load"
        }
        return gone ? "\(what) to go away" : what
    }
}
