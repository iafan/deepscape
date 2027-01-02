//
//  AutomationCommand+Layouts.swift
//  Deepscape
//
//  The automation commands that open and save layouts, in a file or in the message itself — the
//  counterparts of a tab's and window's Layout menu (`WindowController+LayoutMenu`).
//

import Foundation

extension AutomationCommand {
    private typealias Value = AutomationValue

    /// Opens a window or tab layout, given as `layout` or read from `file`, as new windows, or as a
    /// tab of `group` (see `WindowController.openTab(with:in:)`). Relative paths in it start at
    /// `baseDir`, else at the file's folder or the home folder. `private` windows get the session's
    /// private profile; in a `group`, tabs get their window's.
    static func openLayout(_ parameters: [String: Any], _ session: AutomationSession) throws -> [String: Any] {
        let (data, defaultDir) = try layoutSource(parameters)
        let baseDir = try parameters["baseDir"].flatMap { try Value.text($0, "baseDir") }
            .map { try Value.absolutePath($0, "baseDir") }
        let layout: LayoutFile
        do {
            layout = try LayoutFile.decode(from: data, baseDir: baseDir ?? defaultDir)
        } catch {
            throw AutomationError(code: "bad-layout", message: error.localizedDescription)
        }
        let isPrivate = try parameters["private"].map { try Value.flag($0, "private") } ?? false
        if parameters["group"] != nil {
            guard !isPrivate else {
                throw AutomationError(code: "bad-request",
                                      message: "“private” opens windows, so it can’t go with “group”")
            }
            let (controller, group) = try session.findGroup(parameters)
            return ["tab": controller.openTab(with: layout.asTabContent, in: group).uuidString]
        }
        let ids = WindowController.openAsNewWindows(
            layout.asWindows, profile: isPrivate ? session.privateProfile : nil
        ).map(\.windowID.uuidString)
        return ["windows": ids]
    }

    /// The layout's JSON, and the folder its relative paths start at by default.
    private static func layoutSource(_ parameters: [String: Any]) throws -> (data: Data, defaultDir: String) {
        switch (parameters["layout"], parameters["file"]) {
        case (let layout?, nil):
            guard let layout = layout as? [String: Any], let data = try? JSONSerialization.data(withJSONObject: layout)
            else { throw Value.badValue("layout", "a window or tab layout") }
            return (data, NSHomeDirectory())
        case (nil, let file?):
            let path = try AutomationFile.path(file)
            do {
                return (try Data(contentsOf: URL(fileURLWithPath: path)), (path as NSString).deletingLastPathComponent)
            } catch {
                throw AutomationError(code: "file-error", message: error.localizedDescription)
            }
        default:
            throw AutomationError(code: "bad-request", message: "give either “layout” or “file”")
        }
    }

    /// Returns the layout of `window` or `tab`, or saves it to `file`, which must not exist unless
    /// `overwrite` is true. Refuses private tabs, which are serialized as blank ones.
    static func saveLayout(_ parameters: [String: Any], _ session: AutomationSession) throws -> [String: Any] {
        let data: Data?
        switch (parameters["window"], parameters["tab"]) {
        case (.some, nil):
            let (controller, _) = try session.findWindow(parameters)
            try refusePrivate(in: controller.rootPane)
            data = Workspace(windows: [controller.windowLayout()]).layoutJSON()
        case (nil, .some):
            let (controller, group, tab) = try session.findTab(parameters)
            try refusePrivate(in: tab.pane)
            data = controller.tabLayout(of: tab, in: group).layoutJSON()
        default:
            throw AutomationError(code: "bad-request", message: "give either “window” or “tab”")
        }
        guard let data else { throw AutomationError(code: "failed", message: "the layout can’t be saved") }

        guard let file = parameters["file"] else {
            return ["layout": try JSONSerialization.jsonObject(with: data)]
        }
        let path = try AutomationFile.path(file)
        try AutomationFile.write(data, to: path, overwrite: AutomationFile.overwrites(parameters))
        return ["file": path]
    }

    private static func refusePrivate(in pane: PaneNode) throws {
        guard !pane.allSurfaces.contains(where: \.profileKind.isPrivate) else {
            throw AutomationError(code: "not-allowed", message: "private tabs can’t be saved")
        }
    }
}
