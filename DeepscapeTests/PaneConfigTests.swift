//
//  PaneConfigTests.swift
//  DeepscapeTests
//
//  Verifies the uniform pane-tree schema (`scene`) parses: surfaces, splits, and
//  groups decode by their `type` discriminator, nest, carry chrome overrides, and
//  round-trip through the encoder.
//

import XCTest
@testable import Deepscape

final class PaneConfigTests: XCTestCase {

    private func decodeConfig(_ json: String) throws -> WindowConfig {
        try JSONDecoder().decode(WindowConfig.self, from: Data(json.utf8))
    }

    // MARK: - Defaults

    func testEmptyConfigIsEmptyGroup() throws {
        let config = try decodeConfig("{}")
        XCTAssertNil(config.scene)
        guard case .group(let group) = config.sceneNode else {
            return XCTFail("expected default empty group")
        }
        XCTAssertTrue(group.children.isEmpty)
    }

    func testGroupOfSurfacesParses() throws {
        let config = try decodeConfig("""
        {
          "scene": {
            "type": "group",
            "children": [
              { "type": "surface", "title": "A", "url": "https://example.com" },
              { "type": "surface", "title": "S", "kind": "terminal" }
            ]
          }
        }
        """)
        guard case .group(let group) = config.sceneNode else {
            return XCTFail("expected root group")
        }
        XCTAssertEqual(group.children.count, 2)
        XCTAssertEqual(group.children[0].title, "A")
        guard case .surface(let second) = group.children[1] else {
            return XCTFail("expected surface")
        }
        XCTAssertEqual(second.kind, .terminal)
    }

    // MARK: - Split schema

    func testTopLevelSplitParses() throws {
        let config = try decodeConfig("""
        {
          "scene": {
            "type": "split",
            "orientation": "horizontal",
            "ratios": [0.6, 0.4],
            "children": [
              { "type": "surface", "title": "T", "kind": "terminal" },
              { "type": "surface", "title": "Web", "url": "http://localhost:3000" }
            ]
          }
        }
        """)
        guard case .split(let split) = config.sceneNode else {
            return XCTFail("expected root split")
        }
        XCTAssertEqual(split.orientation, .horizontal)
        XCTAssertEqual(split.ratios, [0.6, 0.4])
        XCTAssertEqual(split.children.count, 2)
        XCTAssertEqual(config.sceneNode.allSurfaces.count, 2)
    }

    func testNestedSplitParses() throws {
        let config = try decodeConfig("""
        {
          "scene": {
            "type": "split",
            "orientation": "horizontal",
            "children": [
              { "type": "surface", "title": "T", "kind": "terminal" },
              { "type": "split",
                "orientation": "vertical",
                "children": [
                  { "type": "surface", "title": "A", "url": "http://localhost:3000" },
                  { "type": "surface", "title": "B", "kind": "terminal" }
                ]
              }
            ]
          }
        }
        """)
        XCTAssertEqual(config.sceneNode.allSurfaces.count, 3)
        guard case .split(let outer) = config.sceneNode,
              case .split(let inner) = outer.children[1] else {
            return XCTFail("expected nested split")
        }
        XCTAssertNil(outer.ratios) // omitted → equal split
        XCTAssertEqual(inner.orientation, .vertical)
        XCTAssertEqual(inner.children.count, 2)
    }

    func testGroupChromeOverrides() throws {
        let config = try decodeConfig("""
        {
          "scene": {
            "type": "split",
            "orientation": "vertical",
            "children": [
              { "type": "group", "selected": 0, "toolbarHidden": true, "toolbarStyle": "tiny",
                "children": [ { "type": "surface", "title": "T", "kind": "terminal" } ] }
            ]
          }
        }
        """)
        guard case .split(let split) = config.sceneNode,
              case .group(let group) = split.children[0] else {
            return XCTFail("expected group")
        }
        XCTAssertEqual(group.toolbarHidden, true)
        XCTAssertEqual(group.toolbarStyle, .tiny)
        XCTAssertEqual(group.selected, 0)
    }

