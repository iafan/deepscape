//
//  AppMenuActions.swift
//  Deepscape
//
//  The target/action + validation half of the AppKit main menu (built by `AppMenuBuilder`).
//  App-specific menu items target this shared object rather than the responder chain, because
//  `WindowController` is a plain `NSObject` and never joins the responder chain — so each action
//  resolves the key window's controller itself (`keyController`). Standard editing items
//  (Cut/Copy/Paste/Paste and Match Style/Undo/…) instead target First Responder (`nil` target) so
//  the focused WKWebView/text field handles and validates them; those are not defined here.
//
//  Enable state is driven by `validateMenuItem(_:)` — window-scoped items grey out with no key
//  window, tab commands with no selected tab, and Layout undo/redo track `AppLayoutHistory`. The
//  App-menu items that appear only in one state (Register as Default Browser, Allow Notifications)
//  are shown/hidden in `menuNeedsUpdate(_:)`, since validation can only disable, not hide.
//

import AppKit
import SwiftUI

final class AppMenuActions: NSObject, NSMenuItemValidation, NSMenuDelegate {
    static let shared = AppMenuActions()

    /// The App-menu items whose visibility depends on live state; wired by `AppMenuBuilder` so
    /// `menuNeedsUpdate` can toggle them each time the App menu opens.
    weak var registerAsDefaultItem: NSMenuItem?
    weak var allowNotificationsItem: NSMenuItem?

    /// The key window's controller — the target of every window-scoped command. Mirrors the lookup
    /// the SwiftUI menu used; nil when no Deepscape window is key.
    private func keyController() -> WindowController? {
        WindowController.allControllers.first { $0.window === NSApp.keyWindow }
    }

    // MARK: - App menu

    @objc func showSettings(_ sender: Any?) {
        Self.showBuiltInPage("settings", title: "Settings")
    }

    @objc func registerAsDefaultBrowser(_ sender: Any?) {
        AppDelegate.shared.registerAsDefaultBrowser()
    }

    @objc func allowNotifications(_ sender: Any?) {
        SystemNotificationForwarder.shared.requestOrOpenSettings()
    }

    @objc func showAbout(_ sender: Any?) {
        let theme = AppSettings.shared.globalTheme
        AboutWindowController.shared.show(
            appearance: theme.appearance!,
            bgColor: theme.bg,
            fgColor: theme.fg,
            secondaryFgColor: theme.fg.opacity(0.5),
            linkColor: theme.color("colors.link")
        )
    }

    @objc func checkForUpdates(_ sender: Any?) {
        Updater.shared.checkForUpdates(userInitiated: true)
    }

    @objc func showProcesses(_ sender: Any?) {
        ProcessMonitorWindowController.shared.show()
    }

    // MARK: - File menu

