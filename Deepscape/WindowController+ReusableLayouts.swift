//
//  WindowController+ReusableLayouts.swift
//  Deepscape
//
//  Saving a tab as a reusable layout (`ReusableLayout`), and making a tab from one for a project.
//

import AppKit
import SwiftUI

extension WindowController {
    /// Ask for a name, the project folder and the ports, and save the tab to `LayoutLibrary`.
    func saveReusableLayout(id tabID: UUID, in group: TabGroup) {
        guard let window, let tab = group.tabs.first(where: { $0.id == tabID }) else { return }
        let projectDir = initialDir
        var layout = ReusableLayout(tabLayout(of: tab, in: group)) {
            PluginManager.shared.pathKeys(appName: $0, projectDir: projectDir)
        }
        let properties: (String) -> [AppProperty] = {
            PluginManager.shared.properties(appName: $0, projectDir: projectDir)
        }
        SheetPresenter.present(on: window) { dismiss in
            SaveReusableLayoutSheet(
                name: tab.displayTitle,
                form: { name in
                    .init(folder: (layout.folder as NSString).abbreviatingWithTildeInPath,
                          ports: layout.ports.map { .init(number: $0.number, name: layout.name(for: $0.number)) },
                          nodes: layout.outline(properties: properties) { layout.apply($0, at: $1) },
                          replaces: name.asFileName.map(LayoutLibrary.exists) ?? false)
                },
                onChooseFolder: { layout.setFolder($0) },
                onSetOwn: { layout.setOwn($0, port: $1) },
                onEndEditing: { layout.refreshPorts() },
                onSave: { name in
                    guard let fileName = name.asFileName else { return "A name can’t start with a period." }
                    do {
                        try LayoutLibrary.save(layout.layout, as: fileName)
                        sessionLog("WindowController: saved reusable layout \(fileName)")
                        return nil
                    } catch {
                        return error.localizedDescription
                    }
                },
                dismiss: dismiss
            )
        }
    }

    /// Ask which project the reusable layout at `url` is for, and open it as a tab of `group`.
    func openReusableLayout(at url: URL, in group: TabGroup) {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = "Choose the project folder for “\(url.deletingPathExtension().lastPathComponent)”."
        panel.prompt = "Open"
        let sync = NSButton(checkboxWithTitle: "Keep the tab’s layout in \(SyncedLayout.defaultName) in this folder",
                            target: nil, action: nil)
        sync.state = .on
        // Inside a tab with claims the layout becomes part of that tab, and private tabs aren't saved.
        if rootPane.claimingTab(around: group) == nil, !isPrivacy {
            panel.accessoryView = sync
            panel.isAccessoryViewDisclosed = true
        } else {
            sync.state = .off
        }
        // Deferred past the search field's key or click handling that made the pick, or the open
        // panel that did, which has to leave the window first.
        DispatchQueue.main.async {
            panel.beginSheetModal(for: window) { [weak self] response in
                guard let self, response == .OK, let folder = panel.url else { return }
                guard sync.state == .on else { return open(url, for: folder, in: group) }
                let file = folder.appendingPathComponent(SyncedLayout.defaultName)
                guard FileManager.default.fileExists(atPath: file.path) else {
                    return open(url, for: folder, in: group, keptIn: file)
                }
                askAboutExistingLayout(at: file) { useExisting in
                    if useExisting {
                        self.openSyncedFile(at: file, in: group)
                    } else {
                        self.open(url, for: folder, in: group, keptIn: file)
                    }
                }
            }
        }
    }

    /// Open the reusable layout at `url` for the project in `folder`, and keep the tab in `file`, if given.
    private func open(_ url: URL, for folder: URL, in group: TabGroup, keptIn file: URL? = nil) {
        let path = file.map(LayoutSync.canonicalPath)
        if let path, let open = LayoutSync.shared.openTab(for: path) {
            // The open tab would go on writing to the file.
            return open.controller.revealGroup(open.group, selectTab: open.tab.id)
        }
        let tabID = openTab(from: url, in: group) {
            try LayoutLibrary.open(url, projectFolder: folder.path)
        }
        if let path, let tabID { LayoutSync.shared.turnOn(tabID: tabID, in: group, file: path) }
    }

    private func askAboutExistingLayout(at file: URL, then: @escaping (_ useExisting: Bool) -> Void) {
        guard let window else { return }
        // Deferred until the folder panel has left the window.
        DispatchQueue.main.async {
            SheetPresenter.present(on: window) { dismiss in
                MessageSheet(
                    title: "This project already has a layout.",
                    message: "Open it, or replace it with the one you picked?", detail: file.path,
                    confirmTitle: "Open", alternateTitle: "Replace", cancelTitle: "Cancel",
                    onConfirm: { _ in dismiss(); then(true) },
                    onAlternate: { dismiss(); then(false) },
                    onCancel: { dismiss() }
                )
            }
        }
    }
}
