//
//  FolderRegistry.swift
//  Deepscape
//

import Foundation
import CryptoKit

class FolderRegistry {
    static let shared = FolderRegistry()

    private var entries: [String: (id: String, portBase: Int)] = [:]
    private var nextPortBase = 5180

    /// Registers a folder and returns its (id, portBase). Idempotent.
    func register(_ folderPath: String) -> (id: String, portBase: Int) {
        let normalized = (folderPath as NSString).standardizingPath
        if let existing = entries[normalized] { return existing }
        let id = Self.computeID(normalized)
        let portBase = nextPortBase
        nextPortBase += 10
        entries[normalized] = (id: id, portBase: portBase)
        return (id: id, portBase: portBase)
    }

    /// SHA256 of the path → first 5 bytes → Base36 → truncated/padded to 8 chars.
    static func computeID(_ path: String) -> String {
        let digest = SHA256.hash(data: Data(path.utf8))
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
