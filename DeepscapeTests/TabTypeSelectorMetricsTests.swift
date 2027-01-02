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
        let m = metrics(496, 400)
        XCTAssertEqual(m.scale, .regular)
        XCTAssertEqual(m.buttonWidth, 100)
        XCTAssertEqual(m.buttonGap, 32)
        XCTAssertEqual(m.searchWidth, 280)
        XCTAssertEqual(m.searchRise, 60)
    }

    func testGapsCloseBeforeButtonsNarrow() {
        XCTAssertEqual(metrics(445, 400).buttonWidth, 100)
        XCTAssertEqual(metrics(445, 400).buttonGap, 15)
        XCTAssertEqual(metrics(376, 400).buttonGap, 8)
        XCTAssertEqual(metrics(376, 400).buttonWidth, 88)
    }

    func testButtonsFitEveryWidth() {
        for width in stride(from: CGFloat(144), through: 600, by: 1) {
            let m = metrics(width, 400)
            XCTAssertLessThanOrEqual(4 * m.buttonWidth + 3 * m.buttonGap, width + 0.001, "at \(width)")
            XCTAssertLessThan(m.searchWidth, width)
        }
    }

    func testContentFitsEveryHeight() {
        for privacy in [false, true] {
            for height in stride(from: CGFloat(52), through: 400, by: 1) {
                let m = metrics(500, height, privacy: privacy)
                var needed = m.scale.buttonHeight
                switch m.privacyBadge {
                case .iconAndText: needed += m.scale.badgeSpacing + m.scale.badgeHeight
                case .icon: needed += m.scale.badgeSpacing + m.scale.badgeIconSize
                case .hidden: break
                }
                XCTAssertLessThanOrEqual(needed, height, "at \(height), privacy \(privacy)")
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
