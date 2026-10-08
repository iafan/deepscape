//
//  HintLabelsTests.swift
//  DeepscapeTests
//

import XCTest
@testable import Deepscape

final class HintLabelsTests: XCTestCase {

    func testEmpty() {
        XCTAssertEqual(HintLabels.generate(0), [])
        XCTAssertEqual(HintLabels.generate(-3), [])
    }

    func testSingleLettersWhileTheyFit() {
        let count = HintLabels.alphabet.count
        let labels = HintLabels.generate(count)
        XCTAssertEqual(labels.count, count)
        XCTAssertTrue(labels.allSatisfy { $0.count == 1 })
    }

    /// Every count yields exactly that many distinct labels, none a prefix of another — a
    /// prefix would fire its target before the longer label could be typed.
    func testCountUniqueAndPrefixFree() {
        for count in [1, 2, 13, 14, 15, 27, 196, 197, 500] {
            let labels = HintLabels.generate(count)
            XCTAssertEqual(labels.count, count, "count \(count)")
            XCTAssertEqual(Set(labels).count, count, "duplicates at count \(count)")
            for a in labels {
                for b in labels where a != b {
                    XCTAssertFalse(b.hasPrefix(a), "\(a) is a prefix of \(b) at count \(count)")
                }
            }
        }
    }

    /// `n` toggles hints off inside the hint layer, so no label may contain it.
    func testNeverUsesToggleKey() {
        XCTAssertFalse(HintLabels.generate(500).contains { $0.contains("n") })
    }
}
