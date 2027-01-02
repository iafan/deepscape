//
//  WindowController+LayoutSync.swift
//  Deepscape
//
//  The user's side of keeping a tab in a file (`LayoutSync`): turning it on and off, opening such a
//  file, and settling a file that can't be written or was changed by something else.
//

import AppKit
import SwiftUI

extension WindowController {
    /// Why the tab can't be kept in a file; nil when it can. Files don't nest, as two would then hold
    /// the same panes, and a private tab leaves nothing on disk.
    func syncObstacle(for tab: Tab, in group: TabGroup) -> String? {
        if isPrivacy || profile.kind.isPrivate { return "Private tabs aren’t saved" }
        if let outer = rootPane.claimingTab(around: group) { return "Part of “\(outer.tab.displayTitle)”" }
        if let inner = tab.subtreeTabs.dropFirst().first(where: { !$0.claims.isEmpty }) {
            return "Contains “\(inner.displayTitle)”"
        }
        return nil
    }

    /// Ask where to keep the tab, and keep it there. `then` runs once the tab's layout is in the file.
    func syncTab(id tabID: UUID, in group: TabGroup, then: @escaping () -> Void = {}) {
        guard let window, let tab = group.tabs.first(where: { $0.id == tabID }) else { return }
        let current = tab.claims.syncFile.map { URL(fileURLWithPath: $0) }
        let suggested = ReusableLayout.suggestFolder(tabLayout(of: tab, in: group)) {
            PluginManager.shared.pathKeys(appName: $0, projectDir: self.initialDir)
        }
        let folder = current?.deletingLastPathComponent() ?? suggested.map { URL(fileURLWithPath: $0) }
        SyncFilePanel(name: current?.lastPathComponent ?? SyncedLayout.defaultName, folder: folder)
            .begin(on: window) { [weak self] url in
                // Deferred until the panel has left the window.
                DispatchQueue.main.async { self?.syncTab(id: tabID, in: group, with: url, then: then) }
            }
    }

    /// Keep the tab in the file at `url`, asking first which of the two to keep when they differ.
    private func syncTab(id tabID: UUID, in group: TabGroup, with url: URL, then: @escaping () -> Void) {
        guard let window, let tab = group.tabs.first(where: { $0.id == tabID }) else { return }
        let file = LayoutSync.canonicalPath(url)
        if let other = LayoutSync.shared.openTab(for: file), other.tab.id != tabID {
            let error = LayoutError(message: "“\(other.tab.displayTitle)” is already kept in this file.")
            return LayoutErrorDialog.show(error, file: file, on: window)
        }
        let overwrite = {
            LayoutSync.shared.turnOn(tabID: tabID, in: group, file: file)
            if LayoutSync.shared.problems[file] == nil { then() }
        }
        let name = url.lastPathComponent
        switch LayoutSync.shared.existing(in: file, for: tab, of: self) {
        case .nothingToLose:
            overwrite()
        case .otherLayout:
            SheetPresenter.present(on: window) { dismiss in
                MessageSheet(
                    title: "“\(name)” has a different layout.",
                    message: "Load it in place of this tab’s contents, or overwrite the file with them?",
                    detail: file,
                    confirmTitle: "Load File", alternateTitle: "Overwrite", cancelTitle: "Cancel",
                    onConfirm: { _ in
                        dismiss()
                        LayoutSync.shared.turnOn(tabID: tabID, in: group, loading: file)
                    },
                    onAlternate: { dismiss(); overwrite() },
                    onCancel: { dismiss() }
                )
            }
        case .notALayout:
            SheetPresenter.present(on: window) { dismiss in
                MessageSheet(
                    title: "“\(name)” isn’t a layout.",
                    message: "Overwrite the file with this tab’s contents?", detail: file, kind: .warning,
                    confirmTitle: "Overwrite", cancelTitle: "Cancel",
                    onConfirm: { _ in dismiss(); overwrite() },
                    onCancel: { dismiss() }
                )
            }
        }
    }

