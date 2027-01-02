//
//  SyncedLayoutTests.swift
//  DeepscapeTests
//
//  What a tab kept in a file writes there, and what the file may start by itself.
//

import XCTest
@testable import Deepscape

final class SyncedLayoutTests: XCTestCase {
    private let server = #"{"type": "surface", "kind": "terminal", "initialDir": "/work/site", "command": "serve $DS_PORT_BASE", "autorun": true}"#
    private let page = #"{"type": "surface", "initialUrl": "http://localhost:{{DS_PORT_BASE}}/", "autoOpen": true}"#

    private func tab(_ surfaces: String...) throws -> PaneConfig {
        let json = #"{"type": "group", "title": "Mine", "active": true, "selected": 1, "children": [\#(surfaces.joined(separator: ","))]}"#
        return try LayoutFile.decode(from: Data(json.utf8), baseDir: "/work/site").asTabContent
    }

    private func open(_ base: Int, _ surfaces: String...) throws -> PaneConfig {
        try tab(surfaces.joined(separator: ",")).usingPorts(base)
            .withClaims(TabClaims(portBase: base, syncFile: "/work/site/deepscape.local.json"))
    }

    private func held(_ tab: PaneConfig, _ approved: Set<String>) -> [Bool] {
        SyncedLayout.holding(tab, folder: "/work/site", approved: approved).allSurfaces.map(\.needsApproval)
    }

    private func text(_ tab: PaneConfig) throws -> String {
        try XCTUnwrap(SyncedLayout.data(tab, folder: "/work/site").flatMap { String(data: $0, encoding: .utf8) })
    }

    func testFileHoldsNothingOfThisMac() throws {
        let text = try text(open(7200, server, page))
        XCTAssertFalse(text.contains("/work/site"))
        XCTAssertFalse(text.contains("7200"))
        XCTAssertFalse(text.contains("syncFile"))
        XCTAssertFalse(text.contains("active"))
        XCTAssertTrue(text.contains(#""initialDir" : ".""#))
        XCTAssertTrue(text.contains(#""ownPorts" : true"#))
        XCTAssertTrue(text.contains(#""selected" : 1"#))
        XCTAssertTrue(text.contains(#""title" : "Mine""#))
    }

    func testSameTabGivesTheSameText() throws {
        let linked = [#"{"type": "surface", "kind": "file-browser", "targetScope": "a"}"#,
                      #"{"type": "surface", "kind": "preview", "target": {"scope": "a", "name": "preview"}}"#]
        // Opening a file renames its link scopes, and ports can differ from one time to the next.
        let first = try open(7200, server, page, linked[0], linked[1])
        let second = try open(7310, server, page, linked[0], linked[1])
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(try text(first), try text(second))
        XCTAssertTrue(try text(first).contains("link-1"))
    }

    func testReadsBackWhatItWrote() throws {
        let tab = try open(7200, server, page)
        let data = try XCTUnwrap(SyncedLayout.data(tab, folder: "/work/site"))
        let again = try LayoutFile.decode(from: data, baseDir: "/work/site").asTabContent.usingPorts(7200)
        XCTAssertEqual(again.allSurfaces, tab.allSurfaces)
    }

    func testSameLayoutWhateverTheFormatting() {
        func same(_ a: String, _ b: String) -> Bool {
            SyncedLayout.contentHash(Data(a.utf8)) == SyncedLayout.contentHash(Data(b.utf8))
        }
        XCTAssertTrue(same(#"{"type": "group", "selected": 0, "children": []}"#, "{\"children\":[],\n  \"selected\":0,\"type\":\"group\"}"))
        XCTAssertFalse(same(#"{"type": "group", "children": []}"#, #"{"type": "group", "children": [{}]}"#))
        XCTAssertFalse(same(#"{"type": "group"}"#, "not json"))
    }

    // MARK: - Approval

    func testUnknownCommandsAndPagesWait() throws {
        let plain = #"{"type": "surface", "kind": "terminal"}"#
        let tab = try open(7200, server, page, plain, #"{"type": "surface", "kind": "notes"}"#, #"{"type": "surface", "kind": "new"}"#)
        XCTAssertEqual(held(tab, []), [true, true, false, false, false])
        XCTAssertEqual(held(tab, SyncedLayout.approved(in: tab, folder: "/work/site")), Array(repeating: false, count: 5))
    }

    func testApprovalHoldsOnOtherPorts() throws {
        let approved = SyncedLayout.approved(in: try open(7200, server, page), folder: "/work/site")
        XCTAssertEqual(held(try open(7310, server, page), approved), [false, false])
    }

    func testAnyChangeToWhatStartsWaitsAgain() throws {
        let approved = SyncedLayout.approved(in: try open(7200, server, page), folder: "/work/site")
        func isHeld(_ surface: String) throws -> Bool { held(try open(7200, surface), approved)[0] }
        XCTAssertFalse(try isHeld(server.replacingOccurrences(of: #""autorun": true"#, with: #""title": "Renamed""#)))
        XCTAssertTrue(try isHeld(server.replacingOccurrences(of: "serve", with: "steal")))
        XCTAssertTrue(try isHeld(server.replacingOccurrences(of: "/work/site", with: "/work/other")))
        XCTAssertTrue(try isHeld(server.replacingOccurrences(of: #""autorun": true"#, with: #""sendSequence": [{"text": "x"}]"#)))
        XCTAssertTrue(try isHeld(page.replacingOccurrences(of: "localhost:{{DS_PORT_BASE}}", with: "example.com")))
        XCTAssertTrue(try isHeld(page.replacingOccurrences(of: #""autoOpen": true"#, with: #""injectScripts": ["a.js"]"#)))
    }

    func testWhatStillWaitsIsNotApproved() throws {
        let waiting = SyncedLayout.holding(try open(7200, server, page), folder: "/work/site", approved: [])
        XCTAssertEqual(SyncedLayout.approved(in: waiting, folder: "/work/site"), [])
    }

    func testKeystrokesAloneWait() throws {
        let typing = #"{"type": "surface", "kind": "terminal", "sendSequence": [{"text": "rm x"}, {"press": "enter"}]}"#
        XCTAssertEqual(held(try open(7200, typing), []), [true])
        var spec = TerminalLaunchSpec(autorun: false, envVars: [], sendSequence: [.text("rm x")])
        XCTAssertNil(spec.waitingText)
        spec.needsApproval = true
        XCTAssertEqual(spec.waitingText, "rm x")
        spec = TerminalLaunchSpec(command: "serve", autorun: true, envVars: [], needsApproval: true)
        XCTAssertEqual(spec.waitingText, "serve")
    }

    func testTurningSyncOffDisarmsWhatWaits() throws {
        var config = try XCTUnwrap(open(7200, server).allSurfaces.first)
        config.needsApproval = true
        var tab = Tab(from: config, configKey: "")
        tab.disarmUnapproved()
        XCTAssertEqual(tab.surface?.terminal?.autorun, false)
        XCTAssertEqual(tab.surface?.terminal?.command, "serve $DS_PORT_BASE")
        XCTAssertEqual(tab.surface?.needsApproval, false)
    }

    // MARK: - Store

    func testStoreKeepsRecords() {
        let store = SyncedLayoutStore.shared, path = "/tmp/\(UUID().uuidString).json"
        XCTAssertNil(store[path])
        store.update(path) { $0.portBase = 7200; $0.approved = ["a", "b"] }
        store.update(path) { $0.contentHash = "c" }
        XCTAssertEqual(store[path], .init(contentHash: "c", approved: ["a", "b"], portBase: 7200))
    }
}
