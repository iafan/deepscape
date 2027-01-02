//
//  WindowController+TabEdit.swift
//  Deepscape
//
//  Editing a tab's properties: the Edit dialog (`TabEditSheet`), and the reading and applying it
//  shares with the automation socket's `edit-tab` (`AutomationTabEdit`).
//

import AppKit
import SwiftUI

extension WindowController {
    func tabProperties(of tab: Tab) -> TabProperties {
        TabProperties(title: tab.autoTitle ? "" : tab.title, content: editableContent(of: tab))
    }

    private func editableContent(of tab: Tab) -> TabProperties.Content {
        switch tab.surface?.content {
        case .browser(let browser):
            return .browser(initialUrl: browser.initialUrl, autoOpen: browser.autoOpen)
        case .terminal(let terminal):
            return .terminal(initialDir: terminal.initialDir, command: terminal.command, autorun: terminal.autorun)
        case .plugin(let name) where !PluginManager.shared.properties(appName: name, projectDir: initialDir).isEmpty:
            return .plugin(args: tab.surface?.args ?? [:])
        case .plugin, .new, .detachedPlaceholder, nil:
            return .titleOnly
        }
    }

    /// Give a tab new properties. Live views follow through `TabViewStore.updateView`: a browser
    /// loads a new initial URL, a running terminal keeps going, an app gets its new args.
    func applyTabProperties(_ properties: TabProperties, toTab tabID: UUID, in group: TabGroup) {
        guard let i = group.tabs.firstIndex(where: { $0.id == tabID }) else { return }
        let current = tabProperties(of: group.tabs[i])
        guard properties != current else { return }
        sessionLog("WindowController: edit tab [\(group.tabs[i].displayTitle)] \(properties)")

        var tab = group.tabs[i]
        var resetsTitle = properties.title != current.title
        switch properties.content {
        case .browser(let initialUrl, let autoOpen):
            // Turning auto-open off leaves a live page open (see `Tab.awaitsOpen`).
            let live = tabViewStore?.hasBrowserView(for: tab.surfaceID) == true
            let seedChanged = initialUrl != tab.surface?.browser?.initialUrl
            tab.updateSurface {
                $0.browser?.autoOpen = autoOpen
                if live { $0.browser?.startOpened = true }
                // A new seed clears the saved live location so the tab resets to it; clearing the
                // seed leaves the live page where it is.
                if seedChanged {
                    $0.browser?.initialUrl = initialUrl
                    if initialUrl != nil { $0.browser?.currentUrl = nil }
                }
            }
            // An automatic title describes the page the tab had.
            if seedChanged { resetsTitle = true }
        case .terminal(let initialDir, let command, let autorun):
            tab.updateSurface {
                $0.terminal?.initialDir = initialDir
                $0.terminal?.command = command
                $0.terminal?.autorun = autorun
            }
        case .plugin(let args):
            tab.updateSurface { $0.args = args }
        case .titleOnly:
            break
        }
        // What the user has just set themselves needs no approval.
        if properties.content != current.content { tab.updateSurface { $0.needsApproval = false } }
        if resetsTitle {
            tab.title = properties.title
            tab.autoTitle = properties.title.isEmpty
        }
        group.tabs[i] = tab
        if resetsTitle, tab.autoTitle { pullAutoTitle(forSurface: tab.surfaceID) }
    }

    // MARK: - Edit dialog