    /// Open a file tabs are kept in: the tab that's open from it, or a new one in `group`. Inside a tab
    /// with claims of its own it opens beside that one.
    func openSyncedFile(at url: URL, in group: TabGroup) {
        let file = LayoutSync.canonicalPath(url)
        if let open = LayoutSync.shared.openTab(for: file) {
            return open.controller.revealGroup(open.group, selectTab: open.tab.id)
        }
        openTab(from: url, in: rootPane.claimingTab(around: group)?.group ?? group) {
            try LayoutSync.shared.read(file)
        }
    }

    /// Replace the tab kept in `file` with what the file holds, which something else has changed.
    static func reloadSyncedTab(from file: String) {
        guard let open = LayoutSync.shared.openTab(for: file),
              let index = open.group.tabs.firstIndex(where: { $0.id == open.tab.id }) else { return }
        do {
            let layout = try LayoutSync.shared.read(file)
            let wasSelected = open.group.selectedTabID == open.tab.id
            let tab = PaneBuilder.buildTab(layout, defaults: open.controller.buildDefaults, current: open.tab.claims)
            for surfaceID in open.tab.pane.allSurfaceIDs { SurfaceRegistry.shared.closeView(for: surfaceID) }
            open.group.tabs[index] = tab
            if wasSelected { open.group.selectedTabID = tab.id }
            open.controller.commitLayoutChange()
            LayoutSync.shared.syncAll()
        } catch {
            LayoutErrorDialog.show(error, file: file, on: open.controller.window)
        }
    }

    /// The tab's layout with the content of tabs popped out of it back in place: closing the tab would
    /// bring them back, so they're part of it.
    func wholeTabConfig(of tab: Tab) -> PaneConfig {
        func whole(_ node: PaneConfig) -> PaneConfig {
            switch node {
            case .surface(let surface):
                guard surface.content == .detachedPlaceholder,
                      let link = surface.detachLinkID.flatMap(UUID.init(uuidString:)),
                      let (controller, group, index) = Self.findDetachedTab(linkID: link, placeholder: false)
                else { return node }
                return whole(controller.tabConfig(from: group.tabs[index]))
            case .split(var split):
                split.children = split.children.map(whole)
                return .split(split)
            case .group(var group):
                group.children = group.children.map(whole)
                return .group(group)
            }
        }
        return whole(tabConfig(from: tab))
    }

    /// Let the surface's command or page start, now and from then on by itself: the user has started it.
    func approve(_ surfaceID: UUID) {
        guard let (group, index) = tabLocation(forSurface: surfaceID),
              group.tabs[index].surface?.needsApproval == true else { return }
        group.tabs[index].updateSurface { $0.needsApproval = false }
    }

    // MARK: - Closing

    /// Ask what to do about a tab among `tabs` whose latest layout isn't in its file, or return false
    /// when there's none. `close` runs if the user chooses to go on.
    func askAboutUnsavedSync(in tabs: [Tab], close: @escaping () -> Void) -> Bool {
        LayoutSync.shared.flush(tabs)
        let unsaved = tabs.flatMap(\.subtreeTabs).first { tab in
            tab.claims.syncFile.map { LayoutSync.shared.problems[$0] != nil } ?? false
        }
        guard let unsaved, let file = unsaved.claims.syncFile, let problem = LayoutSync.shared.problems[file],
              let window, let group = rootPane.allGroups.first(where: { $0.tabs.contains { $0.id == unsaved.id } })
        else { return false }
        guard window.attachedSheet == nil else { return true }
        let name = (file as NSString).lastPathComponent
        let message = switch problem {
        case .unwritable(let reason): "The file can’t be saved: \(reason)."
        case .changedOutside: "Something else changed the file, so syncing is paused."
        }
        SheetPresenter.present(on: window) { dismiss in
            MessageSheet(
                title: "The latest layout of “\(unsaved.displayTitle)” isn’t in \(name).",
                message: message, detail: file, kind: .warning,
                confirmTitle: "Save Elsewhere\u{2026}", alternateTitle: "Close Anyway", cancelTitle: "Cancel",
                onConfirm: { [weak self] _ in
                    dismiss()
                    // After the sheet has left the window, which the save panel needs.
                    DispatchQueue.main.async { self?.syncTab(id: unsaved.id, in: group, then: close) }
                },
                onAlternate: { dismiss(); close() },
                onCancel: { dismiss() }
            )
        }
        return true
    }
}