    // MARK: - App settings

    func testArgsTakeBooleansAndNumbers() throws {
        let config = try decodeConfig("""
        {
          "scene": {
            "type": "surface", "kind": "file-browser",
            "args": { "on": true, "whole": 5, "part": 0.5, "text": "true" }
          }
        }
        """)
        guard case .surface(let surface) = config.sceneNode else {
            return XCTFail("expected a surface")
        }
        XCTAssertEqual(surface.args, ["on": "true", "whole": "5", "part": "0.5", "text": "true"])
    }

    // MARK: - Opening as a tab

    private func tabContent(ofWindowWith scene: String) throws -> PaneConfig {
        let json = #"{"windows": [{"scene": \#(scene)}]}"#
        return try LayoutFile.decode(from: Data(json.utf8), baseDir: "/").asTabContent
    }

    func testWindowLayoutDropsItsSingleTabGroup() throws {
        let terminal = #"{"type": "surface", "kind": "terminal", "title": "Shell"}"#
        guard case .surface(let surface) = try tabContent(
            ofWindowWith: #"{"type": "group", "toolbarHidden": true, "children": [\#(terminal)]}"#
        ) else { return XCTFail("expected the tab's surface") }
        XCTAssertEqual(surface.title, "Shell")

        guard case .group(let group) = try tabContent(
            ofWindowWith: #"{"type": "group", "children": [\#(terminal), \#(terminal)]}"#
        ) else { return XCTFail("expected the group") }
        XCTAssertEqual(group.children.count, 2)
    }

    // MARK: - Checks

    private func layoutError(_ json: String) -> String? {
        do {
            _ = try LayoutFile.decode(from: Data(json.utf8), baseDir: "/")
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func testSurfaceNeedsAGroup() {
        let surface = #"{"type": "surface", "kind": "terminal"}"#
        let group = #"{"type": "group", "children": [\#(surface)]}"#
        func split(_ child: String) -> String {
            #"{"type": "split", "orientation": "horizontal", "children": [\#(group), \#(child)]}"#
        }
        XCTAssertNil(layoutError(surface))
        XCTAssertNil(layoutError(split(group)))
        XCTAssertEqual(layoutError(split(surface))?.hasPrefix("children[1] is a surface"), true)
        XCTAssertEqual(layoutError(#"{"windows": [{"scene": \#(split(split(surface)))}]}"#)?
            .hasPrefix("windows[0].scene.children[1].children[1] is a surface"), true)
        XCTAssertEqual(layoutError(#"{"windows": [{"scene": \#(surface)}]}"#)?
            .hasPrefix("windows[0].scene is a surface"), true)
    }

    func testErrorsSayWhereAndWhat() {
        XCTAssertEqual(layoutError("""
        {
          "type": "group",
          "children": [
            { "type": "surface", "title": "a \\"] }" },
            { "type": "surfce" }
          ]
        }
        """), "Line 5: children[1].type can’t be \"surfce\". Use \"surface\", \"split\" or \"group\".")
        XCTAssertEqual(layoutError(#"{"type": "split", "children": []}"#),
                       "The layout has no “orientation”. Use \"horizontal\" or \"vertical\".")
        XCTAssertEqual(layoutError(#"{"type": "surface", "kind": "terminal", "autorun": "yes"}"#),
                       "autorun must be true or false, not \"yes\".")
    }

    // MARK: - Round trip

    func testSplitRoundTrips() throws {
        let config = try decodeConfig("""
        {
          "scene": {
            "type": "split", "orientation": "vertical", "ratios": [0.3, 0.7],
            "children": [
              { "type": "surface", "title": "A", "kind": "terminal" },
              { "type": "surface", "title": "B", "kind": "terminal" }
            ]
          }
        }
        """)
        let data = try JSONEncoder().encode(config)
        let reDecoded = try JSONDecoder().decode(WindowConfig.self, from: data)
        XCTAssertEqual(config.sceneNode, reDecoded.sceneNode)
    }
}
