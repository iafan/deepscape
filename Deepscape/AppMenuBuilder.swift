//
//  AppMenuBuilder.swift
//  Deepscape
//
//  Builds the AppKit main menu (`NSApp.mainMenu`), installed by `AppDelegate` at launch in place
//  of SwiftUI's `.commands`. AppKit is used so editing items validate through the responder chain:
//  Cut/Copy/Paste/Paste and Match Style and Undo/Redo target First Responder (`nil` target) and
//  grey out on their own when the focused WKWebView/text field can't perform them — behavior a
//  SwiftUI command button cannot express (see `AppMenuActions`).
//
//  This file is construction only. App-specific items target `AppMenuActions.shared`, which also
//  supplies validation and the show/hide of the state-dependent App-menu items. Top-level order:
//  App, File, Edit, Layout, View, Window (Edit Theme and Preview Theme live under the App
//  menu, so no Help menu).
//

import AppKit

enum AppMenuBuilder {
    private static let appName = "Deepscape"
    private static let actions = AppMenuActions.shared

    static func build() -> NSMenu {
        let main = NSMenu()
        main.addItem(topLevel(appMenu()))
        main.addItem(topLevel(fileMenu()))
        main.addItem(topLevel(editMenu()))
        main.addItem(topLevel(layoutMenu()))
        main.addItem(topLevel(viewMenu()))
        main.addItem(topLevel(windowMenu()))
        return main
    }

    // MARK: - Helpers

    /// Wrap a submenu in the carrier item the menu bar holds (its title comes from the submenu).
    private static func topLevel(_ submenu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem()
        item.title = submenu.title
        item.submenu = submenu
        return item
    }

