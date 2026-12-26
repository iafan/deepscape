//
//  AutomationPage.swift
//  Deepscape
//
//  One page a program controls: loads it if its tab hasn't, and runs scripts in it. Everything here
//  works in a tab that isn't showing.
//

import WebKit

struct AutomationPage {
    private let webView: WKWebView
    private let deadline: Date

    /// The page of the tab holding `surfaceID`. One that isn't loaded is loaded first; one still
    /// loading only has to have begun showing, since some pages never finish.
    static func open(_ surfaceID: UUID, in controller: WindowController, deadline: Date) async throws -> AutomationPage {
        func coordinator() -> WebView.Coordinator? { SurfaceRegistry.shared.coordinator(for: surfaceID) }
        let wasLoaded = coordinator()?.wkWebView != nil
        if !wasLoaded { controller.loadPage(ofSurface: surfaceID) }
        while true {
            guard let coordinator = coordinator(), let webView = coordinator.wkWebView else {
                throw AutomationError(code: "load-failed", message: "the tab has no page to load")
            }
            if let error = coordinator.navigationError {
                throw AutomationError(code: "load-failed", message: error.message)
            }
            let hasBegun = wasLoaded && webView.backForwardList.currentItem != nil
            if hasBegun || !webView.isLoading { return AutomationPage(webView: webView, deadline: deadline) }
            guard Date() < deadline else { throw timeout("the page to load") }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    /// Runs `script`, the body of an async function whose variables include `arguments`, and returns
    /// its value.
    ///
    /// The page turns the value into JSON itself: converted here, one that contains itself would
    /// recurse without end, and WebKit's Swift interface can't tell “no value” from an error.
    func run(_ script: String, arguments: [String: Any], in world: WKContentWorld) async throws -> Any {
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

    private static let notJSON = AutomationError(code: "script-error", message: "the script’s value isn’t JSON")

    private static func scriptError(_ error: Error) -> Error {
        let message = (error as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String
        return AutomationError(code: "script-error", message: message ?? error.localizedDescription)
    }

    // MARK: - Waiting

    private static func timeout(_ what: String) -> AutomationError {
        AutomationError(code: "timeout", message: "timed out waiting for \(what)")
    }

    /// The first answer `start` gives, unless the deadline passes or the task is cancelled first.
    /// Later answers are dropped: WebKit can't stop a script that's running.
    private func answer<Value>(
        waitingFor what: String, _ start: (@escaping (Result<Value, Error>) -> Void) -> Void
    ) async throws -> Value {
        let pending = PendingAnswer<Value>()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                pending.continuation = continuation
                if Task.isCancelled { return pending.finish(.failure(CancellationError())) }
                DispatchQueue.main.asyncAfter(deadline: .now() + max(0, deadline.timeIntervalSinceNow)) {
                    pending.finish(.failure(Self.timeout(what)))
                }
                start(pending.finish)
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
