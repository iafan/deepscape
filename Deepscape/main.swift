//
//  main.swift
//  Deepscape
//
//  Classic AppKit entry point. Deepscape uses the AppKit application lifecycle rather than the
//  SwiftUI `App`/`Scene` lifecycle: all real windows are created imperatively (`WindowManager` /
//  `WindowController`, hosting SwiftUI via `NSHostingView`), and the menu bar is owned in AppKit
//  (`AppMenuBuilder`) so editing commands validate through the responder chain. A SwiftUI `App`
//  would derive `NSApp.mainMenu` from its scenes' `commands` and reinstall it on launch/activation,
//  overwriting the AppKit menu — so there is deliberately no SwiftUI `App` here.
//
//  SwiftUI views still work throughout; only the app-level lifecycle is AppKit.
//

import AppKit

let application = DeepscapeApplication.shared
let delegate = AppDelegate()
application.delegate = delegate
application.run()
