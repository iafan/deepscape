//
//  AutomationSession.swift
//  Deepscape
//
//  What one automation connection can reach. Commands find the window, group or tab a request
//  names only here, which is what keeps the user's private browsing out of reach.
//
//  A connection's private windows have a profile of their own: they share cookies with each other,
//  but not with the user's privacy windows or another connection's, and only this connection
//  reaches them. Access goes by a page's profile rather than its window, so it follows a private
//  tab that's moved. The windows outlive the connection, and nothing reaches them then.
//
//  Reaching a tab isn't controlling its page. In a private tab of its own a connection may; in a
//  regular one, where the page has the user's sign-ins, the user is asked about each tab first
//  (`findPage`).
//

import AppKit
import WebKit

final class AutomationSession {
    private let id = UUID()
    private lazy var profileKind = ProfileKind.automation(id)

    /// The program, as the questions about tabs name it. Set once the first question is asked.
    var caller: AutomationCaller?
    /// Called with the tab when the user is asked about it, and with nil once that's settled.
    var onAsking: ((_ tab: UUID?) -> Void)?
    /// The user's answers, by surface, so they follow a tab that's moved. A page that navigates
    /// elsewhere stays allowed: the question covers the tab.
    private var allowed: Set<UUID> = []
    private var refused: Set<UUID> = []

    var privateProfile: Profile { ProfileManager.shared.profile(for: profileKind) }

    // MARK: - Access

    private func reaches(_ kind: ProfileKind) -> Bool { !kind.isPrivate || kind == profileKind }

    func reaches(_ surface: Surface) -> Bool { reaches(surface.profileKind) }

    var reachableWindows: [WindowController] {
        let controllers = WindowController.allControllers
        return WindowManager.shared.windows.compactMap { window in
            controllers.first { $0.window === window && reaches($0.profile.kind) }
        }
    }

    // MARK: - Lookup

    func findWindow(_ parameters: [String: Any]) throws -> (WindowController, NSWindow) {
        let id = parameters["window"] as? String
        guard let controller = reachableWindows.first(where: { $0.windowID.uuidString == id }),
              let window = controller.window else { throw AutomationError.notFound("window", id) }
        guard controller.rootPane.allSurfaces.allSatisfy(reaches) else {
            throw AutomationError(code: "not-allowed", message: "the window holds a private tab that isn’t yours")
        }
        return (controller, window)
    }

    func findGroup(_ parameters: [String: Any]) throws -> (WindowController, TabGroup) {
        let id = parameters["group"] as? String
        for controller in reachableWindows {
            if let group = controller.rootPane.allGroups.first(where: { $0.id.uuidString == id }) {
                return (controller, group)
            }
        }
        throw AutomationError.notFound("group", id)
    }

    /// The group a request names, to rearrange with everything in it.
    func findWholeGroup(_ parameters: [String: Any]) throws -> (WindowController, TabGroup) {
        let (controller, group) = try findGroup(parameters)
        try requireReach(of: .group(group), "group")
        return (controller, group)
    }

    func findSplit(_ parameters: [String: Any]) throws -> (WindowController, SplitNode) {
        let id = parameters["split"] as? String
        for controller in reachableWindows {
            if let split = controller.rootPane.allSplits.first(where: { $0.id.uuidString == id }) {
                try requireReach(of: .split(split), "split")
                return (controller, split)
            }
        }
        throw AutomationError.notFound("split", id)
    }

    private func requireReach(of pane: PaneNode, _ kind: String) throws {
        guard pane.allSurfaces.allSatisfy(reaches) else {
            throw AutomationError(code: "not-allowed", message: "the \(kind) holds a private tab that isn’t yours")
        }
    }

    func findTab(_ parameters: [String: Any]) throws -> (WindowController, TabGroup, Tab) {
        let id = parameters["tab"] as? String
        for controller in reachableWindows {
            for group in controller.rootPane.allGroups {
                guard let tab = group.tabs.first(where: { $0.id.uuidString == id }) else { continue }
                guard tab.pane.allSurfaces.allSatisfy(reaches) else {
                    // `tree` never lists such a tab's id, so asking for one doesn't confirm it.
                    if let surface = tab.surface, !reaches(surface) { throw AutomationError.notFound("tab", id) }
                    throw AutomationError(code: "not-allowed", message: "the tab holds a private tab that isn’t yours")
                }
                return (controller, group, tab)
            }
        }
        throw AutomationError.notFound("tab", id)
    }

    // MARK: - Pages

    /// The browser tab a request names, by its surface, once the program may control its page: asks
    /// the user about a regular tab the first time. Every page command finds its page here.
    func findPage(_ parameters: [String: Any]) async throws -> (WindowController, UUID) {
        let (_, surface, tabID) = try pageSurface(parameters)
        if surface.profileKind != profileKind, !allowed.contains(surface.id) {
            guard !refused.contains(surface.id), let caller else { throw Self.refusal }
            onAsking?(tabID)
            defer { onAsking?(nil) }
            switch await AutomationTabApproval.shared.ask(about: surface.id, for: caller) {
            case .allowed: allowed.insert(surface.id)
            case .denied:
                refused.insert(surface.id)
                throw Self.refusal
            case .withdrawn:
                try Task.checkCancellation()
                throw AutomationError(code: "not-found", message: "the tab closed")
            }
        }
        // Found again: the tab may have moved, or its page changed, while the user was asked.
        let (controller, current, _) = try pageSurface(parameters)
        guard current.id == surface.id else { throw AutomationError(code: "not-found", message: "the tab changed") }
        SurfaceControlStore.shared.add(surface.id, session: id)
        return (controller, current.id)
    }

    /// Ends the program's control of every page, as its connection closes.
    func end() { SurfaceControlStore.shared.remove(session: id) }

    private static let refusal = AutomationError(code: "not-allowed", message: "you weren’t allowed to control this tab")

    /// The browser surface of the tab a request names. Deepscape's own pages don't qualify: they
    /// can change any setting, this feature's included.
    private func pageSurface(_ parameters: [String: Any]) throws -> (WindowController, Surface, tab: UUID) {
        let (controller, _, tab) = try findTab(parameters)
        guard let surface = tab.surface, surface.app == .browser else {
            throw AutomationError(code: "not-a-page", message: "the tab isn’t a browser tab")
        }
        // Both the page showing and one on its way: `url` is already the new address during a load,
        // while scripts still run in the old page.
        let webView = SurfaceRegistry.shared.coordinator(for: surface.id)?.wkWebView
        let addresses = webView.map { [$0.url, $0.backForwardList.currentItem?.url] } ?? [surface.browserURL]
        guard !addresses.contains(where: { $0?.scheme?.lowercased() == "deepscape" }) else {
            throw AutomationError(code: "not-a-page", message: "Deepscape’s own pages can’t be controlled")
        }
        return (controller, surface, tab.id)
    }
}
