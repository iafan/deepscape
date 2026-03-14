//
//  WindowController.swift
//  Deepscape
//
//  Created by Igor Afanasyev on 2/12/26.
//

import Combine
import SwiftUI

struct FindCommand: Equatable {
    enum Kind { case show, next, previous, useSelection, dismiss }
    let kind: Kind
    let id = UUID()
}

struct ZoomCommand: Equatable {
    enum Kind { case zoomIn, zoomOut, reset }
    let kind: Kind
    let id = UUID()
}

class WindowController: NSObject, NSMenuDelegate, ObservableObject {
    private static let registry = NSHashTable<WindowController>.weakObjects()
    static var allControllers: [WindowController] { registry.allObjects }

    @Published var tabs: [Tab] = []
    @Published var selectedTabID: UUID?
    @Published var pluginReloadToken = UUID()
    @Published var reloadToken = UUID()
    @Published var findCommand: FindCommand?
    @Published var zoomCommand: ZoomCommand?
    @Published var toolbarHidden = false
    @Published var toolbarStyle: ToolbarStyle = .large
    @Published var isWindowFocused = false
    @Published var accentedTabIndex: Int?
    var isFindBarVisible = false
    var alwaysOnTop = false
    var focusable = true
    var trafficLightsHidden = false
    var apps: [String: AppOverride]?
    var isZoomed = false
    private var preZoomFrame: NSRect?
    private var lightboxWindow: NSWindow?
    var configPath: String? {
        didSet { updateWindowTitle() }
    }
    weak var window: NSWindow?
    private var focusObservers: [NSObjectProtocol] = []
    var toolbarMenuItems: [String: NSMenuItem] = [:]
    lazy var menu: NSMenu = buildToolbarMenu()
    lazy var urlInputPanel = URLInputPanel()

    override init() {
        super.init()
        toolbarStyle = ToolbarStyle(rawValue: AppSettings.shared.toolbarStyle.stringValue) ?? .large
        Self.registry.add(self)
        selectedTabID = tabs.first?.id
    }

    func applyToolbarStyle() {
        guard let window else { return }
        window.toolbar?.isVisible = false
        window.titlebarAppearsTransparent = true
        window.styleMask.insert(.fullSizeContentView)

        // Remove the NSVisualEffectView that macOS places behind all content in NSThemeFrame,
        // which tints the titlebar region even with titlebarAppearsTransparent.
        if let themeFrame = window.contentView?.superview {
            for subview in themeFrame.subviews where subview is NSVisualEffectView {
                subview.isHidden = true
            }
        }
    }

    func selectPreviousTab() {
        guard tabs.count > 1,
              let index = tabs.firstIndex(where: { $0.id == selectedTabID }) else { return }
        let prev = (index - 1 + tabs.count) % tabs.count
        selectedTabID = tabs[prev].id
    }

    func selectNextTab() {
        guard tabs.count > 1,
              let index = tabs.firstIndex(where: { $0.id == selectedTabID }) else { return }
        let next = (index + 1) % tabs.count
        selectedTabID = tabs[next].id
    }

    func showToolbarMenu() {
        guard let window, let contentView = window.contentView else { return }
        menu.popUp(positioning: nil, at: NSPoint(x: 6, y: 10), in: contentView)
    }

    func showContentContextMenu() {
        guard let window, let contentView = window.contentView else { return }
        let point = NSPoint(x: 6, y: 60)
        guard let event = NSEvent.mouseEvent(
            with: .rightMouseDown,
            location: contentView.convert(point, to: nil),
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 0
        ) else { return }
        window.sendEvent(event)
    }

