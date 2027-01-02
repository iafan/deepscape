//
//  String+FileName.swift
//  Deepscape
//

import Foundation

extension String {
    /// This text as a file's name, without path separators; nil when that leaves nothing, or a name
    /// that would hide the file.
    var asFileName: String? {
        let cleaned = components(separatedBy: CharacterSet(charactersIn: "/\\:")).joined(separator: "-")
            .trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty || cleaned.hasPrefix(".") ? nil : cleaned
    }
}
