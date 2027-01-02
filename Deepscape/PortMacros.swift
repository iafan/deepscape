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
    static let names = ["DS_PORT_BASE"] + (1..<PortAllocator.blockSize).map { "DS_PORT_\($0)" }

    static func environment(base: Int) -> [(key: String, value: String)] {
        names.enumerated().map { (key: $1, value: String(base + $0)) }
    }

    /// Whether `text` — an address or a shell command — names an assigned port.
    static func isUsed(in text: String) -> Bool {
        text.range(of: #"\bDS_PORT_(BASE|[1-9])\b"#, options: .regularExpression) != nil
    }

    /// Whether `text` uses the port called `name`.
    static func isUsed(_ name: String, in text: String) -> Bool {
        text.range(of: #"\b\#(name)\b"#, options: .regularExpression) != nil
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
        replacePort(in: address) { port in
            names.indices.contains(port - base) ? "{{\(names[port - base])}}" : nil
        }
    }

    /// The port in `address`, when it's on this Mac and names one.
    static func localPort(in address: String) -> Int? {
        guard let components = URLComponents(string: address), let host = components.host, isLocal(host)
        else { return nil }
        return components.port
    }

    /// `address` with its port replaced by what `replacement` gives for it; nil when that's nil or
    /// the address isn't on this Mac.
    static func replacePort(in address: String, with replacement: (Int) -> String?) -> String? {
        guard let port = localPort(in: address), let new = replacement(port),
              let components = URLComponents(string: address),
              let text = components.string, let range = components.rangeOfPort else { return nil }
        return text.replacingCharacters(in: range, with: new)
    }

    /// Whether `host` is this Mac: a loopback name or address, or its own Bonjour name.
    static func isLocal(_ host: String) -> Bool {
        let host = host.lowercased()
        return host == "localhost" || host.hasSuffix(".localhost")
            || ["127.0.0.1", "::1", "[::1]"].contains(host)
            || host == bonjourName
    }

    private static var bonjourName: String? {
        (SCDynamicStoreCopyLocalHostName(nil) as String?).map { $0.lowercased() + ".local" }
    }
}
