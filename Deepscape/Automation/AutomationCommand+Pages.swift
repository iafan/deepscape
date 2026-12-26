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

    /// Takes the page of `tab` to `url`, or by `action`: `back`, `forward` or `reload`. Returns once
    /// the page has loaded; with `wait` false, at once.
    static func navigate(_ parameters: [String: Any], _ session: AutomationSession) throws -> Work {
        let destination = try destination(parameters)
        let waits = try parameters["wait"].map { try Value.flag($0, "wait") } ?? true
        return try inTab(parameters, session) { controller, surfaceID, deadline in
            guard case .url(let url) = destination else {
                return try await AutomationPage.open(surfaceID, in: controller, deadline: deadline)
                    .navigate(to: destination, waits: waits)
            }
            // The page there needn't have loaded, or even be able to.
            let isFirst = AutomationPage(surfaceID, deadline: deadline) == nil
                && controller.startPage(ofSurface: surfaceID, at: url)
            guard let page = AutomationPage(surfaceID, deadline: deadline) else {
                throw AutomationError(code: "load-failed", message: "the tab has no page to load")
            }
            guard isFirst else { return try await page.navigate(to: destination, waits: waits) }
            return waits ? try await page.arrive(at: destination, started: 0, committed: 0) : page.identity
        }
    }

    private static func destination(_ parameters: [String: Any]) throws -> AutomationPage.Destination {
        switch (parameters["url"], parameters["action"]) {
        case (let value?, nil):
            guard let text = value as? String, let url = URL(string: text), let scheme = url.scheme?.lowercased(),
                  ["http", "https", "file", "about", "data"].contains(scheme) else {
                throw Value.badValue("url", "a full address, such as “https://example.com”")
            }
            return .url(url)
        case (nil, "back" as String): return .back
        case (nil, "forward" as String): return .forward
        case (nil, "reload" as String): return .reload
        case (nil, _?): throw Value.badValue("action", "“back”, “forward” or “reload”")
        default: throw AutomationError(code: "bad-request", message: "give either “url” or “action”")
        }
    }

    /// Waits until the page of `tab` has a visible element matching `selector`, shows `text`, has
    /// `url` in its address, or has loaded (`state`); with `gone`, until one of the first three no
    /// longer holds.
    static func waitFor(_ parameters: [String: Any], _ session: AutomationSession) throws -> Work {
        let given = ["selector", "text", "url", "state"].filter { parameters[$0] != nil }
        guard let key = given.first, given.count == 1 else {
            throw AutomationError(code: "bad-request", message: "give one of “selector”, “text”, “url” and “state”")
        }
        guard let value = try Value.text(parameters[key] ?? NSNull(), key) else {
            throw Value.badValue(key, "a string that isn’t blank")
        }
        let gone = try parameters["gone"].map { try Value.flag($0, "gone") } ?? false
        let condition: AutomationPage.Condition
        switch key {
        case "selector": condition = .selector(value)
        case "text": condition = .text(value)
        case "url": condition = .url(value)
        default:
            guard value == "loaded", !gone else { throw Value.badValue("state", "“loaded”, without “gone”") }
            condition = .loaded
        }
        return try onPage(parameters, session) { try await $0.wait(for: condition, gone: gone) }
    }

    /// Returns what the page of `tab` says, or the one element of it matching `selector`: as an
    /// `outline`, plain `text` or `html`.
    static func readPage(_ parameters: [String: Any], _ session: AutomationSession) throws -> Work {
        guard let format = (parameters["format"] ?? "outline") as? String,
              let format = AutomationPage.Format(rawValue: format) else {
            throw Value.badValue("format", "“outline”, “text” or “html”")
        }
        let selector = try parameters["selector"].flatMap { try Value.text($0, "selector") }
        return try onPage(parameters, session) { try await $0.read(format, selector: selector) }
    }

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

    /// Takes a picture of the page of `tab`, or of the one element of it matching `selector`, as `png`
    /// or `jpeg`. Saves it to `file`, or returns it as base64.
    static func screenshot(_ parameters: [String: Any], _ session: AutomationSession) throws -> Work {
        let selector = try parameters["selector"].flatMap { try Value.text($0, "selector") }
        let file = try parameters["file"].map { try AutomationFile.path($0) }
        let overwrite = try AutomationFile.overwrites(parameters)
        var format = AutomationPage.ImageFormat(fileName: file ?? "")
        if let value = parameters["format"] {
            guard let given = (value as? String).flatMap(AutomationPage.ImageFormat.init(rawValue:)) else {
                throw Value.badValue("format", "“png” or “jpeg”")
            }
            format = given
        }
        return try onPage(parameters, session) { page in
            let picture = try await page.screenshot(of: selector, format: format)
            var result: [String: Any] = ["width": picture.width, "height": picture.height, "cropped": picture.isCropped]
            if let file {
                try AutomationFile.write(picture.data, to: file, overwrite: overwrite)
                result["file"] = file
            } else {
                guard picture.data.count < maxImage else {
                    throw AutomationError(code: "too-large",
                                          message: "the image is too large for a reply; save it to a “file”")
                }
                result["image"] = picture.data.base64EncodedString()
            }
            return result
        }
    }

    /// As base64, this still fits in what a connection may hold for its program to read.
    private static let maxImage = 16 << 20

    /// Answers the dialog the page of `tab` is waiting on: OK or, with `accept` false, Cancel.
    /// `text` is a prompt's answer; without it, the prompt's own default counts.
    static func answerDialog(_ parameters: [String: Any], _ session: AutomationSession) throws -> Work {
        let accept = try parameters["accept"].map { try Value.flag($0, "accept") } ?? true
        let text = try parameters["text"].map { value in
            guard let text = value as? String else { throw Value.badValue("text", "a string") }
            return text
        }
        return try inTab(parameters, session) { controller, surfaceID, deadline in
            guard let dialog = AutomationPage(surfaceID, deadline: deadline)?.coordinator.openDialogs.first else {
                throw AutomationError(code: "no-dialog", message: "the page has no dialog open")
            }
            guard text == nil || (dialog.kind == .prompt && accept) else {
                throw AutomationError(code: "bad-request", message: "“text” is for accepting a prompt")
            }
            dialog.answer(accept, text)
            // The ring calls the user to a dialog that's settled.
            if let tab = controller.tabID(forSurface: surfaceID) {
                EventBus.shared.clear(sourceTabID: tab, type: "dialog")
            }
            return dialog.description
        }
    }

    // MARK: - Reaching the page

    /// Carries out `command` on the page of `tab`, once the program may control it and it's loaded.
    private static func onPage(_ parameters: [String: Any], _ session: AutomationSession,
                               _ command: @escaping (AutomationPage) async throws -> [String: Any]) throws -> Work {
        try inTab(parameters, session) { controller, surfaceID, deadline in
            try await command(AutomationPage.open(surfaceID, in: controller, deadline: deadline))
        }
    }

    /// Carries out `command` in `tab`, once the program may control its page, loaded or not.
    private static func inTab(
        _ parameters: [String: Any], _ session: AutomationSession,
        _ command: @escaping (WindowController, _ surfaceID: UUID, _ deadline: Date) async throws -> [String: Any]
    ) throws -> Work {
        let timeout = try timeout(parameters)
        return .running {
            let (controller, surfaceID) = try await session.findPage(parameters)
            // Counted from here, so the time the user takes to answer isn't part of it.
            let deadline = Date() + timeout
            return try await SurfaceControlStore.shared.whileBusy(surfaceID) {
                try await command(controller, surfaceID, deadline)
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
