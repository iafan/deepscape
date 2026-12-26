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

    /// Returns what the page of `tab` says, or one element of it: as an
    /// `outline`, plain `text` or `html`.
    static func readPage(_ parameters: [String: Any], _ session: AutomationSession) throws -> Work {
        guard let format = (parameters["format"] ?? "outline") as? String,
              let format = AutomationPage.Format(rawValue: format) else {
            throw Value.badValue("format", "“outline”, “text” or “html”")
        }
        let target = try target(parameters)
        return try onPage(parameters, session) { try await $0.read(format, of: target) }
    }

    /// Returns the latest messages in the console of the page of `tab`: those of `level` and above,
    /// and after `since`, a time from an earlier result.
    static func readConsole(_ parameters: [String: Any], _ session: AutomationSession) throws -> Work {
        guard let level = (parameters["level"] ?? "debug") as? String,
              let level = AutomationPage.ConsoleLevel(rawValue: level) else {
            throw Value.badValue("level", "“debug”, “log”, “info”, “warning” or “error”")
        }
        let since = try parameters["since"].map { value in
            guard !Value.isBoolean(value), let since = value as? Double else {
                throw Value.badValue("since", "the “time” of an earlier result")
            }
            return since
        }
        return try onPage(parameters, session) { try await $0.readConsole(level: level, since: since) }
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

    /// Takes a picture of what's in view of the page of `tab`, of all of it (`full`), or of one
    /// element, as `png` or `jpeg`. Saves it to `file`, or returns it as base64.
    static func screenshot(_ parameters: [String: Any], _ session: AutomationSession) throws -> Work {
        let target = try target(parameters)
        let isFull = try parameters["full"].map { try Value.flag($0, "full") } ?? false
        guard target == nil || !isFull else {
            throw AutomationError(code: "bad-request", message: "“full” is for the page; an element is always whole")
        }
        let subject = target.map { AutomationPage.Subject.element($0) } ?? (isFull ? .page : .view)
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
            let picture = try await page.screenshot(of: subject, format: format)
            var result: [String: Any] = ["width": picture.width, "height": picture.height]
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

    /// Clicks an element of the page of `tab`, `count` times, holding `modifiers`.
    static func click(_ parameters: [String: Any], _ session: AutomationSession) throws -> Work {
        let target = try requiredTarget(parameters)
        let count = parameters["count"] ?? 1
        guard !Value.isBoolean(count), let count = count as? Int, (1...3).contains(count) else {
            throw Value.badValue("count", "1, 2 or 3")
        }
        guard let names = (parameters["modifiers"] ?? [String]()) as? [String] else {
            throw Value.badValue("modifiers", "a list")
        }
        let modifiers = names.compactMap { AutomationKeys.modifier(named: $0) }
        // ⌃-click asks for the context menu, which would open over whatever the user is doing.
        guard modifiers.count == names.count, !modifiers.contains(.control) else {
            throw Value.badValue("modifiers", "a list of “cmd”, “shift” and “option”")
        }
        return try onPage(parameters, session) {
            try await $0.click(target, count: count, modifiers: NSEvent.ModifierFlags(modifiers))
        }
    }

    /// Types `text` in the page of `tab`: into an element or, without one, where the caret is.
    static func type(_ parameters: [String: Any], _ session: AutomationSession) throws -> Work {
        guard let text = parameters["text"] as? String else { throw Value.badValue("text", "a string") }
        let target = try target(parameters)
        let clear = try parameters["clear"].map { try Value.flag($0, "clear") } ?? false
        guard !clear || target != nil else {
            throw AutomationError(code: "bad-request", message: "“clear” needs a “selector” or “ref”")
        }
        return try onPage(parameters, session) { try await $0.type(text, into: target, clear: clear) }
    }

    /// Presses `key` in the page of `tab`, in an element or, without one, wherever its focus is.
    static func pressKey(_ parameters: [String: Any], _ session: AutomationSession) throws -> Work {
        guard let name = parameters["key"] as? String, let key = AutomationKeys.press(named: name) else {
            throw Value.badValue("key", "a character or a key’s name, such as “enter” or “cmd+a”")
        }
        let target = try target(parameters)
        return try onPage(parameters, session) { try await $0.press(key, in: target) }
    }

    /// Picks the option with `value` or `label` in a `<select>` of the page of `tab`.
    static func selectOption(_ parameters: [String: Any], _ session: AutomationSession) throws -> Work {
        let target = try requiredTarget(parameters)
        let given = ["value", "label"].filter { parameters[$0] != nil }
        guard let key = given.first, given.count == 1 else {
            throw AutomationError(code: "bad-request", message: "give either “value” or “label”")
        }
        guard let option = parameters[key] as? String else { throw Value.badValue(key, "a string") }
        return try onPage(parameters, session) { try await $0.select([key: option], in: target) }
    }

    /// Answers what the page of `tab` is asking: OK or, with `accept` false, Cancel. `text` is a
    /// prompt's answer; without it, the prompt's own default counts. `files` is a file picker's.
    static func answerDialog(_ parameters: [String: Any], _ session: AutomationSession) throws -> Work {
        let accept = try parameters["accept"].map { try Value.flag($0, "accept") } ?? true
        let text = try parameters["text"].map { value in
            guard let text = value as? String else { throw Value.badValue("text", "a string") }
            return text
        }
        let files = try parameters["files"].map { value in
            guard let paths = value as? [String], !paths.isEmpty else {
                throw Value.badValue("files", "a list of paths")
            }
            return try paths.map { URL(fileURLWithPath: try Value.absolutePath($0, "files")) }
        }
        return try inTab(parameters, session) { controller, surfaceID, deadline in
            let open = AutomationPage(surfaceID, deadline: deadline)?.coordinator.openDialogs ?? []
            guard let dialog = open.first(where: \.blocksPage) ?? open.first else {
                throw AutomationError(code: "no-dialog", message: "the page has no dialog open")
            }
            guard text == nil || (dialog.kind == .prompt && accept) else {
                throw AutomationError(code: "bad-request", message: "“text” is for accepting a prompt")
            }
            guard (files != nil) == (dialog.kind == .file && accept) else {
                throw AutomationError(code: "bad-request",
                                      message: "“files” is for accepting a file picker, which needs it")
            }
            if let files { try check(files, for: dialog) }
            dialog.answer(accept ? .accept(text: text, files: files ?? []) : .cancel)
            // The ring calls the user to a dialog that's settled.
            if let tab = controller.tabID(forSurface: surfaceID) {
                EventBus.shared.clear(sourceTabID: tab, type: "dialog")
            }
            return dialog.description
        }
    }

    private static func check(_ files: [URL], for picker: PageDialog) throws {
        guard files.count == 1 || picker.allowsMultiple else {
            throw AutomationError(code: "bad-request", message: "the page takes only one file")
        }
        for file in files {
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: file.path, isDirectory: &isFolder) else {
                throw AutomationError(code: "file-error", message: "there’s no file \(file.path)")
            }
            guard !isFolder.boolValue || picker.allowsFolders else {
                throw AutomationError(code: "file-error", message: "\(file.path) is a folder")
            }
        }
    }

    // MARK: - Naming an element

    /// The element a request names by `selector` or `ref`, if it does.
    private static func target(_ parameters: [String: Any]) throws -> AutomationPage.Target? {
        let selector = try parameters["selector"].flatMap { try Value.text($0, "selector") }
        let ref = try parameters["ref"].flatMap { try Value.text($0, "ref") }
        guard selector == nil || ref == nil else {
            throw AutomationError(code: "bad-request", message: "give either “selector” or “ref”")
        }
        return selector.map { .selector($0) } ?? ref.map { .ref($0) }
    }

    private static func requiredTarget(_ parameters: [String: Any]) throws -> AutomationPage.Target {
        guard let target = try target(parameters) else {
            throw AutomationError(code: "bad-request", message: "give a “selector” or a “ref”")
        }
        return target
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
