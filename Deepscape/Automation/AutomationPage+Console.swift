//
//  AutomationPage+Console.swift
//  Deepscape
//
//  Reads what a controlled page wrote to its console, from before the program came along too. WebKit
//  keeps a page's latest messages, but only its own inspector gets at them. So that's connected
//  without being shown, asked through its front end (`automation-console/script.js`), and closed: a
//  connected inspector costs memory and lets the site's code stop the page.
//
//  All of it is private to WebKit, so each part is looked up before it's used.
//

import WebKit

extension AutomationPage {
    enum ConsoleLevel: String { case debug, log, info, warning, error }

    /// The pages being read: a second program waits, or it would take the first one's inspector for
    /// the user's and have it closed under it.
    private static var beingRead: Set<UUID> = []

    /// The page's messages of `level` and above, those after `since` if given.
    func readConsole(level: ConsoleLevel, since: Double?) async throws -> [String: Any] {
        while Self.beingRead.contains(surfaceID) { try await pause(waitingFor: "another program to read the console") }
        Self.beingRead.insert(surfaceID)
        defer { Self.beingRead.remove(surfaceID) }
        while true {
            do {
                return identity.merging(try await readOnce(level: level, since: since)) { $1 }
            } catch let error as AutomationError where error.code == "navigated" && coordinator.wkWebView === webView {
                // Another page has come, whose messages are the ones to read.
                try await pause(waitingFor: "the page to load")
            }
        }
    }

    private func readOnce(level: ConsoleLevel, since: Double?) async throws -> [String: Any] {
        guard webView.responds(to: Selector(("_inspector"))),
              let inspector = webView.value(forKey: "_inspector") as? NSObject,
              ["connect", "close", "isConnected", "isVisible", "inspectorWebView"]
                .allSatisfy({ inspector.responds(to: Selector(($0))) }),
              let script = Self.consoleScript, let keepDebuggerOff = Self.keepDebuggerOffScript
        else { throw Self.unreadable }

        let loads = coordinator.committedLoads
        // One that's connected already is the user's: it stays open, and keeps its debugger.
        let isUsers = inspector.value(forKey: "isConnected") as? Bool == true
        if !isUsers { inspector.perform(Selector(("connect"))) }
        defer {
            // Nor is one closed that the user has brought up meanwhile.
            if !isUsers, inspector.value(forKey: "isVisible") as? Bool != true {
                inspector.perform(NSSelectorFromString("close"))
            }
        }
        guard let front = inspector.value(forKey: "inspectorWebView") as? WKWebView else { throw Self.unreadable }
        if !isUsers {
            front.configuration.userContentController.addUserScript(
                WKUserScript(source: keepDebuggerOff, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        try await waitUntilReady(front, isUsers: isUsers)

        let arguments: [String: Any] = ["level": level.rawValue, "since": since ?? NSNull()]
        let json: String = try await answer(waitingFor: "the console") { finish in
            front.callAsyncJavaScript(script, arguments: arguments, in: nil, in: .page) { result in
                switch result {
                case .success(let value as String): finish(.success(value))
                default: finish(.failure(Self.unreadable))
                }
            }
        }
        guard let result = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else {
            throw Self.unreadable
        }
        // The messages could be the last page's, or both pages'.
        guard coordinator.committedLoads == loads else {
            throw AutomationError(code: "navigated", message: "the page went away while its console was read")
        }
        return result
    }

    /// How long the front end may take to load, in seconds: usually it's a fifth of one.
    private static let frontEndWait: TimeInterval = 10

    /// Waits for the front end to load. Right after an earlier read, it's still that one's for a
    /// moment, marked as used.
    private func waitUntilReady(_ front: WKWebView, isUsers: Bool) async throws {
        let isReady = "typeof WI === 'object' && !!WI.mainTarget && !!WI.mainTarget.ConsoleAgent"
            + (isUsers ? "" : " && window.__dsKeepsDebuggerOff === true && !window.__dsUsed")
        let limit = Date() + Self.frontEndWait
        while true {
            let answer: Bool = try await answer(waitingFor: "the console") { finish in
                front.evaluateJavaScript(isReady) { value, _ in finish(.success(value as? Bool ?? false)) }
            }
            if answer { return }
            guard Date() < limit else { throw Self.unreadable }
            try await pause(waitingFor: "the console")
        }
    }

    private static let consoleScript = JSPreprocessor.load("automation-console/script.js")
    private static let keepDebuggerOffScript = JSPreprocessor.load("automation-console/keep-debugger-off.js")

    private static let unreadable = AutomationError(
        code: "failed", message: "the console can’t be read in this version of macOS")
}
