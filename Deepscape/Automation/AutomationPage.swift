//
//  AutomationPage.swift
//  Deepscape
//
//  One page a program controls, for the length of one command: loads it if its tab hasn't, and
//  runs scripts in it. Everything here works in a tab that isn't showing. What's done with a page is
//  in the `AutomationPage+<Subject>` extensions.
//

import WebKit

struct AutomationPage {
    let surfaceID: UUID
    let coordinator: WebView.Coordinator
    let webView: WKWebView
    /// When the command gives up waiting.
    var deadline: Date

    /// The page of the tab holding `surfaceID`, whatever state it's in; nil when it isn't loaded.
    init?(_ surfaceID: UUID, deadline: Date) {
        guard let coordinator = SurfaceRegistry.shared.coordinator(for: surfaceID),
              let webView = coordinator.wkWebView else { return nil }
        self.surfaceID = surfaceID
        self.coordinator = coordinator
        self.webView = webView
        self.deadline = deadline
    }

    /// The page of the tab holding `surfaceID`, ready to work in. One that isn't loaded is loaded
    /// first; one still loading only has to have begun showing, since some pages never finish.
    static func open(_ surfaceID: UUID, in controller: WindowController, deadline: Date) async throws -> AutomationPage {
        let wasLoaded = AutomationPage(surfaceID, deadline: deadline) != nil
        if !wasLoaded { controller.loadPage(ofSurface: surfaceID) }
        while true {
            guard let page = AutomationPage(surfaceID, deadline: deadline) else {
                throw AutomationError(code: "load-failed", message: "the tab has no page to load")
            }
            try page.checkHealth()
            let hasBegun = wasLoaded && page.webView.backForwardList.currentItem != nil
            if hasBegun || !page.webView.isLoading { return page }
            try await page.pause(waitingFor: "the page to load")
        }
    }

    /// The address and title, which every command that moves or reads the page returns.
    var identity: [String: Any] {
        ["url": webView.url?.absoluteString ?? "", "title": webView.title ?? ""]
    }

    // MARK: - Scripts

    /// Runs `script`, the body of an async function whose variables include `arguments`, and returns
    /// its value.
    ///
    /// The page turns the value into JSON itself: converted here, one that contains itself would
    /// recurse without end, and WebKit's Swift interface can't tell “no value” from an error.
    func run(_ script: String, arguments: [String: Any] = [:], in world: WKContentWorld) async throws -> Any {
        // The tab may have reached one of Deepscape's own pages since it was checked.
        let body = """
            if (location.protocol === "deepscape:") throw new Error("this page can’t be controlled");
            const value = await (async () => {\(script)
            })();
            return JSON.stringify(value) ?? "null";
            """
        let json: String = try await answer(waitingFor: "the script") { finish in
            webView.callAsyncJavaScript(body, arguments: arguments, in: nil, in: world) { result in
                finish(result.mapError { Self.scriptError($0) }.flatMap { value in
                    (value as? String).map { .success($0) } ?? .failure(Self.notJSON)
                })
            }
        }
        guard let value = try? JSONSerialization.jsonObject(with: Data(json.utf8), options: .fragmentsAllowed) else {
            throw Self.notJSON
        }
        return value
    }

    /// Calls a function of `AutomationPageScript` with `options`, turning trouble with the `selector`
    /// or `ref` in them into errors. With `allowsNone`, nothing matching yet isn't one.
    func callScript(_ call: String, _ options: [String: Any], allowsNone: Bool = false) async throws -> [String: Any] {
        let value = try await run(AutomationPageScript.calling(call), arguments: ["options": options],
                                  in: AutomationPageScript.world)
        let result = value as? [String: Any] ?? [:]
        if result["error"] as? String == "bad-selector" {
            throw AutomationError(code: "bad-value", message: "“selector” isn’t a CSS selector")
        }
        if result["error"] as? String == "stale" {
            let ref = options["ref"] as? String ?? ""
            throw AutomationError(code: "not-found", message: "“\(ref)” isn’t on the page; read the page again")
        }
        if let count = result["count"] as? Int, count > 0 || !allowsNone {
            let selector = options["selector"] as? String ?? ""
            throw count == 0 ? AutomationError(code: "not-found", message: "nothing matches “\(selector)”")
                : AutomationError(code: "ambiguous", message: "\(count) elements match “\(selector)”; it has to be one")
        }
        return result
    }

    private static let notJSON = AutomationError(code: "script-error", message: "the script’s value isn’t JSON")

    private static func scriptError(_ error: Error) -> Error {
        let message = (error as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String
        return AutomationError(code: "script-error", message: message ?? error.localizedDescription)
    }

    // MARK: - Waiting

    /// Throws when nothing can come of the page: a dialog holds it, or it failed to load.
    func checkHealth() throws {
        try checkDialogs()
        if let error = coordinator.navigationError {
            throw AutomationError(code: "load-failed", message: error.message)
        }
    }

    func checkDialogs() throws {
        guard let dialog = coordinator.openDialogs.first(where: \.blocksPage) else { return }
        throw AutomationError(code: "dialog-open",
                              message: "the page is waiting for an answer to its \(dialog.kind.rawValue)",
                              details: ["dialog": dialog.description])
    }

    /// A short rest between looks at the page's state, or the error for running out of time.
    func pause(waitingFor what: String) async throws {
        guard Date() < deadline else { throw Self.timeout(what) }
        try await Task.sleep(nanoseconds: 50_000_000)
    }

    private static func timeout(_ what: String) -> AutomationError {
        AutomationError(code: "timeout", message: "timed out waiting for \(what)")
    }

    /// The first answer `start` gives, unless something ends the wait first: the deadline, a dialog,
    /// the page going away, or the task being cancelled. Later answers are dropped: WebKit can't
    /// stop a script that's running.
    func answer<Value>(
        waitingFor what: String, _ start: (@escaping (Result<Value, Error>) -> Void) -> Void
    ) async throws -> Value {
        let pending = PendingAnswer<Value>()
        let loads = coordinator.committedLoads
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                pending.continuation = continuation
                if Task.isCancelled { return pending.finish(.failure(CancellationError())) }
                start(pending.finish)
                Task {
                    while pending.continuation != nil {
                        do {
                            try checkDialogs()
                            guard coordinator.wkWebView === webView, coordinator.committedLoads == loads else {
                                throw AutomationError(code: "navigated",
                                                      message: "the page went away while the command ran")
                            }
                            try await pause(waitingFor: what)
                        } catch {
                            pending.finish(.failure(error))
                        }
                    }
                }
            }
        } onCancel: {
            Task { @MainActor in pending.finish(.failure(CancellationError())) }
        }
    }

    private final class PendingAnswer<Value> {
        var continuation: CheckedContinuation<Value, Error>?

        func finish(_ result: Result<Value, Error>) {
            continuation?.resume(with: result)
            continuation = nil
        }
    }
}

extension PageDialog {
    /// The dialog as a program sees it.
    var description: [String: Any] {
        if kind == .file { return ["type": kind.rawValue, "multiple": allowsMultiple, "folders": allowsFolders] }
        var description: [String: Any] = ["type": kind.rawValue, "message": message]
        description["defaultText"] = defaultText
        return description
    }
}
