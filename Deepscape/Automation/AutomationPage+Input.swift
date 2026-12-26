//
//  AutomationPage+Input.swift
//  Deepscape
//
//  Clicks and types in a controlled page as a person would, with events handed straight to its web
//  view: the page can't tell them apart, while the user's pointer, keyboard focus and windows stay
//  as they are.
//
//  Native menus and pickers are the exception. They'd open over whatever the user is doing, and one
//  that closes brings its window to the front, so fields that have them are set by script instead.
//

import WebKit

extension AutomationPage {
    /// An element, by CSS selector or by the ref `read-page` gave it.
    enum Target {
        case selector(String), ref(String)

        var options: [String: Any] {
            switch self {
            case .selector(let selector): return ["selector": selector]
            case .ref(let ref): return ["ref": ref]
            }
        }

        var description: String {
            switch self {
            case .selector(let name), .ref(let name): return "“\(name)”"
            }
        }
    }

    // MARK: - Commands

    func click(_ target: Target, count: Int, modifiers: NSEvent.ModifierFlags) async throws -> [String: Any] {
        let aim = try await aim(at: target)
        switch aim.kind {
        case "select": throw Self.notClickable("\(target.description) opens a menu; use select-option")
        case "picker": throw Self.notClickable("\(target.description) opens a picker; use type to set it")
        default: break
        }
        return try await act { try await press(aim.point, count: count, modifiers: modifiers) }
    }

    /// Types `text` where the caret is or, given a `target`, at its end; with `clear`, in place of
    /// what it holds.
    func type(_ text: String, into target: Target?, clear: Bool) async throws -> [String: Any] {
        guard let target else { return try await type(text) }
        let aim = try await aim(at: target)
        switch aim.kind {
        case "text":
            try await press(aim.point, count: 1, modifiers: [])
            let options = target.options.merging(["all": clear]) { $1 }
            // A key still needed to get there, where a script can't.
            if let key = try await callScript("__dsPage.placeCaret(options)", options)["key"] as? String {
                try await press([AutomationKeys.press(named: key)])
            }
            return try await type(text)
        case "picker":
            let options = target.options.merging(["value": text]) { $1 }
            let result = try await callScript("__dsPage.setValue(options)", options)
            guard result["set"] as? Bool == true else {
                let example = result["example"] as? String ?? ""
                throw AutomationError(code: "bad-value",
                                      message: "\(target.description) takes a value like “\(example)”")
            }
            return outcome
        default:
            throw Self.notClickable("\(target.description) isn’t a text field")
        }
    }

    func press(_ key: AutomationKeys.Press, in target: Target?) async throws -> [String: Any] {
        if let target {
            let result = try await callScript("__dsPage.focus(options)", target.options)
            guard result["focused"] as? Bool == true else {
                throw Self.notClickable("\(target.description) can’t have keyboard focus")
            }
        }
        return try await act { try await press([key]) }
    }

    /// Picks the option of a `<select>` with this `value` or `label`, once it has one.
    func select(_ option: [String: Any], in target: Target) async throws -> [String: Any] {
        let options = target.options.merging(option) { $1 }
        let selected = try await retry("__dsPage.select(options)", options, target) { result in
            if result["notSelect"] as? Bool == true { throw Self.notClickable("\(target.description) isn’t a select") }
            return result["selected"] as? [String: Any]
        } obstacle: { result in
            result["disabled"] as? Bool == true ? Self.notClickable("\(target.description) or its option is disabled")
                : AutomationError(code: "not-found", message: "\(target.description) has no such option")
        }
        return outcome.merging(selected) { $1 }
    }

    // MARK: - Aiming

    private struct Aim {
        /// In the web view's own coordinates.
        let point: NSPoint
        /// `text`, `select`, `picker`, or empty for anything else.
        let kind: String
    }

    /// Where to click `target`, once it's there, in view, enabled, uncovered and holding still.
    private func aim(at target: Target) async throws -> Aim {
        var last: [Double]?
        return try await retry("__dsPage.aim(options)", target.options, target) { found in
            let box = found["box"] as? [Double]
            defer { last = box }
            guard let box, box == last, let point = found["point"] as? [Double], point.count == 2 else { return nil }
            let scale = webView.pageZoom * webView.magnification
            let y = point[1] * scale
            return Aim(point: NSPoint(x: point[0] * scale, y: webView.isFlipped ? y : webView.bounds.height - y),
                       kind: found["kind"] as? String ?? "")
        } obstacle: { found in
            Self.notClickable("\(target.description) is \(found["obstacle"] as? String ?? "moving")")
        }
    }

