//
//  JSONLocator.swift
//  Deepscape
//
//  Finds where a value is in JSON text, given its coding path: `JSONDecoder` reports a bad value's
//  path but not its line. For text the decoder has parsed, so malformed JSON isn't handled.
//

import Foundation

struct JSONLocator {
    /// A value's line, counted from 1, and its text.
    struct Location {
        let line: Int
        let text: String
    }

    private let bytes: [UInt8]
    private var position = 0

    private init(_ data: Data) { bytes = Array(data) }

    static func locate(_ path: [CodingKey], in data: Data) -> Location? {
        var locator = JSONLocator(data)
        guard locator.enter(path[...]) else { return nil }
        let start = locator.position
        locator.skipValue()
        return Location(line: 1 + locator.bytes[..<start].count { $0 == UInt8(ascii: "\n") },
                        text: String(decoding: locator.bytes[start..<locator.position], as: UTF8.self))
    }

    private var current: UInt8? { position < bytes.count ? bytes[position] : nil }

    /// Moves to the start of the value at `path` within the value ahead.
    private mutating func enter(_ path: ArraySlice<CodingKey>) -> Bool {
        skipSpace()
        guard let key = path.first else { return current != nil }
        let isObject = current == UInt8(ascii: "{")
        guard isObject || current == UInt8(ascii: "[") else { return false }
        position += 1
        var index = 0
        while true {
            skipSpace()
            guard let byte = current, byte != UInt8(ascii: "}"), byte != UInt8(ascii: "]") else { return false }
            let matches: Bool
            if isObject {
                let start = position
                skipString()
                let name = try? JSONDecoder().decode(String.self, from: Data(bytes[start..<position]))
                matches = name == key.stringValue
                skipSpace()
                position += 1 // the colon
            } else {
                matches = index == key.intValue
            }
            if matches { return enter(path.dropFirst()) }
            skipSpace()
            skipValue()
            skipSpace()
            if current == UInt8(ascii: ",") { position += 1 }
            index += 1
        }
    }

    private mutating func skipSpace() {
        while let byte = current, [0x20, 0x09, 0x0A, 0x0D].contains(byte) { position += 1 }
    }

    private mutating func skipString() {
        position += 1
        while let byte = current, byte != UInt8(ascii: "\"") {
            position += byte == UInt8(ascii: "\\") ? 2 : 1
        }
        position = min(position + 1, bytes.count)
    }

    private mutating func skipValue() {
        var depth = 0
        while let byte = current {
            switch byte {
            case UInt8(ascii: "\""):
                skipString()
                if depth == 0 { return }
            case UInt8(ascii: "{"), UInt8(ascii: "["):
                depth += 1
                position += 1
            case UInt8(ascii: "}"), UInt8(ascii: "]"):
                // At depth 0 it closes the container around a number, `true`, `false` or `null`.
                if depth == 0 { return }
                depth -= 1
                position += 1
                if depth == 0 { return }
            case UInt8(ascii: ","), 0x20, 0x09, 0x0A, 0x0D:
                if depth == 0 { return }
                position += 1
            default:
                position += 1
            }
        }
    }
}