    /// An app-specific item routed to `AppMenuActions.shared`. `key` is the lowercase key
    /// equivalent ("" for none); `symbol` sets an SF Symbol image to match the former SwiftUI Labels.
    @discardableResult
    private static func item(_ title: String, _ selector: Selector, key: String = "",
                             modifiers: NSEvent.ModifierFlags = .command, symbol: String? = nil,
                             in menu: NSMenu) -> NSMenuItem {
        let menuItem = NSMenuItem(title: title, action: selector, keyEquivalent: key)
        menuItem.keyEquivalentModifierMask = key.isEmpty ? [] : modifiers
        menuItem.target = actions
        if let symbol { menuItem.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        menu.addItem(menuItem)
        return menuItem
    }

    /// A standard editing/window item routed through the responder chain (First Responder), so the
    /// focused view both performs and validates it. `symbol` mirrors the former SwiftUI Label.
    @discardableResult
    private static func responderItem(_ title: String, _ selector: Selector, key: String = "",
                                      modifiers: NSEvent.ModifierFlags = .command, symbol: String? = nil,
                                      in menu: NSMenu) -> NSMenuItem {
        let menuItem = NSMenuItem(title: title, action: selector, keyEquivalent: key)
        menuItem.keyEquivalentModifierMask = key.isEmpty ? [] : modifiers
        menuItem.target = nil  // route to whatever responder can handle it
        if let symbol { menuItem.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        menu.addItem(menuItem)
        return menuItem
    }

    // MARK: - App menu

    private static func appMenu() -> NSMenu {
        let menu = NSMenu(title: appName)
        menu.delegate = actions  // toggles the state-dependent items on open (menuNeedsUpdate)

        item("About \(appName)", #selector(AppMenuActions.showAbout(_:)), symbol: "info.circle", in: menu)
        item("Check for Updates\u{2026}", #selector(AppMenuActions.checkForUpdates(_:)),
             symbol: "arrow.up.arrow.down", in: menu)
        item("Show Processes", #selector(AppMenuActions.showProcesses(_:)), symbol: "cpu", in: menu)
        menu.addItem(.separator())

        item("Settings\u{2026}", #selector(AppMenuActions.showSettings(_:)), key: ",", symbol: "gear", in: menu)
        item("Edit Theme", #selector(AppMenuActions.editTheme(_:)), symbol: "paintbrush", in: menu)
        item("Preview Theme", #selector(AppMenuActions.previewTheme(_:)), symbol: "paintpalette", in: menu)
        menu.addItem(.separator())

        // Shown only while Deepscape isn't the default browser / notifications aren't authorized
        // (see AppMenuActions.menuNeedsUpdate). Kept in the tree; their visibility is toggled.
        actions.registerAsDefaultItem = item("Register as Default Browser\u{2026}",
            #selector(AppMenuActions.registerAsDefaultBrowser(_:)), symbol: "globe", in: menu)
        actions.allowNotificationsItem = item("Allow Notifications\u{2026}",
            #selector(AppMenuActions.allowNotifications(_:)), symbol: "bell", in: menu)
        menu.addItem(.separator())

        // Standard Services / hide / quit block (First Responder + NSApplication selectors).
        let services = NSMenu(title: "Services")
        let servicesItem = NSMenuItem(title: "Services", action: nil, keyEquivalent: "")
        servicesItem.submenu = services
        menu.addItem(servicesItem)
        NSApp.servicesMenu = services
        menu.addItem(.separator())

        responderItem("Hide \(appName)", #selector(NSApplication.hide(_:)), key: "h", in: menu)
        responderItem("Hide Others", #selector(NSApplication.hideOtherApplications(_:)),
                      key: "h", modifiers: [.command, .option], in: menu)
        responderItem("Show All", #selector(NSApplication.unhideAllApplications(_:)), in: menu)
        menu.addItem(.separator())

        responderItem("Quit \(appName)", #selector(NSApplication.terminate(_:)), key: "q",
                      symbol: "xmark.rectangle", in: menu)
        return menu
    }

    // MARK: - File menu

    private static func fileMenu() -> NSMenu {
        let menu = NSMenu(title: "File")
        item("New Window", #selector(AppMenuActions.newWindow(_:)), key: "n", in: menu)
        item("New Privacy Window", #selector(AppMenuActions.newPrivacyWindow(_:)),
             key: "n", modifiers: [.command, .shift], in: menu)
        item("New Tab", #selector(AppMenuActions.newTab(_:)), key: "t", in: menu)
        menu.addItem(.separator())
        // No key equivalent: these are reached by the leader key (the "􀪗 B/T" hint in the title).
        item("New Browser Window (􀪗 B)", #selector(AppMenuActions.newBrowserWindow(_:)), in: menu)
        item("New Terminal Window (􀪗 T)", #selector(AppMenuActions.newTerminalWindow(_:)), in: menu)
        menu.addItem(.separator())
        responderItem("Close Window", #selector(NSWindow.performClose(_:)), key: "w", in: menu)
        menu.addItem(.separator())
        // AppKit's standard document-print selector, routed through the responder chain: only a
        // surface that can print implements it (`DeepscapeWebView`), so the item greys out when a
        // terminal or anything else is focused. `print:` is avoided because every NSView answers it.
        responderItem("Print\u{2026}", #selector(NSDocument.printDocument(_:)), key: "p",
                      symbol: "printer", in: menu)
        return menu
    }

    // MARK: - Edit menu

    private static func editMenu() -> NSMenu {
        let menu = NSMenu(title: "Edit")
        responderItem("Undo", Selector(("undo:")), key: "z", in: menu)
        responderItem("Redo", Selector(("redo:")), key: "z", modifiers: [.command, .shift], in: menu)
        menu.addItem(.separator())

        responderItem("Cut", #selector(NSText.cut(_:)), key: "x", in: menu)
        responderItem("Copy", #selector(NSText.copy(_:)), key: "c", in: menu)
        responderItem("Paste", #selector(NSText.paste(_:)), key: "v", in: menu)
        // Routes to the focused WKWebView's pasteAsPlainText: (WebKit's PasteAsPlainText edit
        // command), pasting the clipboard's plain string; greys out when no editable is focused.
        responderItem("Paste and Match Style", #selector(NSTextView.pasteAsPlainText(_:)),
                      key: "v", modifiers: [.command, .option, .shift],
                      symbol: "document.on.clipboard", in: menu)
        responderItem("Delete", #selector(NSText.delete(_:)), in: menu)
        responderItem("Select All", #selector(NSText.selectAll(_:)), key: "a", in: menu)
        menu.addItem(.separator())

        item("Find\u{2026}", #selector(AppMenuActions.findShow(_:)), key: "f", in: menu)
        item("Find Next", #selector(AppMenuActions.findNext(_:)), key: "g", in: menu)
        item("Find Previous", #selector(AppMenuActions.findPrevious(_:)),
             key: "g", modifiers: [.command, .shift], in: menu)
        item("Use Selection for Find", #selector(AppMenuActions.useSelectionForFind(_:)), key: "e", in: menu)
        return menu
    }

    // MARK: - Layout menu

    private static func layoutMenu() -> NSMenu {
        let menu = NSMenu(title: "Layout")
        // Layout undo/redo use the leader key (􀪗 Z / 􀪗 ⇧Z), not ⌘Z — that stays with text editing.
        item("Undo (􀪗 Z)", #selector(AppMenuActions.layoutUndo(_:)), in: menu)
        item("Redo (􀪗 ⇧Z)", #selector(AppMenuActions.layoutRedo(_:)), in: menu)
        menu.addItem(.separator())

        let session = NSMenu(title: "Session")
        item("Export\u{2026}", #selector(AppMenuActions.sessionExport(_:)), in: session)
        item("Import\u{2026}", #selector(AppMenuActions.sessionImport(_:)), in: session)
        addSubmenu(session, to: menu)

        let window = NSMenu(title: "Window")
        item("Export\u{2026}", #selector(AppMenuActions.windowLayoutExport(_:)), in: window)
        item("Import\u{2026}", #selector(AppMenuActions.windowLayoutImport(_:)), in: window)
        window.addItem(.separator())
        item("Copy", #selector(AppMenuActions.windowLayoutCopy(_:)), in: window)
        item("Paste", #selector(AppMenuActions.windowLayoutPaste(_:)), in: window)
        addSubmenu(window, to: menu)

        let tab = NSMenu(title: "Current Tab")
        item("Export\u{2026}", #selector(AppMenuActions.tabLayoutExport(_:)), in: tab)
        item("Import\u{2026}", #selector(AppMenuActions.tabLayoutImport(_:)), in: tab)
        tab.addItem(.separator())
        item("Copy", #selector(AppMenuActions.tabLayoutCopy(_:)), in: tab)
        item("Paste", #selector(AppMenuActions.tabLayoutPaste(_:)), in: tab)
        addSubmenu(tab, to: menu)

        menu.addItem(.separator())
        item("Show Tree", #selector(AppMenuActions.showLayoutTree(_:)), in: menu)
        return menu
    }

    private static func addSubmenu(_ submenu: NSMenu, to menu: NSMenu) {
        let carrier = NSMenuItem(title: submenu.title, action: nil, keyEquivalent: "")
        carrier.submenu = submenu
        menu.addItem(carrier)
    }

    // MARK: - View menu

    private static func viewMenu() -> NSMenu {
        let menu = NSMenu(title: "View")
        item("Reload Tab", #selector(AppMenuActions.reloadTab(_:)), key: "r", in: menu)
        item("Reload from Origin", #selector(AppMenuActions.reloadFromOrigin(_:)),
             key: "r", modifiers: [.command, .option], in: menu)
        item("Recycle Tab", #selector(AppMenuActions.recycleTab(_:)),
             key: "r", modifiers: [.command, .control], in: menu)
        item("Stop Loading", #selector(AppMenuActions.stopLoading(_:)), key: ".", in: menu)
        menu.addItem(.separator())
        item("Zoom In", #selector(AppMenuActions.zoomIn(_:)), key: "=", in: menu)
        item("Zoom Out", #selector(AppMenuActions.zoomOut(_:)), key: "-", in: menu)
        item("Actual Size", #selector(AppMenuActions.actualSize(_:)), key: "0", in: menu)
        return menu
    }

    // MARK: - Window menu

    private static func windowMenu() -> NSMenu {
        let menu = NSMenu(title: "Window")
        responderItem("Minimize", #selector(NSWindow.performMiniaturize(_:)), key: "m", in: menu)
        responderItem("Zoom", #selector(NSWindow.performZoom(_:)), in: menu)
        menu.addItem(.separator())
        responderItem("Bring All to Front", #selector(NSApplication.arrangeInFront(_:)), in: menu)
        // Lets AppKit append and manage the live window list below the standard items.
        NSApp.windowsMenu = menu
        return menu
    }

}
