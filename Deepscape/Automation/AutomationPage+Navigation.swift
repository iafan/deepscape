//
//  AutomationPage+Navigation.swift
//  Deepscape
//
//  Takes a controlled page somewhere, and tells when it has arrived.
//

import WebKit

extension AutomationPage {
    enum Destination {
        case url(URL)
        case back, forward, reload
    }

    /// Sets off for `destination`, and unless told otherwise waits until the page there has loaded.
    /// Returns the page's address and title, and the server's status if one answered.
    func navigate(to destination: Destination, waits: Bool) async throws -> [String: Any] {
        try checkDialogs()
        let started = coordinator.startedLoads
        let committed = coordinator.committedLoads
        switch destination {
        case .url(let url):
            coordinator.currentURL = url
            WebView.load(url, in: webView)
        case .back:
            guard coordinator.canNavigateBack else { throw Self.nowhere("back") }
            coordinator.navigateBack()
        case .forward:
            guard coordinator.canNavigateForward else { throw Self.nowhere("forward") }
            coordinator.navigateForward()
        case .reload:
            guard coordinator.reload() else {
                throw AutomationError(code: "load-failed", message: "there’s no page to reload")
            }
        }
        return waits ? try await arrive(at: destination, started: started, committed: committed) : identity
    }

    /// Waits until a load has brought the page somewhere, given how many had started and committed
    /// before it.
    func arrive(at destination: Destination, started: Int, committed: Int) async throws -> [String: Any] {
        // Idle for a moment, since a load can end and lead straight to another: an http address
        // tried as https first, or a page that sends the visitor on.
        var idleSince: Date?
        while true {
            let hasStarted = coordinator.startedLoads > started
            let hasArrived = coordinator.committedLoads > committed
            // An error left from before says nothing about this load until it starts.
            if hasStarted { try checkHealth() }
            if webView.isLoading || coordinator.uncommittedLoad?.navigation != nil {
                idleSince = nil
            } else {
                let idle = Date().timeIntervalSince(idleSince ?? Date())
                idleSince = idleSince ?? Date()
                if hasArrived, idle >= 0.1 {
                    // WebKit shows an empty page in place of an address it won't open, such as a
                    // blocked port, and reports no error.
                    if case .url(let url) = destination, url.scheme?.lowercased() != "about",
                       webView.url?.absoluteString == "about:blank" {
                        throw AutomationError(code: "load-failed", message: "the address is blocked")
                    }
                    return arrival(answered: true)
                }
                if idle >= 0.5 {
                    // A download, or an address that's blocked or opens another app.
                    if hasStarted { throw AutomationError(code: "load-failed", message: "the address didn’t open a page") }
                    // A place within the page, which loads nothing.
                    return arrival(answered: false)
                }
            }
            try await pause(waitingFor: "the page to load")
        }
    }

    private func arrival(answered: Bool) -> [String: Any] {
        var result = identity
        if answered { result["status"] = coordinator.responseStatus }
        return result
    }

    private static func nowhere(_ direction: String) -> AutomationError {
        AutomationError(code: "not-found", message: "there’s no page to go \(direction) to")
    }
}
