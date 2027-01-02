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
        let path: (String) -> String = {
            ($0.trimmingCharacters(in: .whitespaces) as NSString).expandingTildeInPath
        }
        SheetPresenter.present(on: window) { dismiss in
            SaveReusableLayoutSheet(
                name: tab.displayTitle,
                folder: (layout.suggestedFolder.map { $0 as NSString })?.abbreviatingWithTildeInPath ?? "",
                form: { name, folder in
                    .init(ports: layout.ports.map {
                              .init(number: $0.number, variable: layout.variable(for: $0.number),
                                    isPassedOn: layout.isPassedOn($0.number))
                          },
                          commands: layout.commands.map { .init(id: $0.id, title: $0.title, text: $0.text) },
                          fixedPaths: layout.fixedPaths(folder: path(folder)),
                          replaces: name.asFileName.map(LayoutLibrary.exists) ?? false)
                },
                onSetOwn: { layout.setOwn($0, port: $1) },
                onEditCommand: { id, text in
                    guard let index = layout.commands.firstIndex(where: { $0.id == id }) else { return }
                    layout.commands[index].text = text
                },
                onSave: { name, folder in
                    guard let fileName = name.asFileName else { return "A name can’t start with a period." }
                    guard (path(folder) as NSString).isAbsolutePath else {
                        return "The project folder has to be a full path, or one starting with ~."
                    }
                    do {
                        try LayoutLibrary.save(layout.layout(folder: path(folder)), as: fileName)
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
        // Deferred past the search field's key or click handling that made the pick, or the open
        // panel that did, which has to leave the window first.
        DispatchQueue.main.async {
            panel.beginSheetModal(for: window) { [weak self] response in
                guard response == .OK, let folder = panel.url else { return }
                self?.openTab(from: url, in: group) {
                    try LayoutLibrary.open(url, projectFolder: folder.path)
                }
            }
        }
    }
}
