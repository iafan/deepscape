//
//  PaneConfigTests.swift
//  DeepscapeTests
//
//  Phase 0 of split views — verifies the pane/split config schema parses and
//  that legacy `tabs` configs still resolve to a single root tab group.
//

import XCTest
@testable import Deepscape

final class PaneConfigTests: XCTestCase {

    private func decodeConfig(_ json: String) throws -> WindowConfig {
        try JSONDecoder().decode(WindowConfig.self, from: Data(json.utf8))
    }

    // MARK: - Backward compatibility

    func testLegacyTabsBecomesRootTabGroup() throws {
        let config = try decodeConfig("""
        { "tabs": [ { "title": "A", "url": "https://example.com" }, { "title": "S", "app": "terminal" } ] }
        """)
        XCTAssertNil(config.split)
        guard case .tabGroup(let group) = config.rootPane else {
            return XCTFail("expected root tab group")
        }
        XCTAssertEqual(group.tabs.count, 2)
        XCTAssertEqual(group.tabs[0].title, "A")
        XCTAssertEqual(group.tabs[1].app, .terminal)
    }

    func testEmptyConfigIsEmptyTabGroup() throws {
        let config = try decodeConfig("{}")
        guard case .tabGroup(let group) = config.rootPane else {
            return XCTFail("expected root tab group")
        }
        XCTAssertTrue(group.tabs.isEmpty)
    }

    // MARK: - Split schema

    func testTopLevelSplitParses() throws {
        let config = try decodeConfig("""
        {
          "split": {
            "orientation": "horizontal",
            "ratios": [0.6, 0.4],
            "panes": [
              { "tabs": [ { "title": "T", "app": "terminal" } ] },
              { "tabs": [ { "title": "Web", "url": "http://localhost:3000" } ] }
            ]
          }
        }
        """)
        guard case .split(let split) = config.rootPane else {
            return XCTFail("expected root split")
        }
        XCTAssertEqual(split.orientation, .horizontal)
        XCTAssertEqual(split.ratios, [0.6, 0.4])
        XCTAssertEqual(split.panes.count, 2)
        XCTAssertEqual(config.rootPane.allTabs.count, 2)
    }

    func testNestedSplitParses() throws {
        let config = try decodeConfig("""
        {
          "split": {
            "orientation": "horizontal",
            "panes": [
              { "tabs": [ { "title": "T", "app": "terminal" } ] },
              { "split": {
                  "orientation": "vertical",
                  "panes": [
                    { "tabs": [ { "title": "A", "url": "http://localhost:3000" } ] },
                    { "tabs": [ { "title": "B", "app": "terminal" } ] }
                  ]
              } }
            ]
          }
        }
        """)
        XCTAssertEqual(config.rootPane.allTabs.count, 3)
        guard case .split(let outer) = config.rootPane,
              case .split(let inner) = outer.panes[1] else {
            return XCTFail("expected nested split")
        }
        XCTAssertNil(outer.ratios) // omitted → equal split
        XCTAssertEqual(inner.orientation, .vertical)
        XCTAssertEqual(inner.panes.count, 2)
    }

    func testTabGroupChromeOverrides() throws {
        let config = try decodeConfig("""
        {
          "split": {
            "orientation": "vertical",
            "panes": [
              { "tabs": [ { "title": "T", "app": "terminal" } ], "selected": 0, "toolbarHidden": true, "toolbarStyle": "tiny" }
            ]
          }
        }
        """)
        guard case .split(let split) = config.rootPane,
              case .tabGroup(let group) = split.panes[0] else {
            return XCTFail("expected tab group")
        }
        XCTAssertEqual(group.toolbarHidden, true)
        XCTAssertEqual(group.toolbarStyle, .tiny)
        XCTAssertEqual(group.selected, 0)
    }

    // MARK: - Round trip

    func testSplitRoundTrips() throws {
        let config = try decodeConfig("""
        { "split": { "orientation": "vertical", "ratios": [0.3, 0.7],
          "panes": [ { "tabs": [ { "title": "A", "app": "terminal" } ] },
                     { "tabs": [ { "title": "B", "app": "terminal" } ] } ] } }
        """)
        let data = try JSONEncoder().encode(config)
        let reDecoded = try JSONDecoder().decode(WindowConfig.self, from: data)
        XCTAssertEqual(config.rootPane, reDecoded.rootPane)
    }
}
