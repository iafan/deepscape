//
//  LayoutIO.swift
//  Deepscape
//
//  Export and import of window / tab layouts as JSON. Export serializes the live
//  pane tree back into the same `WindowConfig` / `PaneConfig` shape used by
//  workspace configs (capturing navigated browser URLs and live split ratios);
//  import reads either form back and builds a new window or a new tab.
//

import AppKit
import UniformTypeIdentifiers
import WebKit

extension WindowController {

    // MARK: - Menu actions

    /// Save the entire window's layout (its pane tree, frame, and window flags) to JSON.
    func exportWindowLayout() {
        guard let data = encodeJSON(currentWindowConfig()) else { return }
        presentSavePanel(data: data, suggestedName: "window-layout")
    }

    /// The whole window's live layout as a `WindowConfig` (its pane tree, frame, and
    /// window flags). Shared by export (to file), copy (to clipboard), and the session.
    func currentWindowConfig() -> WindowConfig {
        WindowConfig(
            scene: paneConfig(from: rootPane, title: nil),
            window: currentWindowFrame(),
            alwaysOnTop: alwaysOnTop ? true : nil,
            focusable: focusable ? nil : false,
            trafficLightsHidden: trafficLightsHidden ? true : nil,
            personalization: personalization?.normalized,
            style: styleOverride,
            apps: apps
        )
    }

