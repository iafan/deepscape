//
//  ReusableLayoutTests.swift
//  DeepscapeTests
//
//  Turning an open tab into a layout for any project.
//

import XCTest
@testable import Deepscape

final class ReusableLayoutTests: XCTestCase {
    /// An open tab as the app serializes it: real paths and addresses.
    private func open(_ surfaces: String...) throws -> PaneConfig {
        let json = #"{"type": "group", "title": "Mine", "selected": 1, "children": [\#(surfaces.joined(separator: ","))]}"#
        return try JSONDecoder().decode(PaneConfig.self, from: Data(json.utf8)).usingPorts(0)
    }

    private func reusable(_ surfaces: String...) throws -> ReusableLayout {
        let json = surfaces.joined(separator: ",")
        return ReusableLayout(try open(json)) { $0 == "preview" ? ["root", "file"] : [] }
    }

    private func server(_ command: String) -> String {
        #"{"type": "surface", "kind": "terminal", "title": "Server", "initialDir": "/work/site", "command": "\#(command)"}"#
    }

    private func page(_ url: String) -> String { #"{"type": "surface", "initialUrl": "\#(url)"}"# }

    private func json(_ layout: PaneConfig) throws -> String {
        try XCTUnwrap(String(data: XCTUnwrap(layout.layoutJSON()), encoding: .utf8))
    }

    // MARK: - Paths

    func testRelativePaths() {
        XCTAssertEqual(ReusableLayout.relative("/work/site", to: "/work/site/"), ".")
        XCTAssertEqual(ReusableLayout.relative("/work/site/a/b", to: "/work/site"), "a/b")
        XCTAssertNil(ReusableLayout.relative("/work/site-2/a", to: "/work/site"))
        XCTAssertNil(ReusableLayout.relative("/work", to: "/work/site"))
        XCTAssertNil(ReusableLayout.relative("/work", to: ""))
    }

    func testMovesToAnotherProject() throws {
        let layout = try reusable(
            #"{"type": "surface", "kind": "preview", "args": {"root": "/work/site", "file": "/work/site/docs/README.md", "watch": "*.js"}}"#,
            server("claude"), page("file:///work/site/my%20page.html?theme=dark"), page("file:///other/a.html"),
            page("https://example.com/"), #"{"type": "surface", "kind": "terminal", "currentDir": "/work/site/src"}"#
        ).layout(folder: "/work/site")
        XCTAssertFalse(try json(layout).contains("/work/site"))

        let opened = try LayoutFile.decode(from: XCTUnwrap(layout.layoutJSON()), baseDir: "/new/app").asTabContent
        let surfaces = opened.allSurfaces
        // The app isn't installed in tests, so its path args aren't resolved on opening.
        XCTAssertEqual(surfaces[0].args, ["root": ".", "file": "docs/README.md", "watch": "*.js"])
        XCTAssertEqual(surfaces[1].terminal?.initialDir, "/new/app")
        XCTAssertEqual(surfaces[1].terminal?.command, "claude")
        XCTAssertEqual(surfaces[2].browser?.initialUrl?.absoluteString, "file:///new/app/my%20page.html?theme=dark")
        XCTAssertEqual(surfaces[3].browser?.initialUrl?.absoluteString, "file:///other/a.html")
        XCTAssertEqual(surfaces[4].browser?.initialUrl?.absoluteString, "https://example.com/")
        XCTAssertEqual(surfaces[5].terminal?.currentDir, "/new/app")
        XCTAssertNil(surfaces[5].terminal?.initialDir)
    }

    func testSuggestsTheFolderHoldingTheMost() throws {
        XCTAssertEqual(try reusable(server("a"), page("file:///work/site/docs/a.html")).suggestedFolder, "/work/site")
        XCTAssertEqual(try reusable(page("file:///work/site/web/a.html"), page("file:///work/site/api/b.html"))
            .suggestedFolder, "/work/site")
        XCTAssertEqual(try reusable(page("file:///etc/hosts"), server("a")).suggestedFolder, "/work/site")
        XCTAssertNil(try reusable(page("https://example.com/")).suggestedFolder)
    }

    func testDoesNotSuggestFoldersOfAllKindsOfThings() throws {
        let documents = NSHomeDirectory() + "/Documents"
        XCTAssertNil(try reusable(page("file://\(documents)/a.html")).suggestedFolder)
        XCTAssertEqual(try reusable(page("file://\(documents)/site/a.html"), page("file://\(documents)/b.html"))
            .suggestedFolder, documents + "/site")
    }

    func testSuggestsAFolderSpelledTwoWays() throws {
        let terminal = #"{"type": "surface", "kind": "terminal", "initialDir": "/tmp/site"}"#
        XCTAssertEqual(try reusable(terminal, page("file:///private/tmp/site/docs/a.html")).suggestedFolder, "/tmp/site")
    }

    func testListsWhatStaysTheSame() throws {
        let layout = try reusable(server("serve /work/site/test"), page("file:///other/a.html"), page("https://example.com/"))
        XCTAssertEqual(layout.fixedPaths(folder: "/work/site"), ["/other/a.html", "serve /work/site/test"])
        XCTAssertEqual(layout.fixedPaths(folder: ""), [])
    }

    // MARK: - State

    func testLeavesOutTheMoment() throws {
        let layout = try reusable(
            #"{"type": "surface", "title": "README.md", "autoTitle": true, "kind": "preview"}"#, server("a"),
            #"{"type": "surface", "currentUrl": "https://example.com/inbox"}"#,
            #"{"type": "surface", "currentUrl": "file:///work/site/a.html"}"#,
            #"{"type": "surface", "currentUrl": "http://localhost:5173/a"}"#
        ).layout(folder: "/work/site")
        guard case .group(let group) = layout else { return XCTFail("expected a group") }
        XCTAssertNil(group.title)
        XCTAssertNil(group.selected)
        XCTAssertNil(group.children[0].title)
        XCTAssertEqual(group.children[1].title, "Server")
        XCTAssertNil(group.children[2].allSurfaces[0].browser?.currentUrl)
        XCTAssertEqual(group.children[3].allSurfaces[0].browser?.currentUrl?.relativeString, "a.html")
        XCTAssertEqual(group.children[4].allSurfaces[0].browser?.currentUrl?.absoluteString, "http://localhost:5173/a")
    }

    func testKeepsLinksOnlyInsideTheTab() throws {
        let layout = try reusable(
            #"{"type": "surface", "kind": "file-browser", "targetScope": "here"}"#,
            #"{"type": "surface", "kind": "preview", "target": {"scope": "here", "name": "preview"}}"#,
            #"{"type": "surface", "kind": "preview", "target": {"scope": "elsewhere", "name": "preview"}}"#
        ).layout(folder: "/work/site")
        XCTAssertEqual(layout.allSurfaces.map { $0.target?.scope }, [nil, "here", nil])
    }

    // MARK: - Ports

    func testPortInACommandGetsAName() throws {
        let layout = try reusable(server("npm run dev -- --port 4001"), page("http://localhost:4001/a"))
        XCTAssertEqual(layout.ports, [.init(number: 4001, isOwn: true)])
        XCTAssertEqual(layout.commands[0].text, "npm run dev -- --port $DS_PORT_BASE")
        XCTAssertTrue(layout.isPassedOn(4001))
        let saved = layout.layout(folder: "/work/site").allSurfaces
        XCTAssertEqual(saved[0].terminal?.command, "npm run dev -- --port $DS_PORT_BASE")
        XCTAssertEqual(saved[1].browser?.rawURLString, "http://localhost:{{DS_PORT_BASE}}/a")
    }

    func testOtherPortsStayUntilAsked() throws {
        var layout = try reusable(server("npm run dev"), page("http://localhost:5173/"))
        XCTAssertEqual(layout.ports, [.init(number: 5173, isOwn: false)])
        XCTAssertEqual(layout.layout(folder: "/work/site").allSurfaces[1].browser?.initialUrl?.absoluteString,
                       "http://localhost:5173/")
        layout.setOwn(true, port: 5173)
        XCTAssertEqual(layout.variable(for: 5173), "$DS_PORT_BASE")
        XCTAssertFalse(layout.isPassedOn(5173))
        layout.commands[0].text += " -- --port $DS_PORT_BASE"
        XCTAssertTrue(layout.isPassedOn(5173))
        layout.setOwn(false, port: 5173)
        XCTAssertEqual(layout.commands[0].text, "npm run dev -- --port 5173")
    }

    func testSeveralPorts() throws {
        var layout = try reusable(server("run --api 4002 --web=4001 --other 14001"), page("http://localhost:4001/"),
                                  page("http://127.0.0.1:4002/"))
        XCTAssertEqual(layout.commands[0].text, "run --api $DS_PORT_1 --web=$DS_PORT_BASE --other 14001")
        layout.setOwn(false, port: 4001)
        XCTAssertEqual(layout.commands[0].text, "run --api $DS_PORT_BASE --web=4001 --other 14001")
    }
}
