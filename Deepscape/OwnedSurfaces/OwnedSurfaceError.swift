//
//  OwnedSurfaceError.swift
//  Deepscape
//
//  Why an app page's request about its owned panes failed (see `OwnedPanes`). The description
//  is what the page's promise rejects with.
//

import Foundation

enum OwnedSurfaceError: LocalizedError {
    case notDeclared
    case notInTab
    case denied
    case notLoaded
    case unknownKey(String)
    case hidden(String)
    case unsupportedURL
    case invalidRequest(String)
    case scriptUnavailable(String)
    case script(String)

    var errorDescription: String? {
        switch self {
        case .notDeclared: "The app's manifest declares no surfaces"
        case .notInTab: "Only an app's page in a tab can own surfaces"
        case .denied: "The user didn't allow the app to control web pages"
        case .notLoaded: "The app's page isn't loaded"
        case .unknownKey(let key): "No surface named \"\(key)\""
        case .hidden(let key): "The surface \"\(key)\" is hidden"
        case .unsupportedURL: "A surface loads http and https pages only"
        case .invalidRequest(let detail): detail
        case .scriptUnavailable(let path): "Couldn't load the content script \(path) from the app"
        case .script(let message): message
        }
    }
}
