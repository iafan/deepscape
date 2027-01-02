//
//  PortMacros.swift
//  Deepscape
//
//  How a layout names the ports assigned to its tab (`PortAllocator`): environment variables in the
//  tab's terminals, and macros of the same names in its web addresses. A layout file holds only
//  names, so each copy opened from it can have ports of its own; an open tab holds the real address.
//

import Foundation
import SystemConfiguration

enum PortMacros {
    /// The names for `DS_PORT_BASE` (the block's first port) and `DS_PORT_1`…`DS_PORT_9`, by offset.
    private static let names = ["DS_PORT_BASE"] + (1..<PortAllocator.blockSize).map { "DS_PORT_\($0)" }

    static func environment(base: Int) -> [(key: String, value: String)] {
        names.enumerated().map { (key: $1, value: String(base + $0)) }
    }

    /// Whether `text` — an address or a shell command — names an assigned port.
    static func isUsed(in text: String) -> Bool {
        text.range(of: #"\bDS_PORT_(BASE|[1-9])\b"#, options: .regularExpression) != nil
    }

    /// Whether `text` holds a macro, which keeps it from parsing as a URL.
    static func hasMacro(_ text: String) -> Bool {
        names.contains { text.contains("{{\($0)}}") }
    }

    static func expand(in text: String, base: Int) -> String {
        names.enumerated().reduce(text) { text, name in
            text.replacingOccurrences(of: "{{\(name.element)}}", with: String(base + name.offset))
        }
    }

    /// `address` with its port as a macro, when it's a local address on one of the block's ports;
    /// nil for any other, which is saved as it is.
    static func insert(into address: String, base: Int) -> String? {
        guard let components = URLComponents(string: address),
              let host = components.host, isLocal(host),
              let port = components.port, names.indices.contains(port - base),
              let text = components.string, let range = components.rangeOfPort else { return nil }
        return text.replacingCharacters(in: range, with: "{{\(names[port - base])}}")
    }

    /// Whether `host` is this Mac: a loopback name or address, or its own Bonjour name.
    private static func isLocal(_ host: String) -> Bool {
        let host = host.lowercased()
        return host == "localhost" || host.hasSuffix(".localhost")
            || ["127.0.0.1", "::1", "[::1]"].contains(host)
            || host == bonjourName
    }

    private static var bonjourName: String? {
        (SCDynamicStoreCopyLocalHostName(nil) as String?).map { $0.lowercased() + ".local" }
    }
}
