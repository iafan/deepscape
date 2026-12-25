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

import AppKit

final class AutomationSession {
    private let profileKind = ProfileKind.automation(UUID())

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
}
