//
//  TabProperties.swift
//  Deepscape
//
//  What the Edit dialog (`TabEditSheet`) and the automation socket's `edit-tab` can change about a
//  tab. `WindowController+TabEdit` reads them from a tab and applies them. Kept free of any app
//  dependency so the sheet stays buildable in the DeepscapePreview target.
//

import Foundation

struct TabProperties: Equatable {
    /// The user's own title; empty for an automatic one.
    var title: String
    var content: Content

    enum Content: Equatable {
        case browser(initialUrl: URL?, autoOpen: Bool)
        case terminal(initialDir: String?, command: String?, autorun: Bool)
        /// An app that declares properties, with its surface's `args`.
        case plugin(args: [String: String])
        /// A container, a New Tab, or an app that declares no properties.
        case titleOnly
    }
}
