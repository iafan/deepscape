//
//  KeyboardContextMenu.swift
//  Deepscape
//
//  The context menu leader `/` opens on a web page: WebKit's own menu, as a right-click at the
//  pointer would open it (at the page's center when the pointer is elsewhere). WebKit builds
//  that menu from what lies under the click, so `KeyboardContextMenuController` sends a
//  synthetic right-click — first arming every frame's script, which keeps that one click's
//  events from the page's handlers, so a web app that draws its own context menu can't replace
//  the browser's. Real right-clicks reach the page as usual.
//
//  The script runs in an isolated content world (`world`), in every frame — the click may land
//  in an iframe — so page scripts can't reach its arm function or its message handler; mirrors
//  ThemeStylesheet.
//

import WebKit

enum KeyboardContextMenu {
    /// The world the script defines `__dsArmContextMenu` in, which the native arm eval and the
    /// message handler share.
    static let world = WKContentWorld.world(name: "DeepscapeKeyboardContextMenu")

    /// The message-handler name every frame posts `register` to.
    static let handlerName = "keyboardContextMenu"

    /// At document start, so its capturing listeners precede any the page adds.
    static let userScript = WKUserScript(
        source: JSPreprocessor.loadScript("keyboard-context-menu"),
        injectionTime: .atDocumentStart,
        forMainFrameOnly: false,
        in: world
    )
}
