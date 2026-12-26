//
//  DeepscapeApplication.swift
//  Deepscape
//
//  The app object. WebKit hands a key its page didn't use back to the app, as if the user had
//  pressed it, for the menus and the focused window to try. That's right for the user's keys, but
//  one a program sent to a page (`AutomationKeys`) would close the user's tab or type into their
//  terminal, so it ends here.
//

import AppKit

final class DeepscapeApplication: NSApplication {
    override func sendEvent(_ event: NSEvent) {
        if AutomationKeys.takeBack(event) { return }
        super.sendEvent(event)
    }
}