    /// Open a JSON layout file as a brand-new window. Accepts a full window layout or a
    /// bare tab/pane layout (which becomes the new window's content).
    func importWindowLayout() {
        presentOpenPanel { [weak self] data in
            guard let self, let config = self.decodeWindowConfig(from: data) else { return }
            WindowManager.shared.createWindow(config: config)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    /// Save the current (selected) tab's content — a surface, or a nested split/group —
    /// to JSON.
    func exportCurrentTabLayout() {
        guard let tab = activeGroup.selectedTab else { return }
        guard let data = encodeJSON(tabConfig(from: tab)) else { return }
        presentSavePanel(data: data, suggestedName: sanitizedFileName(tab.title, fallback: "tab-layout"))
    }

    /// Open any JSON layout file as a new tab in the active pane. Accepts a bare
    /// tab/pane layout or a full window layout (whose scene becomes the tab's content).
    func importTabLayout() {
        presentOpenPanel { [weak self] data in
            guard let self, let pane = self.decodePaneConfig(from: data) else { return }
            self.addTab(with: pane, to: self.activeGroup)
        }
    }

    // MARK: - Clipboard

    /// Copy the whole window's layout to the clipboard as JSON.
    func copyWindowLayout() {
        guard let data = encodeJSON(currentWindowConfig()) else { return }
        writeLayoutToPasteboard(data)
    }

    /// Paste a layout from the clipboard as a brand-new window. Accepts a full window
    /// layout or a bare tab/pane layout (which becomes the new window's content).
    func pasteWindowLayout() {
        guard let data = readLayoutFromPasteboard(),
              let config = decodeWindowConfig(from: data) else { return }
        WindowManager.shared.createWindow(config: config)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Copy the current (selected) tab's content to the clipboard as JSON.
    func copyCurrentTabLayout() {
        guard let tab = activeGroup.selectedTab, let data = encodeJSON(tabConfig(from: tab)) else { return }
        writeLayoutToPasteboard(data)
    }

    /// Paste a layout from the clipboard as a new tab in the active pane. Accepts a bare
    /// tab/pane layout or a full window layout (whose scene becomes the tab's content).
    func pasteTabLayout() {
        guard let data = readLayoutFromPasteboard(),
              let pane = decodePaneConfig(from: data) else { return }
        addTab(with: pane, to: activeGroup)
    }

    /// Paste a layout from the clipboard into `group`'s selected tab, replacing that
    /// tab's content in place. Used from the blank start pane (Cmd+V).
    func pasteLayoutIntoTab(in group: TabGroup) {
        guard let data = readLayoutFromPasteboard(),
              let pane = decodePaneConfig(from: data) else { return }
        replaceSelectedTab(in: group, with: pane)
    }

    /// Open a JSON layout file and load it into `group`'s selected tab, replacing that
    /// tab's content in place. Used from the blank start pane (press "L"). Accepts a bare
    /// tab/pane layout or a full window layout (whose scene becomes the tab's content).
    func loadLayoutIntoTab(in group: TabGroup) {
        presentOpenPanel { [weak self] data in
            guard let self, let pane = self.decodePaneConfig(from: data) else { return }
            self.replaceSelectedTab(in: group, with: pane)
        }
    }

    /// Replace `group`'s selected tab with one built from `config`, or append if there is
    /// no current selection.
    private func replaceSelectedTab(in group: TabGroup, with config: PaneConfig) {
        guard let index = group.tabs.firstIndex(where: { $0.id == group.selectedTabID }) else {
            addTab(with: config, to: group)
            return
        }
        let defaults = buildDefaults
        let tab = PaneBuilder.buildTab(
            config,
            defaultToolbarHidden: defaults.toolbarHidden,
            defaultToolbarStyle: defaults.toolbarStyle,
            defaultToolbarPosition: defaults.toolbarPosition,
            defaultToolbarWidth: defaults.toolbarWidth
        )
        group.tabs[index] = tab
        group.selectedTabID = tab.id
        // The imported tab may contain nested groups; re-observe so their changes
        // propagate, and bump the token so surface bookkeeping refreshes.
        observeGroups()
        rootPaneToken = UUID()
    }

    /// Append a tab whose content is built from `config` and select it.
    func addTab(with config: PaneConfig, to group: TabGroup) {
        let defaults = buildDefaults
        let tab = PaneBuilder.buildTab(
            config,
            defaultToolbarHidden: defaults.toolbarHidden,
            defaultToolbarStyle: defaults.toolbarStyle,
            defaultToolbarPosition: defaults.toolbarPosition,
            defaultToolbarWidth: defaults.toolbarWidth
        )
        group.tabs.append(tab)
        group.selectedTabID = tab.id
        // The imported tab may contain nested groups; re-observe so their changes
        // propagate, and bump the token so surface bookkeeping refreshes.
        observeGroups()
        rootPaneToken = UUID()
    }

    /// Duplicate the tab, inserting an independent copy immediately to its right and
    /// selecting it. The copy is built from the source tab's serialized config, so it
    /// gets fresh surface ids (its own live view, not shared with the original) and
    /// reopens at the source's current URL / working directory. Works for any tab —
    /// surface or a subdivided (`.split`/`.group`) container, whose whole subtree is
    /// copied with new ids throughout.
    func duplicateTab(id tabID: UUID, in group: TabGroup) {
        guard let index = group.tabs.firstIndex(where: { $0.id == tabID }) else { return }
        let config = tabConfig(from: group.tabs[index])
        let defaults = buildDefaults
        var tab = PaneBuilder.buildTab(
            config,
            defaultToolbarHidden: defaults.toolbarHidden,
            defaultToolbarStyle: defaults.toolbarStyle,
            defaultToolbarPosition: defaults.toolbarPosition,
            defaultToolbarWidth: defaults.toolbarWidth
        )
        // A tab whose page is already loaded should duplicate into a loaded tab, even when
        // its Auto-open setting is off (the config path serializes the setting, not the live
        // "is opened" state). Seed the copy's already-loaded browsers as opened.
        tab.pane = seedLoadedBrowsersOpen(source: group.tabs[index].pane, copy: tab.pane)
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
    /// card. `source` and `copy` are structurally identical (the copy is a fresh-id clone), so
    /// they descend together. Returns the (possibly mutated) copy node.
    private func seedLoadedBrowsersOpen(source: PaneNode, copy: PaneNode) -> PaneNode {
        switch (source, copy) {
        case (.surface(let src), .surface(var dst)):
            if dst.browser != nil, tabViewStore?.hasBrowserView(for: src.id) == true {
                dst.browser?.startOpened = true
            }
            return .surface(dst)
        case (.split(let s), .split(let c)):
            for i in c.children.indices where s.children.indices.contains(i) {
                c.children[i] = seedLoadedBrowsersOpen(source: s.children[i], copy: c.children[i])
            }
            return .split(c)
        case (.group(let s), .group(let c)):
            for i in c.tabs.indices where s.tabs.indices.contains(i) {
                c.tabs[i].pane = seedLoadedBrowsersOpen(source: s.tabs[i].pane, copy: c.tabs[i].pane)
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
    private func tabConfig(from tab: Tab) -> PaneConfig {
        switch tab.pane {
        case .surface(let surface):
            return .surface(surfaceConfig(from: surface, title: tab.title, autoTitle: tab.autoTitle, tabID: tab.id, style: tab.styleOverride, detachLinkID: tab.detachLinkID?.uuidString))
        case .split, .group:
            return paneConfig(from: tab.pane, title: tab.title, autoTitle: tab.autoTitle, style: tab.styleOverride, detachLinkID: tab.detachLinkID?.uuidString)
        }
    }

    private func surfaceConfig(from surface: Surface, title: String?, autoTitle: Bool = false, tabID: UUID?, style: String?, detachLinkID: String? = nil) -> PaneConfig.SurfaceConfig {
        let content: PaneConfig.SurfaceConfig.Content
        // A private (ephemeral) tab must leave nothing on disk — its URL/state is never
        // serialized (session file, export, or clipboard). Emit a blank chooser in its place so
        // the layout's shape is preserved without persisting anything private. (Session restore
        // also skips whole privacy windows; this covers a private tab dragged into a normal one.)
        if surface.profileKind == .privacy {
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
                currentUrl: b.initialUrl != nil ? nil : (tabID.map { liveURL(forTab: $0, surface: surface) } ?? b.currentUrl),
                // Written only when true (non-default); a missing flag means show the open card.
                autoOpen: b.autoOpen ? true : nil,
                injectScripts: b.injectScripts.isEmpty ? nil : b.injectScripts,
                rawURLString: nil
            ))
        case .terminal(let t):
            content = .terminal(.init(
                command: t.command,
                // When an initial directory is set it always wins, so the live cwd is moot — skip it.
                workingDirectory: t.initialWorkingDirectory != nil ? nil : (tabID.map { livePwd(forTab: $0, surface: surface) } ?? t.workingDirectory),
                initialWorkingDirectory: t.initialWorkingDirectory,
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
            content: content
        )
    }

    /// The live location to persist as a browser tab's `currentUrl`: the web view's current
    /// URL (after redirects / in-page navigation), falling back to the last-known
    /// `currentUrl`, then the seed. Non-browser surfaces have no live URL.
    private func liveURL(forTab tabID: UUID, surface: Surface) -> URL? {
        guard let browser = surface.browser else { return nil }
        return tabViewStore?.coordinator(for: surface.id)?.wkWebView?.url
            ?? browser.currentUrl ?? browser.initialUrl
    }

    /// The working directory to persist for a surface. For terminal tabs this is the
    /// shell's live cwd (from Ghostty's OSC 7 reporting), falling back to the surface's
    /// stored directory. Non-terminal surfaces keep their stored value.
    private func livePwd(forTab tabID: UUID, surface: Surface) -> String? {
        guard let terminal = surface.terminal else { return nil }
        return tabViewStore?.terminalContainer(for: surface.id)?.currentPwd ?? terminal.workingDirectory
    }

    /// The window's current frame in the same coordinate convention `applyWindowFrame`
    /// reads: x/y are offsets from the screen's visible-frame top-left, in points.
    private func currentWindowFrame() -> WindowConfig.WindowFrame? {
        guard let window else { return nil }
        let visible = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? window.frame
        // Undo the inset applyWindowFrame will re-apply, so the layout round-trips.
        let inset = CGFloat(AppSettings.shared.windowInset.intValue)
        let base = window.frame.insetBy(dx: -inset, dy: -inset)
        let x = base.origin.x - visible.origin.x
        let y = visible.origin.y + visible.height - base.origin.y - base.height
        return WindowConfig.WindowFrame(
            x: .points(Double(x)),
            y: .points(Double(y)),
            width: .points(Double(base.width)),
            height: .points(Double(base.height))
        )
    }

    // MARK: - Parsing (config <- data)

    /// A layout file is a full `WindowConfig` unless its top level is a pane node
    /// (identified by a `type` discriminator), in which case it's a bare `PaneConfig`.
    private func topLevelIsPaneConfig(_ data: Data) -> Bool {
        (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["type"] is String
    }

    /// Decode a window layout, wrapping a bare pane layout as the window's scene. Returns
    /// nil and logs the reason when the data isn't a valid layout, so callers do nothing.
    private func decodeWindowConfig(from data: Data) -> WindowConfig? {
        do {
            if topLevelIsPaneConfig(data) {
                return WindowConfig(scene: try JSONDecoder().decode(PaneConfig.self, from: data))
            }
            return try JSONDecoder().decode(WindowConfig.self, from: data)
        } catch {
            debugLog("WindowController: ignoring invalid layout: \(error)")
            return nil
        }
    }

    /// Decode a pane layout, unwrapping a full window layout's scene when given one.
    /// Returns nil and logs the reason when the data isn't a valid layout.
    private func decodePaneConfig(from data: Data) -> PaneConfig? {
        do {
            if topLevelIsPaneConfig(data) {
                return try JSONDecoder().decode(PaneConfig.self, from: data)
            }
            return try JSONDecoder().decode(WindowConfig.self, from: data).sceneNode
        } catch {
            debugLog("WindowController: ignoring invalid layout: \(error)")
            return nil
        }
    }

    // MARK: - Encoding / panels

    private func writeLayoutToPasteboard(_ data: Data) {
        guard let string = String(data: data, encoding: .utf8) else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(string, forType: .string)
        debugLog("WindowController: copied layout to clipboard")
    }

    private func readLayoutFromPasteboard() -> Data? {
        guard let string = NSPasteboard.general.string(forType: .string) else {
            debugLog("WindowController: clipboard has no text to paste as a layout")
            return nil
        }
        return string.data(using: .utf8)
    }

    private func encodeJSON<T: Encodable>(_ value: T) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        return try? encoder.encode(value)
    }

    /// Strip path separators from a tab title so it's usable as a suggested file name.
    private func sanitizedFileName(_ title: String, fallback: String) -> String {
        let cleaned = title
            .components(separatedBy: CharacterSet(charactersIn: "/\\:"))
            .joined(separator: "-")
            .trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? fallback : cleaned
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
                debugLog("WindowController: exported layout to \(url.path)")
            } catch {
                debugLog("WindowController: layout export failed: \(error)")
            }
        }
    }

    private func presentOpenPanel(completion: @escaping (Data) -> Void) {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            guard let data = try? Data(contentsOf: url) else {
                debugLog("WindowController: could not read layout file at \(url.path)")
                return
            }
            completion(data)
        }
    }
}
