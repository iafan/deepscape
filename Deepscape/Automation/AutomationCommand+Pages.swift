//
//  AutomationCommand+Pages.swift
//  Deepscape
//
//  The automation commands that work inside a page. Each goes through `AutomationSession.findPage`,
//  which asks the user before a program's first use of one of their tabs.
//

import WebKit

extension AutomationCommand {
    private typealias Value = AutomationValue

    /// Runs `script` in the page of `tab`, as the body of an async function with `args` as its
    /// variables. `world` is `page`, to reach the site's own variables, or `isolated`.
    static func runScript(_ parameters: [String: Any], _ session: AutomationSession) throws -> Work {
        guard let script = parameters["script"] as? String else { throw Value.badValue("script", "a string") }
        guard let arguments = (parameters["args"] ?? [String: Any]()) as? [String: Any] else {
            throw Value.badValue("args", "an object")
        }
        let world: WKContentWorld
        switch parameters["world"] {
        case nil, "page" as String: world = .page
        case "isolated" as String: world = .world(name: "automation")
        default: throw Value.badValue("world", "“page” or “isolated”")
        }
        return try onPage(parameters, session) { page in
            ["value": try await page.run(script, arguments: arguments, in: world)]
        }
    }

    /// Carries out `command` on the page of `tab`, once the program may control it and it's loaded.
    private static func onPage(_ parameters: [String: Any], _ session: AutomationSession,
                               _ command: @escaping (AutomationPage) async throws -> [String: Any]) throws -> Work {
        let timeout = try timeout(parameters)
        return .running {
            let (controller, surfaceID) = try await session.findPage(parameters)
            // Counted from here, so the time the user takes to answer isn't part of it.
            let deadline = Date() + timeout
            return try await SurfaceControlStore.shared.whileBusy(surfaceID) {
                try await command(AutomationPage.open(surfaceID, in: controller, deadline: deadline))
            }
        }
    }

    /// How long a page command may wait, in seconds, from `timeout` in milliseconds.
    private static func timeout(_ parameters: [String: Any]) throws -> TimeInterval {
        guard let value = parameters["timeout"] else { return 30 }
        guard !Value.isBoolean(value), let milliseconds = value as? Double, (1...300_000).contains(milliseconds) else {
            throw Value.badValue("timeout", "milliseconds, from 1 to 300000")
        }
        return milliseconds / 1000
    }
}
