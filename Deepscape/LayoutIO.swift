//
//  LayoutIO.swift
//  Deepscape
//
//  Export and import of window / tab layouts as JSON. Export serializes the live
//  pane tree back into the same `Workspace` / `PaneConfig` shape used by
//  workspace configs (capturing navigated browser URLs and live split ratios);
//  import reads either form back (see `LayoutFile`) and builds new windows or a
//  tab.
//

import AppKit
import UniformTypeIdentifiers
import WebKit

extension WindowController {

    // MARK: - Menu actions

    /// Save the entire window's layout (its pane tree, placements, and window flags) to JSON,
    /// as a one-window workspace. It keeps the window's id, so opening the file with `ds open`
    /// updates this window while it's open.
    func exportWindowLayout() {
        guard let data = Workspace(windows: [windowLayout()]).layoutJSON() else { return }
        presentSavePanel(data: data, suggestedName: "window-layout")
    }

    /// The window's layout as a file holds it, with its tabs' ports as macros.
    func windowLayout() -> WindowConfig {
        var config = currentWindowConfig()
        config.scene = config.scene?.withPortMacros()
        return config
    }

    /// The layout of a tab of `group` as a file holds it, with its ports as macros.
    func tabLayout(of tab: Tab, in group: TabGroup) -> PaneConfig {
        tabConfig(from: tab).withPortMacros(enclosing: rootPane.claimingTab(around: group)?.tab.claims.portBase)
    }

    /// The whole window's live layout as a `WindowConfig` (its identity, pane tree,
    /// placements, and window flags), as the session keeps it.
    func currentWindowConfig() -> WindowConfig {
        placementTracker?.syncDesktop()
        return WindowConfig(
            id: windowID,
            title: title,
            initialDir: initialDir,
            placements: placementTracker.flatMap { $0.placements.isEmpty ? nil : $0.placements },
            scene: paneConfig(from: rootPane, title: nil),
            alwaysOnTop: alwaysOnTop ? true : nil,
            focusable: focusable ? nil : false,
            trafficLightsHidden: trafficLightsHidden ? true : nil,
            personalization: personalization?.normalized,
            style: styleOverride,
            apps: apps
        )
    }

    /// Save a tab's content — a surface, or a nested split/group — to JSON.
    func exportTabLayout(id tabID: UUID, in group: TabGroup) {
        guard let tab = group.tabs.first(where: { $0.id == tabID }) else { return }
        guard let data = tabLayout(of: tab, in: group).layoutJSON() else { return }
        presentSavePanel(data: data, suggestedName: tab.title.asFileName ?? "tab-layout")
    }

    /// Open any JSON layout file as a tab of `group` (see `openTab(with:in:)`). Accepts a bare
    /// tab/pane layout or a full window layout (whose scene becomes the tab's content). A reusable
    /// layout asks for its project first, and a file tabs are kept in keeps this one.
    func importTabLayout(in group: TabGroup) {
        presentOpenPanel { [weak self] url in
            guard let self else { return }
            if LayoutLibrary.contains(url) { return openReusableLayout(at: url, in: group) }
            if LayoutSync.keepsTab(url), !isPrivacy { return openSyncedFile(at: url, in: group) }
            openTab(from: url, in: group) {
                try LayoutFile.decode(from: Data(contentsOf: url), baseDir: url.deletingLastPathComponent().path)
                    .asTabContent
            }
        }
    }

    /// Open what `read` makes of the layout file at `url` as a tab of `group`, or tell the user why it
    /// can't be opened. Returns the tab's id.
    @discardableResult
    func openTab(from url: URL, in group: TabGroup, _ read: () throws -> PaneConfig) -> UUID? {
        do {
            return openTab(with: try read(), in: group)
        } catch {
            LayoutErrorDialog.show(error, file: url.path, on: window)
            return nil
        }
    }

    // MARK: - Clipboard

    /// Copy the whole window's layout to the clipboard as JSON (a one-window workspace).
    func copyWindowLayout() {
        guard let data = Workspace(windows: [windowLayout()]).layoutJSON() else { return }
        writeLayoutToPasteboard(data)
    }