    func editTab(id tabID: UUID, in group: TabGroup) {
        guard let window,
              let index = group.tabs.firstIndex(where: { $0.id == tabID }) else { return }
        let tab = group.tabs[index]
        group.selectedTabID = tabID

        let title = tabProperties(of: tab).title
        let onSubmit: (TabProperties) -> Void = { [weak self, weak group] properties in
            guard let group else { return }
            self?.applyTabProperties(properties, toTab: tabID, in: group)
        }

        // Browser tabs (which have a URL) edit both URL and title. Terminal tabs edit
        // title + command + auto-run. Split-container tabs only edit the title.
        if tab.surface?.app == .browser {
            // The dialog edits the tab's *initial* (seed) URL — the field shows that (blank
            // when the user never set one), not the live page. The live URL (or a failing
            // one) is offered separately via the "Use current URL" link so the user can adopt
            // where they've navigated as the new initial URL.
            let initialURL = tab.surface?.browser?.initialUrl
            let coordinator = tabViewStore?.coordinator(for: tab.surfaceID)
            let liveURL = coordinator?.displayURL
            SheetPresenter.present(on: window) { dismiss in
                TabEditSheet(
                    mode: .browser(initialURL: initialURL?.absoluteString ?? "",
                                   currentURL: liveURL?.absoluteString ?? "",
                                   autoOpen: tab.surface?.browser?.autoOpen ?? false),
                    title: title,
                    currentTitle: autoTitlePlaceholder(for: tab),
                    resolveURL: { InputResolver.resolve($0).map { ($0.url, $0.defaultTitle) } },
                    onSubmit: onSubmit,
                    dismiss: dismiss
                )
            }
        } else if tab.surface?.app == .terminal {
            SheetPresenter.present(on: window) { dismiss in
                TabEditSheet(
                    mode: .terminal(initialDirectory: tab.surface?.terminal?.initialDir ?? "",
                                    defaultDirectory: initialDir ?? "",
                                    // Live cwd when the terminal is running, else the directory
                                    // persisted from the last session (an inactive tab has no
                                    // live surface yet).
                                    currentDirectory: tabViewStore?.terminalContainer(for: tab.surfaceID)?.currentPwd
                                        ?? tab.surface?.terminal?.currentDir ?? "",
                                    command: tab.surface?.terminal?.command ?? "",
                                    autorun: tab.surface?.terminal?.autorun ?? false),
                    title: title,
                    currentTitle: PaneBuilder.defaultTitle(forKind: .terminal),
                    onSubmit: onSubmit,
                    dismiss: dismiss
                )
            }
        } else if case .plugin(let name) = tab.surface?.app,
                  case let properties = PluginManager.shared.properties(appName: name, projectDir: initialDir),
                  !properties.isEmpty {
            // A plugin tab with declared properties edits Title + one field per property,
            // reading and writing the surface's args. New args are piped to the running app (see
            // TabViewStore.updateView). A plugin without properties falls through to titleOnly.
            let projectDir = initialDir
            let appOverrides = tabViewStore?.appOverrides
            // Runtime properties come from the running app (see `AppPropertyFields`).
            let loadProperties: (String, [String: String]) async -> [AppProperty.Patch]? = { app, values in
                await PluginManager.shared.fetchProperties(appName: app, args: values,
                                                           projectDir: projectDir, appOverrides: appOverrides)
            }
            SheetPresenter.present(on: window) { dismiss in
                TabEditSheet(
                    mode: .plugin(app: name, properties: properties, values: tab.surface?.args ?? [:]),
                    title: title,
                    currentTitle: autoTitlePlaceholder(for: tab),
                    loadProperties: loadProperties,
                    onSubmit: onSubmit,
                    dismiss: dismiss
                )
            }
        } else {
            SheetPresenter.present(on: window) { dismiss in
                TabEditSheet(
                    mode: .titleOnly, title: title,
                    currentTitle: autoTitlePlaceholder(for: tab),
                    onSubmit: onSubmit,
                    dismiss: dismiss
                )
            }
        }
    }

    /// The Edit dialog's title placeholder, shown while the title is automatic: what the tab
    /// shows then — its live page's title (see `WebView.Coordinator.currentAutoTitle`), else
    /// the kind's default name, or "Group" for a container tab (`Tab.displayTitle`'s fallback).
    private func autoTitlePlaceholder(for tab: Tab) -> String {
        if let live = tabViewStore?.coordinator(for: tab.surfaceID)?.currentAutoTitle, !live.isEmpty {
            return live
        }
        return tab.surface.map { PaneBuilder.defaultTitle(forKind: $0.app) } ?? PaneBuilder.defaultContainerTitle
    }

    /// Relabel a tab whose title was just made automatic from its live page right away: the page
    /// is already loaded, so no title change will fire. No-op for a surface without a page, or
    /// for a tab whose title isn't automatic.
    func pullAutoTitle(forSurface surfaceID: UUID?) {
        tabViewStore?.coordinator(for: surfaceID)?.emitAutoTitle()
    }
}