    func install(on window: NSWindow) {
        guard self.window == nil else { return }
        self.window = window
        isWindowFocused = window.isKeyWindow
        applyToolbarStyle()

        let becomeKey = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main
        ) { [weak self] _ in self?.isWindowFocused = true }
        let resignKey = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: window, queue: .main
        ) { [weak self] _ in self?.isWindowFocused = false }
        let willClose = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.hideLightbox()
            debugLog("WindowController: clearing tabs on window close")
            self.tabs = []
        }
        focusObservers = [becomeKey, resignKey, willClose]

        updateWindowTitle()
    }

    private func updateWindowTitle() {
        guard let window else { return }
        guard let configPath else {
            window.title = "Deepscape"
            return
        }
        // configPath is like /path/to/project/.deepscape/main.json
        let nsPath = configPath as NSString
        let configName = nsPath.lastPathComponent.replacingOccurrences(of: ".json", with: "")
        let deepscapeDir = nsPath.deletingLastPathComponent
        let projectDir = (deepscapeDir as NSString).lastPathComponent
        if projectDir == ".deepscape" {
            // Parent of .deepscape is the actual project directory
            let projectName = ((deepscapeDir as NSString).deletingLastPathComponent as NSString).lastPathComponent
            window.title = "\(projectName) / \(configName)"
        } else {
            // Config is not inside a .deepscape directory
            window.title = "\(projectDir) / \(configName)"
        }
    }

    func applyWindowFrame(_ config: WindowConfig) {
        guard let frame = config.window, let window else { return }
        let current = window.frame
        let visibleRect = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? current
        let screenW = visibleRect.width
        let screenH = visibleRect.height
        let w = frame.width?.resolve(relativeTo: screenW) ?? current.size.width
        let h = frame.height?.resolve(relativeTo: screenH) ?? current.size.height
        let x = frame.x.map { visibleRect.origin.x + $0.resolve(relativeTo: screenW) } ?? current.origin.x
        let y = frame.y.map { visibleRect.origin.y + screenH - $0.resolve(relativeTo: screenH) - h } ?? current.origin.y
        let inset = CGFloat(AppSettings.shared.windowInset.intValue)
        let newFrame = NSRect(x: x, y: y, width: w, height: h).insetBy(dx: inset, dy: inset)

        // Skip if frame is unchanged (within 1pt tolerance)
        if abs(newFrame.origin.x - current.origin.x) < 1 &&
           abs(newFrame.origin.y - current.origin.y) < 1 &&
           abs(newFrame.width - current.width) < 1 &&
           abs(newFrame.height - current.height) < 1 {
            return
        }

        debugLog("applyWindowFrame: setFrame \(NSStringFromRect(newFrame))")
        window.setFrame(newFrame, display: true)
    }

    /// Compute an effective config key for each tab config.
    /// Uses `id` when unique, falls back to content-hash disambiguation for duplicates.
    private static func computeConfigKeys(for configs: [WindowConfig.TabConfig]) -> [String] {
        var usedKeys = Set<String>()
        var keys: [String] = []

        for cfg in configs {
            let baseId = cfg.id ?? ""
            let key: String
            if !usedKeys.contains(baseId) {
                key = baseId
            } else {
                // Duplicate base id — disambiguate with content hash
                let contentString: String
                if let url = cfg.url {
                    contentString = url.absoluteString
                } else {
                    contentString = cfg.command ?? ""
                }
                let candidate = baseId + "." + FolderRegistry.computeID(contentString)
                if !usedKeys.contains(candidate) {
                    key = candidate
                } else {
                    // Hash-suffixed key also collides — append counter
                    var counter = 2
                    while usedKeys.contains(candidate + "." + String(counter)) {
                        counter += 1
                    }
                    key = candidate + "." + String(counter)
                }
                debugLog("WindowController: duplicate config key resolved to \"\(key)\"")
            }
            usedKeys.insert(key)
            keys.append(key)
        }

        return keys
    }

    /// Key-based diffing: match old tabs to new configs by config key,
    /// with index fallback for unkeyed tabs.
    private func applyTabsDiff(_ tabConfigs: [WindowConfig.TabConfig]) {
        let oldTabs = tabs
        let newKeys = Self.computeConfigKeys(for: tabConfigs)

        // Build lookup from configKey → old tab
        var oldByKey: [String: Tab] = [:]
        for tab in oldTabs where !tab.configKey.isEmpty {
            oldByKey[tab.configKey] = tab
        }

        var matchedOldIDs = Set<UUID>()
        var matchedNewIndices = Set<Int>()
        // Result array: index → Tab (built up across phases)
        var result = [Tab?](repeating: nil, count: tabConfigs.count)

        // Phase 1 — Key match
        for (i, key) in newKeys.enumerated() {
            if !key.isEmpty, let oldTab = oldByKey[key], !matchedOldIDs.contains(oldTab.id) {
                result[i] = Tab(id: oldTab.id, from: tabConfigs[i], configKey: key)
                matchedOldIDs.insert(oldTab.id)
                matchedNewIndices.insert(i)
            }
        }

        // Phase 2 — Index fallback: match unmatched old[i] ↔ new[i]
        for i in 0..<min(oldTabs.count, tabConfigs.count) {
            if !matchedNewIndices.contains(i) && !matchedOldIDs.contains(oldTabs[i].id) {
                result[i] = Tab(id: oldTabs[i].id, from: tabConfigs[i], configKey: newKeys[i])
                matchedOldIDs.insert(oldTabs[i].id)
                matchedNewIndices.insert(i)
            }
        }

        // Phase 3 — Create: remaining unmatched new configs get fresh UUIDs
        var created = 0
        for i in 0..<tabConfigs.count where result[i] == nil {
            result[i] = Tab(from: tabConfigs[i], configKey: newKeys[i])
            created += 1
        }

        let newTabs = result.compactMap { $0 }
        let reused = newTabs.count - created
        let removed = oldTabs.count - reused
        debugLog("WindowController: applyTabsDiff reused=\(reused) created=\(created) removed=\(removed)")

        // Preserve selectedTabID if it still exists
        let newSelectedID: UUID?
        if let current = selectedTabID, newTabs.contains(where: { $0.id == current }) {
            newSelectedID = current
        } else {
            newSelectedID = newTabs.first?.id
        }

        DispatchQueue.main.async {
            self.tabs = newTabs
            self.selectedTabID = newSelectedID
        }
    }

    private func showLightbox() {
        guard let window, let screen = window.screen ?? NSScreen.main else { return }
        let overlay = NSWindow(
            contentRect: screen.frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        overlay.backgroundColor = .clear
        overlay.isOpaque = false
        overlay.hasShadow = false
        overlay.level = .normal
        overlay.ignoresMouseEvents = false
        overlay.collectionBehavior = [.canJoinAllSpaces, .transient]

        let clickView = LightboxView { [weak self] in
            self?.toggleZoom()
        }
        overlay.contentView = clickView

        overlay.alphaValue = 0
        overlay.orderFront(nil)
        lightboxWindow = overlay

        // Ensure expanded window stays above the lightbox
        window.level = .floating

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.5
            overlay.animator().alphaValue = 1
        }
        debugLog("WindowController: lightbox shown")
    }

    private func hideLightbox() {
        guard let overlay = lightboxWindow else { return }
        lightboxWindow = nil
        window?.level = alwaysOnTop ? .floating : .normal
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.25
            overlay.animator().alphaValue = 0
        }, completionHandler: {
            overlay.orderOut(nil)
        })
        debugLog("WindowController: lightbox hidden")
    }

    func toggleZoom() {
        guard let window else { return }
        let animate = AppSettings.shared.zoomAnimate.boolValue
        if isZoomed, let savedFrame = preZoomFrame {
            isZoomed = false
            preZoomFrame = nil
            hideLightbox()
            if animate {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.25
                    window.animator().setFrame(savedFrame, display: true)
                }
            } else {
                window.setFrame(savedFrame, display: true)
            }
            debugLog("WindowController: unzoomed to \(NSStringFromRect(savedFrame))")
        } else {
            let visibleFrame = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? window.frame
            let pct = CGFloat(AppSettings.shared.zoomSize.intValue) / 100.0
            let w = visibleFrame.width * pct
            let h = visibleFrame.height * pct
            let x = visibleFrame.origin.x + (visibleFrame.width - w) / 2
            let y = visibleFrame.origin.y + (visibleFrame.height - h) / 2
            let expandedFrame = NSRect(x: x, y: y, width: w, height: h)
            preZoomFrame = window.frame
            isZoomed = true
            if AppSettings.shared.zoomLightbox.boolValue {
                showLightbox()
            }
            if animate {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.25
                    window.animator().setFrame(expandedFrame, display: true)
                }
            } else {
                window.setFrame(expandedFrame, display: true)
            }
            debugLog("WindowController: zoomed to \(NSStringFromRect(expandedFrame))")
        }
    }

    func apply(_ config: WindowConfig) {
        if isZoomed {
            isZoomed = false
            preZoomFrame = nil
            hideLightbox()
        }
        apps = config.apps
        focusable = config.focusable ?? true
        if let tabConfigs = config.tabs {
            applyTabsDiff(tabConfigs)
        }
        if let value = config.alwaysOnTop, value != alwaysOnTop {
            alwaysOnTop = value
            window?.level = value ? .floating : .normal
        }
        if let value = config.toolbarStyle, value != toolbarStyle {
            toolbarStyle = value
            applyToolbarStyle()
        }
        if let value = config.toolbarHidden, value != toolbarHidden {
            // Toggle toolbar state without frame preservation; the correct
            // frame will be applied below via applyWindowFrame.
            toolbarHidden.toggle()
            if toolbarHidden {
                window?.toolbar?.isVisible = false
                window?.titlebarAppearsTransparent = true
                window?.styleMask.insert(.fullSizeContentView)
            } else {
                applyToolbarStyle()
            }
        }
        let effectiveTrafficLightsHidden: Bool? = config.trafficLightsHidden
            ?? ((!AppSettings.shared.controlTrafficLightsSeparately.boolValue && config.toolbarHidden != nil) ? config.toolbarHidden : nil)
        if let value = effectiveTrafficLightsHidden {
            trafficLightsHidden = value
            for buttonType: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
                window?.standardWindowButton(buttonType)?.isHidden = value
            }
        }
        applyWindowFrame(config)
    }

    deinit {
        for observer in focusObservers {
            NotificationCenter.default.removeObserver(observer)
        }
    }
}

// MARK: - LightboxView

private class LightboxView: NSView {
    var onClick: (() -> Void)?

    convenience init(onClick: @escaping () -> Void) {
        self.init(frame: .zero)
        self.onClick = onClick
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.7).setFill()
        dirtyRect.fill()
    }

    override func mouseDown(with event: NSEvent) {
        onClick?()
    }
}
