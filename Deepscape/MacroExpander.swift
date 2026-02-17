//
//  MacroExpander.swift
//  Deepscape
//

import Foundation

struct MacroExpander {
    /// Expands {{DS_FOLDER_ID}} and {{DS_PORT_BASE}} in a URL string.
    /// Also handles URL-encoded variants (%7B%7B / %7D%7D).
    static func expandMacros(in urlString: String, folderPath: String) -> String {
        let info = FolderRegistry.shared.register(folderPath)
        return urlString
            .replacingOccurrences(of: "{{DS_FOLDER_ID}}", with: info.id)
            .replacingOccurrences(of: "{{DS_PORT_BASE}}", with: String(info.portBase))
            .replacingOccurrences(of: "%7B%7BDS_FOLDER_ID%7D%7D", with: info.id)
            .replacingOccurrences(of: "%7B%7BDS_PORT_BASE%7D%7D", with: String(info.portBase))
    }
}