    /// Open each window as a copy: its id is dropped, so a layout copied from an open window
    /// duplicates it instead of updating it in place. Their tabs get `profile`, by default the
    /// regular one. Returns the new windows' controllers.
    @discardableResult
    static func openAsNewWindows(_ windows: [WindowConfig], profile: Profile? = nil) -> [WindowController] {
        let opened = windows.map { config -> NSWindow in
            var config = config
            config.id = nil
            return WindowManager.shared.createWindow(config: config, profile: profile)
        }
        NSApp.activate(ignoringOtherApps: true)
        return opened.compactMap { window in allControllers.first { $0.window === window } }
    }

    /// Copy a tab's content to the clipboard as JSON.
    func copyTabLayout(id tabID: UUID, in group: TabGroup) {
        guard let tab = group.tabs.first(where: { $0.id == tabID }),
              let data = tabLayout(of: tab, in: group).layoutJSON() else { return }
        writeLayoutToPasteboard(data)
    }

    /// Paste a layout from the clipboard as a tab; mirrors `importTabLayout`.
    func pasteTabLayout(in group: TabGroup) {
        guard let layout = readLayoutFromPasteboard() else { return }
        openTab(with: layout.asTabContent, in: group)
    }

    /// Open a layout as a tab of `group` and select it: in place of the selected tab when that's
    /// a blank New Tab, else as a new tab at the end, so it never replaces any content. Returns the
    /// tab's id.
    @discardableResult
    func openTab(with config: PaneConfig, in group: TabGroup) -> UUID {
        let tab = PaneBuilder.buildTab(adapting(config, to: group), defaults: buildDefaults)
        if let index = group.tabs.firstIndex(where: { $0.id == group.selectedTabID }), group.tabs[index].isNewTab {
            group.tabs[index] = tab
        } else {
            group.tabs.append(tab)
        }
        group.selectedTabID = tab.id
        // The imported tab may contain nested groups; re-observe so their changes
        // propagate, and bump the token so surface bookkeeping refreshes.
        observeGroups()
        rootPaneToken = UUID()
        return tab.id
    }

    /// A layout opened in `group`: inside a tab with claims it has none of its own, and uses that tab's
    /// ports. A tab kept in a file gets some once a layout inside it asks.
    private func adapting(_ config: PaneConfig, to group: TabGroup) -> PaneConfig {
        guard let outer = rootPane.claimingTab(around: group) else { return config }
        if let base = outer.tab.claims.portBase { return config.usingPorts(base) }
        guard config.tabNode.ownPorts == true || config.children.contains(where: \.wantsPorts),
              let index = outer.group.tabs.firstIndex(where: { $0.id == outer.tab.id })
        else { return config.strippingClaims() }
        let base = PortAllocator.shared.take(preferring: nil)
        outer.group.tabs[index].claims.portBase = base
        return config.usingPorts(base)
    }

    /// Duplicate the tab, inserting an independent copy immediately to its right and
    /// selecting it. The copy is built from the source tab's serialized config, so it
    /// gets fresh surface ids (its own live view, not shared with the original) and
    /// reopens at the source's current URL / working directory. Works for any tab —
    /// surface or a subdivided (`.split`/`.group`) container, whose whole subtree is
    /// copied with new ids throughout.
    func duplicateTab(id tabID: UUID, in group: TabGroup) {
        guard let index = group.tabs.firstIndex(where: { $0.id == tabID }) else { return }
        // A copy never takes over the original's named-target panes (see `withFreshTargetScopes`).
        var freshScopes: [String: String] = [:]
        // From its file form, so that a copy of a tab with ports gets ports of its own.
        let config = tabLayout(of: group.tabs[index], in: group).withFreshTargetScopes(&freshScopes)
        var tab = PaneBuilder.buildTab(adapting(config, to: group), defaults: buildDefaults)
        // A tab whose page is already loaded should duplicate into a loaded tab, even when
        // its Auto-open setting is off (the config path serializes the setting, not the live
        // "is opened" state). Seed the copy's already-loaded browsers as opened.
        tab.pane = carryingRuntimeState(source: group.tabs[index].pane, copy: tab.pane)
        group.tabs.insert(tab, at: index + 1)
        group.selectedTabID = tab.id
        // The copied tab may contain nested groups; re-observe so their changes
        // propagate, and bump the token so surface bookkeeping refreshes.
        observeGroups()
        rootPaneToken = UUID()
    }