    @objc func newWindow(_ sender: Any?) {
        WindowManager.shared.createNewWindow()
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func newPrivacyWindow(_ sender: Any?) {
        WindowManager.shared.createPrivacyWindow()
    }

    @objc func newTab(_ sender: Any?) {
        guard let controller = keyController() else { return }
        controller.addTab(to: controller.activeGroup)
    }

    @objc func newBrowserWindow(_ sender: Any?) {
        WindowManager.shared.createBrowserWindow()
    }

    @objc func newTerminalWindow(_ sender: Any?) {
        WindowManager.shared.createTerminalWindow()
    }

    // MARK: - View menu

    @objc func reloadTab(_ sender: Any?) {
        guard let controller = keyController(), let tabID = controller.selectedTabID else { return }
        controller.reloadTab(id: tabID)
    }

    @objc func reloadFromOrigin(_ sender: Any?) {
        guard let controller = keyController(), let tabID = controller.selectedTabID else { return }
        controller.reloadFromOriginTab(id: tabID)
    }

    @objc func recycleTab(_ sender: Any?) {
        guard let controller = keyController(), let tabID = controller.selectedTabID else { return }
        controller.recycleTab(id: tabID)
    }

    @objc func stopLoading(_ sender: Any?) {
        guard let controller = keyController(), let tabID = controller.selectedTabID else { return }
        controller.stopLoadingTab(id: tabID)
    }

    @objc func zoomIn(_ sender: Any?) { keyController()?.zoomSelectedTab(.zoomIn) }
    @objc func zoomOut(_ sender: Any?) { keyController()?.zoomSelectedTab(.zoomOut) }
    @objc func actualSize(_ sender: Any?) { keyController()?.zoomSelectedTab(.reset) }

    // MARK: - Find (Edit menu)

    @objc func findShow(_ sender: Any?) { keyController()?.findCommand = FindCommand(kind: .show) }
    @objc func findNext(_ sender: Any?) { keyController()?.findCommand = FindCommand(kind: .next) }
    @objc func findPrevious(_ sender: Any?) { keyController()?.findCommand = FindCommand(kind: .previous) }
    @objc func useSelectionForFind(_ sender: Any?) { keyController()?.findCommand = FindCommand(kind: .useSelection) }

    // MARK: - Layout menu

    @objc func layoutUndo(_ sender: Any?) { AppLayoutHistory.shared.undo() }
    @objc func layoutRedo(_ sender: Any?) { AppLayoutHistory.shared.redo() }

    @objc func sessionExport(_ sender: Any?) { SessionManager.shared.exportSession() }
    @objc func sessionImport(_ sender: Any?) { SessionManager.shared.importSession() }

    @objc func windowLayoutExport(_ sender: Any?) { keyController()?.exportWindowLayout() }
    @objc func windowLayoutImport(_ sender: Any?) { keyController()?.importWindowLayout() }
    @objc func windowLayoutCopy(_ sender: Any?) { keyController()?.copyWindowLayout() }
    @objc func windowLayoutPaste(_ sender: Any?) { keyController()?.pasteWindowLayout() }

    @objc func tabLayoutExport(_ sender: Any?) { keyController()?.exportCurrentTabLayout() }
    @objc func tabLayoutImport(_ sender: Any?) { keyController()?.importTabLayout() }
    @objc func tabLayoutCopy(_ sender: Any?) { keyController()?.copyCurrentTabLayout() }
    @objc func tabLayoutPaste(_ sender: Any?) { keyController()?.pasteTabLayout() }

    @objc func showLayoutTree(_ sender: Any?) { LayoutTreeWindowController.shared.show() }

    // MARK: - Help menu

    @objc func previewTheme(_ sender: Any?) {
        Self.showBuiltInPage("theme-preview", title: "Theme Preview")
    }

    @objc func editTheme(_ sender: Any?) { Self.showThemeEditor() }

    /// Also opened from the link in Settings (`DeepscapeBridge`).
    static func showThemeEditor() {
        showBuiltInPage("theme-editor", title: "Edit Theme")
    }

    // MARK: - Built-in pages

    /// Show the bundled `deepscape://<page>`: bring an open copy forward from any window, or
    /// open a new window when none exists, so repeating the command never stacks duplicates.
    private static func showBuiltInPage(_ page: String, title: String) {
        let registry = SurfaceRegistry.shared
        if let id = registry.browserSurface(where: { $0.scheme == "deepscape" && $0.host == page }) {
            registry.revealSurface(surfaceID: id)
            return
        }
        WindowManager.shared.createBrowserWindow(url: URL(string: "deepscape://\(page)"), title: title)
    }

    // MARK: - Validation

    /// Selectors that only make sense against a live window; disabled when none is key. The tab
    /// commands (`reloadTab`/`reloadFromOrigin`/`recycleTab`) additionally need a selected tab.
    private static let needsKeyWindow: Set<Selector> = [
        #selector(newTab(_:)), #selector(reloadTab(_:)), #selector(reloadFromOrigin(_:)),
        #selector(recycleTab(_:)), #selector(zoomIn(_:)), #selector(zoomOut(_:)),
        #selector(actualSize(_:)), #selector(findShow(_:)), #selector(findNext(_:)),
        #selector(findPrevious(_:)), #selector(useSelectionForFind(_:)),
        #selector(windowLayoutExport(_:)), #selector(windowLayoutImport(_:)),
        #selector(windowLayoutCopy(_:)), #selector(windowLayoutPaste(_:)),
        #selector(tabLayoutExport(_:)), #selector(tabLayoutImport(_:)),
        #selector(tabLayoutCopy(_:)), #selector(tabLayoutPaste(_:)),
    ]

    private static let needsSelectedTab: Set<Selector> = [
        #selector(reloadTab(_:)), #selector(reloadFromOrigin(_:)), #selector(recycleTab(_:)),
    ]

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard let action = menuItem.action else { return true }
        switch action {
        case #selector(layoutUndo(_:)): return AppLayoutHistory.shared.canUndo
        case #selector(layoutRedo(_:)): return AppLayoutHistory.shared.canRedo
        // Enabled only mid-load, so ⌘. otherwise reaches the focused view (a terminal's own use).
        case #selector(stopLoading(_:)): return keyController()?.selectedTabIsLoading == true
        default:
            break
        }
        if Self.needsSelectedTab.contains(action) {
            return keyController()?.selectedTabID != nil
        }
        if Self.needsKeyWindow.contains(action) {
            return keyController() != nil
        }
        return true
    }

    // MARK: - Dynamic App-menu items

    /// Show "Register as Default Browser…" only until Deepscape is the default, and "Allow
    /// Notifications…" only until macOS notifications are authorized — matching what the SwiftUI
    /// menu expressed with `if` conditions. Re-evaluated each time the App menu opens.
    func menuNeedsUpdate(_ menu: NSMenu) {
        registerAsDefaultItem?.isHidden = DefaultBrowserStatus.shared.isDefault
        allowNotificationsItem?.isHidden = !SystemNotificationForwarder.shared.showAllowNotificationsItem
    }
}
