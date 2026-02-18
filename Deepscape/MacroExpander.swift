//
//  MacroExpander.swift
//  Deepscape
//

import Foundation

struct MacroExpander {
    /// RFC 3986 unreserved characters: ALPHA / DIGIT / "-" / "." / "_" / "~"
    private static let unreserved: CharacterSet = {
        var cs = CharacterSet()
        cs.insert(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return cs
    }()

    /// Expands macros in a URL string.
    /// Also handles URL-encoded variants (%7B%7B / %7D%7D).
    static func expandMacros(in urlString: String, folderPath: String) -> String {
        let info = FolderRegistry.shared.register(folderPath)
        let encodedPath = folderPath.addingPercentEncoding(
            withAllowedCharacters: unreserved
        ) ?? folderPath
        return urlString
            .replacingOccurrences(of: "{{DS_FOLDER_ID}}", with: info.id)
            .replacingOccurrences(of: "{{DS_PORT_BASE}}", with: String(info.portBase))
            .replacingOccurrences(of: "{{DS_PATH}}", with: folderPath)
            .replacingOccurrences(of: "{{DS_PATH_URLENCODED}}", with: encodedPath)
            .replacingOccurrences(of: "%7B%7BDS_FOLDER_ID%7D%7D", with: info.id)
            .replacingOccurrences(of: "%7B%7BDS_PORT_BASE%7D%7D", with: String(info.portBase))
            .replacingOccurrences(of: "%7B%7BDS_PATH%7D%7D", with: folderPath)
            .replacingOccurrences(of: "%7B%7BDS_PATH_URLENCODED%7D%7D", with: encodedPath)
    }
}