    /// Walk a freshly-duplicated pane tree (`copy`) in lockstep with its source and mark each
    /// browser surface whose source counterpart currently has a live web view as `startOpened`,
    /// so the copy loads its page immediately instead of showing the deferred "click to open"
    /// card. Each surface also takes its source's profile, which can differ from the window's
    /// that `PaneBuilder` gave it. `source` and `copy` are structurally identical (the copy is a
    /// fresh-id clone), so they descend together. Returns the (possibly mutated) copy node.
    private func carryingRuntimeState(source: PaneNode, copy: PaneNode) -> PaneNode {
        switch (source, copy) {
        case (.surface(let src), .surface(var dst)):
            dst.profileKind = src.profileKind
            if dst.browser != nil, tabViewStore?.hasBrowserView(for: src.id) == true {
                dst.browser?.startOpened = true
            }
            return .surface(dst)
        case (.split(let s), .split(let c)):
            for i in c.children.indices where s.children.indices.contains(i) {
                c.children[i] = carryingRuntimeState(source: s.children[i], copy: c.children[i])
            }
            return .split(c)
        case (.group(let s), .group(let c)):
            for i in c.tabs.indices where s.tabs.indices.contains(i) {
                c.tabs[i].pane = carryingRuntimeState(source: s.tabs[i].pane, copy: c.tabs[i].pane)
            }
            return .group(c)
        default:
            return copy
        }
    }

    // MARK: - Serialization (live tree -> config)

    /// Serialize a live pane node into its config form. `title` labels the node when it
    /// sits as a group child (i.e. becomes a tab's label).
    /// `title` and `style` label the node when it sits as a group child (i.e. carries a
    /// tab's own metadata); both are nil for interior (non-tab) nodes.
    private func paneConfig(from node: PaneNode, title: String?, autoTitle: Bool = false, style: String? = nil, detachLinkID: String? = nil) -> PaneConfig {
        switch node {
        case .surface(let surface):
            return .surface(surfaceConfig(from: surface, title: title, autoTitle: autoTitle, tabID: nil, style: style, detachLinkID: detachLinkID))
        case .split(let split):
            return .split(PaneConfig.SplitConfig(
                title: title,
                autoTitle: autoTitle ? true : nil,
                id: nil,
                orientation: split.orientation,
                ratios: split.ratios,
                children: split.children.map { paneConfig(from: $0, title: nil) },
                style: style,
                detachLinkID: detachLinkID
            ))
        case .group(let group):
            return .group(groupConfig(from: group, title: title, autoTitle: autoTitle, style: style, detachLinkID: detachLinkID))
        }
    }

    private func groupConfig(from group: TabGroup, title: String?, autoTitle: Bool = false, style: String? = nil, detachLinkID: String? = nil) -> PaneConfig.GroupConfig {
        PaneConfig.GroupConfig(
            title: title,
            autoTitle: autoTitle ? true : nil,
            id: nil,
            style: style,
            selected: group.tabs.firstIndex { $0.id == group.selectedTabID },
            active: group.id == activeGroupID ? true : nil,
            toolbarHidden: group.toolbarHidden,
            toolbarStyle: group.toolbarStyle,
            toolbarPosition: group.toolbarPosition,
            toolbarWidth: Double(group.toolbarWidth),
            children: group.tabs.map { tabConfig(from: $0) },
            detachLinkID: detachLinkID
        )
    }

    /// Serialize a tab (a group child) into a config labeled with the tab's title and
    /// carrying its per-tab style override.
    func tabConfig(from tab: Tab) -> PaneConfig {
        let config: PaneConfig
        switch tab.pane {
        case .surface(let surface):
            config = .surface(surfaceConfig(from: surface, title: tab.title, autoTitle: tab.autoTitle, tabID: tab.id, style: tab.styleOverride, detachLinkID: tab.detachLinkID?.uuidString))
        case .split, .group:
            config = paneConfig(from: tab.pane, title: tab.title, autoTitle: tab.autoTitle, style: tab.styleOverride, detachLinkID: tab.detachLinkID?.uuidString)
        }
        return config.withClaims(tab.claims)
    }