    /// Calls a function of the page's script until `value` finds what it wants in the result. Out of
    /// time, the error is what the latest result shows to be in the way.
    private func retry<Value>(
        _ call: String, _ options: [String: Any], _ target: Target,
        until value: ([String: Any]) throws -> Value?, obstacle: ([String: Any]) -> AutomationError
    ) async throws -> Value {
        var latest: [String: Any]?
        while true {
            do {
                let result = try await callScript(call, options, allowsNone: true)
                if let value = try value(result) { return value }
                latest = result
                try await pause(waitingFor: target.description)
            } catch let error as AutomationError where error.code == "timeout" {
                guard let latest else { throw error }
                throw latest["count"] as? Int == 0 ? Self.missing(target) : obstacle(latest)
            }
        }
    }

    private static func missing(_ target: Target) -> AutomationError {
        AutomationError(code: "not-found", message: "nothing matches \(target.description)")
    }

    private static func notClickable(_ message: String) -> AutomationError {
        AutomationError(code: "not-clickable", message: message)
    }

    // MARK: - Acting

    /// Does something to the page and tells what came of it. A dialog it opens, or a page it leads
    /// to, is a result of the action rather than a failure.
    private func act(_ action: () async throws -> Void) async throws -> [String: Any] {
        do {
            try await action()
            // A link's navigation or a dialog follows a moment after the page has handled the event.
            try await Task.sleep(nanoseconds: 100_000_000)
        } catch let error as AutomationError where ["dialog-open", "navigated"].contains(error.code) {}
        return outcome
    }

    private var outcome: [String: Any] {
        var outcome = identity
        outcome["dialog"] = coordinator.openDialogs.first?.description
        return outcome
    }

    private func press(_ point: NSPoint, count: Int, modifiers: NSEvent.ModifierFlags) async throws {
        let location = webView.convert(point, to: nil)
        for click in 1...count {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(
                    with: type, location: location, modifierFlags: modifiers,
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: webView.window?.windowNumber ?? 0,
                    context: nil, eventNumber: 0, clickCount: click, pressure: type == .leftMouseDown ? 1 : 0
                ) else { continue }
                if type == .leftMouseDown { webView.mouseDown(with: event) } else { webView.mouseUp(with: event) }
            }
        }
        // Private, so looked up first; without it, `act`'s rest has to do.
        let afterEvents = Selector(("_doAfterProcessingAllPendingMouseEvents:"))
        guard webView.responds(to: afterEvents) else { return }
        let _: Bool = try await answer(waitingFor: "the page to handle the click") { finish in
            let done: @convention(block) () -> Void = { finish(.success(true)) }
            webView.perform(afterEvents, with: done)
        }
    }

    /// In portions, so that a dialog or a new page stops the rest from going to it. That's an error,
    /// unless it was the last portion that led to it.
    private func type(_ text: String) async throws -> [String: Any] {
        var portions = [[AutomationKeys.Press]]()
        for character in text {
            // A tab moves on to another field, which `press` has to look at first.
            let isFull = portions.last.map { $0.count == 20 || $0.last?.characters == "\t" } ?? true
            if isFull { portions.append([]) }
            portions[portions.count - 1].append(AutomationKeys.press(typing: character))
        }
        for portion in portions.dropLast() { try await press(portion) }
        return try await act { try await press(portions.last ?? []) }
    }

    /// Presses `keys` and waits until the page has handled them. Refuses ones that would open a native
    /// menu or picker, as `click` does.
    private func press(_ keys: [AutomationKeys.Press?]) async throws {
        let keys = keys.compactMap { $0 }
        switch try await callScript("__dsPage.countKeys()", [:])["kind"] as? String {
        case "select" where keys.contains(where: \.opensMenu):
            throw Self.notClickable("the key would open the menu of the list that has focus; use select-option")
        case "picker" where !keys.allSatisfy(\.leavesField):
            throw Self.notClickable("the field that has focus opens a picker; use type with its selector or ref")
        default: break
        }
        for key in keys { AutomationKeys.send(key, to: webView) }
        _ = try await callScript("__dsPage.keysHandled(options)", ["count": keys.count])
    }
}
