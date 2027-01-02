//
//  PortMacrosTests.swift
//  DeepscapeTests
//
//  A tab's ports in its layout: real numbers in an open tab, names in a file.
//

import XCTest
@testable import Deepscape

final class PortMacrosTests: XCTestCase {
    private func tab(_ json: String) throws -> PaneConfig {
        try LayoutFile.decode(from: Data(json.utf8), baseDir: "/").asTabContent
    }

    private func url(_ config: PaneConfig, _ index: Int = 0) -> String? {
        let browser = config.allSurfaces[index].browser
        return browser?.rawURLString ?? browser?.initialUrl?.absoluteString
    }

    private let project = """
    {"type": "split", "orientation": "horizontal", "children": [
      {"type": "group", "children": [
        {"type": "surface", "initialUrl": "http://localhost:{{DS_PORT_BASE}}/a?b=1"},
        {"type": "surface", "currentUrl": "http://127.0.0.1:{{DS_PORT_1}}/"},
        {"type": "surface", "initialUrl": "http://localhost:5173/"}]},
      {"type": "group", "children": [
        {"type": "surface", "kind": "terminal", "command": "serve --port $DS_PORT_BASE"}]}]}
    """

    func testOnlyLocalAddressesInTheBlockGetMacros() {
        func insert(_ address: String) -> String? { PortMacros.insert(into: address, base: 7200) }
        XCTAssertEqual(insert("http://localhost:7200/a?b=1#c"), "http://localhost:{{DS_PORT_BASE}}/a?b=1#c")
        XCTAssertEqual(insert("https://app.localhost:7209/"), "https://app.localhost:{{DS_PORT_9}}/")
        XCTAssertEqual(insert("http://127.0.0.1:7201"), "http://127.0.0.1:{{DS_PORT_1}}")
        XCTAssertEqual(insert("http://[::1]:7202/"), "http://[::1]:{{DS_PORT_2}}/")
        XCTAssertNil(insert("http://localhost:7210/"))
        XCTAssertNil(insert("http://localhost:7199/"))
        XCTAssertNil(insert("http://localhost/"))
        XCTAssertNil(insert("http://example.com:7200/"))
    }

    func testNamesAreWholeWords() {
        XCTAssertTrue(PortMacros.isUsed(in: "serve --port $DS_PORT_BASE"))
        XCTAssertTrue(PortMacros.isUsed(in: "http://localhost:{{DS_PORT_9}}/"))
        XCTAssertFalse(PortMacros.isUsed(in: "serve --port $DS_PORT_10"))
        XCTAssertFalse(PortMacros.isUsed(in: "serve --port $MY_DS_PORT_BASE"))
    }

    func testExpandsAndSavesBack() throws {
        let file = try tab(project)
        XCTAssertEqual(file.tabNode.ownPorts, true)
        let open = file.usingPorts(7200).withClaims(TabClaims(portBase: 7200))
        XCTAssertEqual(url(open), "http://localhost:7200/a?b=1")
        XCTAssertEqual(open.allSurfaces[1].browser?.currentUrl?.absoluteString, "http://127.0.0.1:7201/")
        XCTAssertEqual(url(open, 2), "http://localhost:5173/")
        XCTAssertEqual(open.allSurfaces[3].terminal?.command, "serve --port $DS_PORT_BASE")

        let saved = open.withPortMacros()
        XCTAssertNil(saved.tabNode.portBase)
        XCTAssertEqual(saved.tabNode.ownPorts, true)
        XCTAssertEqual(url(saved), "http://localhost:{{DS_PORT_BASE}}/a?b=1")
        XCTAssertEqual(saved.allSurfaces[1].browser?.rawCurrentURLString, "http://127.0.0.1:{{DS_PORT_1}}/")
        XCTAssertEqual(url(saved, 2), "http://localhost:5173/")
    }

    func testMovesToOtherPorts() throws {
        let open = try tab(project).usingPorts(7200).withClaims(TabClaims(portBase: 7200))
        let moved = open.usingPorts(7210)
        XCTAssertEqual(url(moved), "http://localhost:7210/a?b=1")
        XCTAssertEqual(moved.allSurfaces[1].browser?.currentUrl?.absoluteString, "http://127.0.0.1:7211/")
    }

    func testKeepsPortsOfTheTabItUpdates() throws {
        let settled = try tab(project).settlingClaims(current: TabClaims(portBase: 7300))
        XCTAssertEqual(settled.tabNode.portBase, 7300)
        XCTAssertNil(settled.tabNode.ownPorts)
        XCTAssertEqual(url(settled), "http://localhost:7300/a?b=1")
    }

    func testPaneOfATabWithPortsSavesMacros() throws {
        let pane = try tab(#"{"type": "surface", "initialUrl": "http://localhost:7203/"}"#)
        XCTAssertEqual(url(pane.withPortMacros(enclosing: 7200)), "http://localhost:{{DS_PORT_3}}/")
        XCTAssertEqual(url(pane.withPortMacros()), "http://localhost:7203/")
    }

    func testOuterTabDoesNotClaimItsTabsPorts() throws {
        let inner = #"{"type": "surface", "ownPorts": true, "initialUrl": "http://localhost:{{DS_PORT_BASE}}/"}"#
        let outer = try tab(#"{"type": "group", "children": [\#(inner), \#(inner)]}"#)
        XCTAssertNil(outer.tabNode.ownPorts)
        XCTAssertEqual(outer.children.map(\.tabNode.ownPorts), [true, true])
    }

    func testLayoutWithoutPortsIsUntouched() throws {
        let plain = try tab(#"{"type": "surface", "initialUrl": "http://localhost:5173/"}"#)
        XCTAssertEqual(plain.settlingClaims(), plain)
    }
}