    private func surfaceConfig(from surface: Surface, title: String?, autoTitle: Bool = false, tabID: UUID?, style: String?, detachLinkID: String? = nil) -> PaneConfig.SurfaceConfig {
        let content: PaneConfig.SurfaceConfig.Content
        // A private (ephemeral) tab must leave nothing on disk — its URL/state is never
        // serialized (session file, export, or clipboard). Emit a blank tab in its place so
        // the layout's shape is preserved without persisting anything private. (Session restore
        // also skips whole privacy windows; this covers a private tab dragged into a normal one.)
        if surface.profileKind.isPrivate {
            return PaneConfig.SurfaceConfig(title: title, autoTitle: autoTitle ? true : nil,
                                            style: style, detachLinkID: detachLinkID, content: .new)
        }
        switch surface.content {
        case .new:
            content = .new
        case .detachedPlaceholder:
            content = .detachedPlaceholder
        case .plugin(let name):
            content = .plugin(name: name)
        case .browser(let b):
            content = .browser(.init(
                // The seed is the user's, never touched by navigation; the live location is
                // snapshotted separately into `currentUrl` so a restore reopens where the tab was.
                // When a seed is set it always wins, so the live location is moot — skip it.
                initialUrl: b.initialUrl,
                currentUrl: b.initialUrl != nil ? nil : (tabID.map { _ in liveURL(of: surface) } ?? b.currentUrl),
                // Written only when true (non-default); a missing flag means show the open card.
                autoOpen: b.autoOpen ? true : nil,
                injectScripts: b.injectScripts.isEmpty ? nil : b.injectScripts,
                rawURLString: nil
            ))
        case .terminal(let t):
            content = .terminal(.init(
                command: t.command,
                // When an initial directory is set it always wins, so the live cwd is moot — skip it.
                currentDir: t.initialDir != nil ? nil : (tabID.map { livePwd(forTab: $0, surface: surface) } ?? t.currentDir),
                initialDir: t.initialDir,
                autorun: t.autorun ? true : nil,
                sendSequence: t.sendSequence
            ))
        }
        return PaneConfig.SurfaceConfig(
            title: title,
            // Written only when true; a missing flag on a titled config means sticky.
            autoTitle: autoTitle ? true : nil,
            id: nil,
            args: surface.args.isEmpty ? nil : surface.args,
            style: style,
            detachLinkID: detachLinkID,
            targetScope: surface.targetScope,
            target: surface.target,
            zoom: surface.zoom == 1 ? nil : surface.zoom,
            needsApproval: surface.needsApproval,
            content: content
        )
    }

    /// The live location to persist as a browser tab's `currentUrl`: the web view's current
    /// URL (after redirects / in-page navigation), falling back to the last-known
    /// `currentUrl`, then the seed. Non-browser surfaces have no live URL.
    func liveURL(of surface: Surface) -> URL? {
        guard let browser = surface.browser else { return nil }
        return tabViewStore?.coordinator(for: surface.id)?.wkWebView?.url
            ?? browser.currentUrl ?? browser.initialUrl
    }

    /// The working directory to persist for a surface. For terminal tabs this is the
    /// shell's live cwd (from Ghostty's OSC 7 reporting), falling back to the surface's
    /// stored directory. Non-terminal surfaces keep their stored value.
    private func livePwd(forTab tabID: UUID, surface: Surface) -> String? {
        guard let terminal = surface.terminal else { return nil }
        return tabViewStore?.terminalContainer(for: surface.id)?.currentPwd ?? terminal.currentDir
    }

    // MARK: - Encoding / panels

    private func writeLayoutToPasteboard(_ data: Data) {
        guard let string = String(data: data, encoding: .utf8) else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(string, forType: .string)
        sessionLog("WindowController: copied layout to clipboard")
    }

    /// The clipboard's layout, or nil once the user is told what's wrong with it.
    private func readLayoutFromPasteboard() -> LayoutFile? {
        do {
            guard let string = NSPasteboard.general.string(forType: .string) else {
                throw LayoutError(message: "There’s no text on the clipboard.")
            }
            return try LayoutFile.decode(from: Data(string.utf8), baseDir: NSHomeDirectory())
        } catch {
            LayoutErrorDialog.show(error, file: nil, on: window)
            return nil
        }
    }

    private func presentSavePanel(data: Data, suggestedName: String) {
        guard let window else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = suggestedName + ".json"
        panel.canCreateDirectories = true
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try data.write(to: url)
                sessionLog("WindowController: exported layout to \(url.path)")
            } catch {
                sessionLog("WindowController: layout export failed: \(error)")
            }
        }
    }

    private func presentOpenPanel(completion: @escaping (URL) -> Void) {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.beginSheetModal(for: window) { response in
            if response == .OK, let url = panel.url { completion(url) }
        }
    }
}
