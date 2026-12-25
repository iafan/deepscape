//
//  AppArgs.swift
//  Deepscape
//
//  Reads an app's `args` from a config file. Settings are kept as text, since they reach the app as
//  URL query parameters, but a config may write an on/off or number setting as a JSON boolean or
//  number.
//

import Foundation

extension KeyedDecodingContainer {
    func decodeArgsIfPresent(forKey key: Key) throws -> [String: String]? {
        try decodeIfPresent([String: ArgText].self, forKey: key)?.mapValues(\.text)
    }
}

/// The text of a JSON string, boolean or number.
private struct ArgText: Decodable {
    let text: String

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let flag = try? container.decode(Bool.self) {
            text = String(flag)
        } else if let whole = try? container.decode(Int.self) {
            // Before `Double`, which would write 5 as "5.0".
            text = String(whole)
        } else if let number = try? container.decode(Double.self) {
            text = String(number)
        } else if let string = try? container.decode(String.self) {
            text = string
        } else {
            throw DecodingError.dataCorruptedError(
                in: container, debugDescription: "Expected a string, a number, true or false.")
        }
    }
}
