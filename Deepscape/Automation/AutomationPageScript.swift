//
//  AutomationPageScript.swift
//  Deepscape
//
//  The script behind `read-page` and `wait-for` (`resources/injected-scripts/automation`). Put in a
//  page only when a command needs it, in an isolated world of its own, which neither the page nor
//  `run-script` can reach.
//

import WebKit

enum AutomationPageScript {
    static let world = WKContentWorld.world(name: "DeepscapeAutomation")

    private static let source = (JSPreprocessor.load("shared/clickable.js") ?? "")
        + JSPreprocessor.loadScript("automation")

    /// The body of a function that installs the script, unless the page has it, and returns
    /// `call`'s value.
    static func calling(_ call: String) -> String { "\(source)\nreturn await \(call);" }
}
