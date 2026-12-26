//
//  AutomationFile.swift
//  Deepscape
//
//  Files a program names in an automation request.
//

import Foundation

enum AutomationFile {
    /// The full path in `value`.
    static func path(_ value: Any) throws -> String {
        guard let path = try AutomationValue.text(value, "file") else {
            throw AutomationValue.badValue("file", "a path")
        }
        return try AutomationValue.absolutePath(path, "file")
    }

    /// Whether a request lets its file replace one that exists.
    static func overwrites(_ parameters: [String: Any]) throws -> Bool {
        try parameters["overwrite"].map { try AutomationValue.flag($0, "overwrite") } ?? false
    }

    static func write(_ data: Data, to path: String, overwrite: Bool) throws {
        do {
            try data.write(to: URL(fileURLWithPath: path), options: overwrite ? .atomic : .withoutOverwriting)
        } catch CocoaError.fileWriteFileExists {
            throw AutomationError(code: "file-exists", message: "\(path) exists; “overwrite” replaces it")
        } catch CocoaError.fileNoSuchFile {
            // The system's own message says the file is what's missing.
            let folder = (path as NSString).deletingLastPathComponent
            throw AutomationError(code: "file-error", message: "there’s no folder \(folder)")
        } catch {
            throw AutomationError(code: "file-error", message: error.localizedDescription)
        }
    }
}
