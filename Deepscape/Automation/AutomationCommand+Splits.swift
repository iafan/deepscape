//
//  AutomationCommand+Splits.swift
//  Deepscape
//
//  The automation commands that change how a window is divided: splitting, adding, swapping and
//  sizing panes, and wrapping in groups. Each does what its counterpart in the tab, group or split
//  menu does, except that focus stays with the content that has it, so a program can't redirect
//  the user's typing to a pane it opened.
//

import Foundation

extension AutomationCommand {
    private typealias Value = AutomationValue

    /// Splits a `tab` as its menu would, so the split may divide its group or go inside the tab
    /// (see `WindowController.splitDividesGroup`), or a `group`. Returns the new pane.
    static func split(_ parameters: [String: Any], _ session: AutomationSession) throws -> [String: Any] {
        guard let orientation = (parameters["orientation"] as? String).flatMap(PaneOrientation.init) else {
            throw Value.badValue("orientation", "“horizontal” or “vertical”")
        }
        switch (parameters["tab"], parameters["group"]) {
        case (.some, nil):
            let (controller, group, tab) = try session.findTab(parameters)
            guard let new = keepingFocus(in: controller, {
                controller.splitTab(id: tab.id, in: group, orientation: orientation)
            }) else {
                throw AutomationError(code: "not-allowed",
                                      message: "the tab already holds a layout; split a group inside it")
            }
            return pane(new)
        case (nil, .some):
            let (controller, group) = try session.findWholeGroup(parameters)
            return pane(keepingFocus(in: controller) { controller.splitGroup(group, orientation: orientation) })
        default:
            throw AutomationError(code: "bad-request", message: "give either “tab” or “group”")
        }
    }

    /// Adds a pane to `split` so it lands at `index`, or at the end. Returns the new pane.
    static func addPane(_ parameters: [String: Any], _ session: AutomationSession) throws -> [String: Any] {
        let (controller, split) = try session.findSplit(parameters)
        let count = split.children.count
        let slot = try parameters["index"].map { try index($0, upTo: count) } ?? count
        return pane(keepingFocus(in: controller) { controller.addPane(to: split, at: slot) })
    }

    /// Swaps the pane at `index` of `split` with the one after it.
    static func swapPanes(_ parameters: [String: Any], _ session: AutomationSession) throws -> [String: Any] {
        let (controller, split) = try session.findSplit(parameters)
        let first = try index(parameters["index"], upTo: split.children.count - 2)
        controller.swapPanes(in: split, at: first)
        return [:]
    }

    /// Sizes the panes of `split` in proportion to `ratios`, or equally without them. Returns
    /// the ratios it has then, which add up to 1.
    static func resizePanes(_ parameters: [String: Any], _ session: AutomationSession) throws -> [String: Any] {
        let (controller, split) = try session.findSplit(parameters)
        let ratios = try parameters["ratios"].map { value in
            let count = split.children.count
            let numbers = (value as? [Any])?.compactMap { Value.isBoolean($0) ? nil : $0 as? Double } ?? []
            let total = numbers.reduce(0, +)
            // The size a divider can't be dragged below.
            guard numbers.count == count, (value as? [Any])?.count == count, total.isFinite,
                  numbers.allSatisfy({ $0 > 0 && $0 / total >= SplitNode.minRatio }) else {
                throw Value.badValue("ratios", "\(count) positive numbers, each at least 5% of their sum")
            }
            return numbers
        }
        controller.resizePanes(of: split, to: ratios)
        return ["ratios": split.ratios]
    }

    /// Wraps a `tab`'s content, a `group` or a `split` in a new group with one tab. Returns them.
    static func wrap(_ parameters: [String: Any], _ session: AutomationSession) throws -> [String: Any] {
        guard ["tab", "group", "split"].filter({ parameters[$0] != nil }).count == 1 else {
            throw AutomationError(code: "bad-request", message: "give one of “tab”, “group” or “split”")
        }
        let wrapper: TabGroup?
        if parameters["tab"] != nil {
            let (controller, group, tab) = try session.findTab(parameters)
            wrapper = keepingFocus(in: controller) { controller.wrapTab(id: tab.id, in: group) }
        } else if parameters["group"] != nil {
            let (controller, group) = try session.findWholeGroup(parameters)
            wrapper = keepingFocus(in: controller) { controller.wrapGroup(group) }
        } else {
            let (controller, split) = try session.findSplit(parameters)
            wrapper = keepingFocus(in: controller) { controller.wrapSplit(split) }
        }
        guard let wrapper else { throw AutomationError(code: "failed", message: "it can’t be wrapped") }
        return pane(wrapper)
    }

    /// Puts the content of `group`'s only tab in the group's place.
    static func unwrap(_ parameters: [String: Any], _ session: AutomationSession) throws -> [String: Any] {
        let (controller, group) = try session.findWholeGroup(parameters)
        guard keepingFocus(in: controller, { controller.unwrapGroup(group) }) else {
            throw AutomationError(code: "not-allowed",
                                  message: "only a group with a single tab that holds a layout can be unwrapped")
        }
        return [:]
    }

    /// Runs `change`, then makes the group showing what had focus active again. Goes by surface,
    /// since a change can move it into another group.
    private static func keepingFocus<Result>(in controller: WindowController, _ change: () -> Result) -> Result {
        let focused = controller.selectedSurfaceID
        let result = change()
        if let focused, let location = controller.tabLocation(forSurface: focused) {
            controller.activeGroupID = location.group.id
        }
        return result
    }

    private static func pane(_ group: TabGroup) -> [String: Any] {
        ["group": group.id.uuidString, "tab": group.tabs[0].id.uuidString]
    }

    private static func index(_ value: Any?, upTo last: Int) throws -> Int {
        guard let value, !Value.isBoolean(value), let index = value as? Int, index >= 0, index <= last else {
            throw AutomationError(code: "bad-index", message: "“index” must be a whole number from 0 to \(last)")
        }
        return index
    }
}
