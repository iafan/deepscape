//
//  FolderID.swift
//  Deepscape
//

import Foundation
import CryptoKit

/// Short ids derived from text alone, so the same project folder has the same one every time.
enum FolderID {
    /// The id of a project folder (`DS_FOLDER_ID`).
    static func of(_ folderPath: String) -> String {
        hash((folderPath as NSString).standardizingPath)
    }

    /// SHA256 of the text → first 5 bytes → Base36 → truncated/padded to 8 chars.
    static func hash(_ text: String) -> String {
        let digest = SHA256.hash(data: Data(text.utf8))
        let firstFiveBytes = Array(digest.prefix(5))
        // Combine 5 bytes into a single integer for Base36 encoding
        var value: UInt64 = 0
        for byte in firstFiveBytes {
            value = (value << 8) | UInt64(byte)
        }
        let base36 = String(value, radix: 36, uppercase: false)
        // Pad or truncate to exactly 8 characters
        if base36.count >= 8 {
            return String(base36.prefix(8))
        }
        return String(repeating: "0", count: 8 - base36.count) + base36
    }
}
