//
//  TabTypeSelectorMetricsTests.swift
//  DeepscapeTests
//
//  Unit tests for how the tab type selector fits its pane.
//

import XCTest
@testable import Deepscape

final class TabTypeSelectorMetricsTests: XCTestCase {
    private func metrics(_ width: CGFloat, _ height: CGFloat, privacy: Bool = false) -> TabTypeSelectorMetrics {
        TabTypeSelectorMetrics(size: CGSize(width: width, height: height), privacyMode: privacy)
    }

    func testRoomyPaneIsFullSize() {
        let m = metrics(600, 400)
        XCTAssertEqual(m.scale, .regular)
        XCTAssertEqual(m.buttonWidth, 100)
        XCTAssertEqual(m.buttonGap, 32)
        XCTAssertEqual(m.searchWidth, 280)
        XCTAssertEqual(m.searchRise, 60)
    }

    func testGapsCloseBeforeTheLineBreaks() {
        XCTAssertEqual(metrics(800, 400).buttonGap, 32)
        XCTAssertEqual(metrics(525, 400).buttonGap, 20)
        XCTAssertEqual(metrics(450, 400).buttonGap, 8)
        XCTAssertEqual(metrics(450, 400).buttonWidth, 100)
    }

    func testGridKeepsTheClosedGapsAndThenItsRoomAtTheSides() {
        XCTAssertEqual(metrics(449, 400).buttonGap, 8)
        XCTAssertEqual(metrics(449, 400).buttonWidth, 100)
        XCTAssertEqual(metrics(240, 400).buttonWidth, 100)
        // From the pane's edge to the middle of the button beside it.
        func side(_ width: CGFloat) -> CGFloat {
            let m = metrics(width, 400)
            return (width - m.buttonGap - m.buttonWidth) / 2
        }
        XCTAssertEqual(side(240), 66)
        XCTAssertEqual(side(225), 66)
        XCTAssertEqual(side(208), 66)
        XCTAssertEqual(side(190), side(170))
    }

    private func arrangement(_ width: CGFloat, _ height: CGFloat) -> String {
        let m = metrics(width, height)
        return "\(m.scale) \(m.columns)"
    }

    func testBecomesAGridBeforeGettingSmaller() {
        XCTAssertEqual(arrangement(450, 400), "regular 4")
        XCTAssertEqual(arrangement(449, 400), "regular 2")
        XCTAssertEqual(arrangement(192, 400), "regular 2")
        XCTAssertEqual(arrangement(191, 400), "small 2")
        XCTAssertEqual(arrangement(149, 400), "iconOnly 2")
    }

    func testShortPaneStaysOnOneLine() {
        // Too short for the full-size grid: one line at full size, a smaller one, then a smaller grid.
        XCTAssertEqual(arrangement(449, 215), "regular 4")
        XCTAssertEqual(arrangement(320, 215), "regular 4")
        XCTAssertEqual(arrangement(290, 215), "small 4")
        XCTAssertEqual(arrangement(200, 215), "small 2")
        XCTAssertEqual(arrangement(200, 100), "iconOnly 4")
        XCTAssertEqual(arrangement(600, 60), "iconOnly 4")
    }

    func testButtonsFitEveryWidth() {
        for width in stride(from: CGFloat(72), through: 600, by: 1) {
            let m = metrics(width, 400), columns = CGFloat(m.columns)
            XCTAssertLessThanOrEqual(columns * m.buttonWidth + (columns - 1) * m.buttonGap, width + 0.001, "at \(width)")
            XCTAssertLessThan(m.searchWidth, width)
            if width >= 96 {
                let side = (width - columns * m.buttonWidth - (columns - 1) * m.buttonGap) / 2
                XCTAssertGreaterThanOrEqual(side, 12 - 0.001, "at \(width)")
            }
        }
    }

    func testContentFitsEveryHeight() {
        for privacy in [false, true] {
            for width in [CGFloat(500), 200] {
                for height in stride(from: CGFloat(52), through: 500, by: 1) {
                    let m = metrics(width, height, privacy: privacy)
                    var needed = m.buttonsHeight
                    switch m.privacyBadge {
                    case .iconAndText: needed += m.scale.badgeSpacing + m.scale.badgeHeight
                    case .icon: needed += m.scale.badgeSpacing + m.scale.badgeIconSize
                    case .hidden: break
                    }
                    XCTAssertLessThanOrEqual(needed, height, "at \(width)×\(height), privacy \(privacy)")
                }
            }
        }
    }

    func testShortPrivacyPaneDropsTextThenIcon() {
        XCTAssertEqual(metrics(500, 260, privacy: true).scale, .regular)
        XCTAssertEqual(metrics(500, 200, privacy: true).scale, .small)
        XCTAssertEqual(metrics(500, 200, privacy: true).privacyBadge, .iconAndText)
        XCTAssertEqual(metrics(500, 150, privacy: true).privacyBadge, .icon)
        XCTAssertEqual(metrics(500, 120, privacy: true).privacyBadge, .hidden)
    }
}
