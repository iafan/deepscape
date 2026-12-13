//
//  Punycode.swift
//  Deepscape
//
//  Punycode encoding (RFC 3492) of domain names, so a filter rule's non-ASCII domain
//  (`fanserial.сс`) can go into a WebKit content-blocker trigger, which accepts only lower-case
//  ASCII domains — one such domain fails the compile of the whole list it's in.
//

import Foundation

nonisolated enum Punycode {
    /// `domain` with every non-ASCII label encoded as `xn--…` (lower-cased and NFC-normalized
    /// first, as IDNA does), or nil when a label can't be encoded. ASCII labels pass through,
    /// lower-cased. Wildcards (`*`) and other ASCII punctuation are left to the caller.
    static func encodeDomain(_ domain: String) -> String? {
        let labels = domain.precomposedStringWithCanonicalMapping.lowercased()
            .split(separator: ".", omittingEmptySubsequences: false)
        var out: [String] = []
        out.reserveCapacity(labels.count)
        for label in labels {
            if label.allSatisfy(\.isASCII) {
                out.append(String(label))
            } else if let encoded = encodeLabel(String(label)) {
                out.append("xn--" + encoded)
            } else {
                return nil
            }
        }
        return out.joined(separator: ".")
    }

    // RFC 3492 parameters for IDNA.
    private static let base = 36, tMin = 1, tMax = 26, skew = 38, damp = 700
    private static let initialBias = 72, initialN = 0x80

    /// The Punycode of one label (without the `xn--` prefix), or nil on overflow.
    static func encodeLabel(_ label: String) -> String? {
        let input = label.unicodeScalars.map { Int($0.value) }
        var output = input.filter { $0 < 0x80 }.map { Character(Unicode.Scalar(UInt8($0))) }
        let basicCount = output.count
        var handled = basicCount
        if basicCount > 0 { output.append("-") }

        var n = initialN, delta = 0, bias = initialBias
        while handled < input.count {
            // The smallest code point not yet handled.
            guard let m = input.filter({ $0 >= n }).min() else { return nil }
            let (product, overflow) = (m - n).multipliedReportingOverflow(by: handled + 1)
            if overflow { return nil }
            delta += product
            n = m
            for c in input {
                if c < n { delta += 1 }
                if c == n {
                    // Emit delta as a variable-length integer.
                    var q = delta
                    var k = base
                    while true {
                        let t = k <= bias ? tMin : (k >= bias + tMax ? tMax : k - bias)
                        if q < t { break }
                        output.append(digit(t + (q - t) % (base - t)))
                        q = (q - t) / (base - t)
                        k += base
                    }
                    output.append(digit(q))
                    bias = adapt(delta, numPoints: handled + 1, firstTime: handled == basicCount)
                    delta = 0
                    handled += 1
                }
            }
            delta += 1
            n += 1
        }
        return String(output)
    }

    private static func digit(_ d: Int) -> Character {
        // 0–25 → a–z, 26–35 → 0–9.
        Character(Unicode.Scalar(UInt8(d < 26 ? d + 97 : d + 22)))
    }

    private static func adapt(_ delta: Int, numPoints: Int, firstTime: Bool) -> Int {
        var delta = firstTime ? delta / damp : delta / 2
        delta += delta / numPoints
        var k = 0
        while delta > ((base - tMin) * tMax) / 2 {
            delta /= base - tMin
            k += base
        }
        return k + (base - tMin + 1) * delta / (delta + skew)
    }
}
