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
        return ReusableLayout(try open(json), folder: "/work/site") { $0 == "preview" ? ["root", "file"] : [] }
    }

    private func command(_ layout: ReusableLayout) -> String? {
        layout.layout.allSurfaces.lazy.compactMap { $0.terminal?.command }.first
    }

    private func suggested(_ surfaces: String...) throws -> String? {
        ReusableLayout.suggestFolder(try open(surfaces.joined(separator: ","))) { _ in [] }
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
        XCTAssertEqual(RelativePath.of("/work/site", in: "/work/site/"), ".")
        XCTAssertEqual(RelativePath.of("/work/site/a/b", in: "/work/site"), "a/b")
        XCTAssertNil(RelativePath.of("/work/site-2/a", in: "/work/site"))
        XCTAssertNil(RelativePath.of("/work", in: "/work/site"))
        XCTAssertNil(RelativePath.of("/work", in: ""))
    }

    func testMovesToAnotherProject() throws {
        let layout = try reusable(
            #"{"type": "surface", "kind": "preview", "args": {"root": "/work/site", "file": "/work/site/docs/README.md", "watch": "*.js"}}"#,
            server("claude"), page("file:///work/site/my%20page.html?theme=dark"), page("file:///other/a.html"),
            page("https://example.com/"), #"{"type": "surface", "kind": "terminal", "currentDir": "/work/site/src"}"#
        ).layout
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
        XCTAssertEqual(try suggested(server("a"), page("file:///work/site/docs/a.html")), "/work/site")
        XCTAssertEqual(try suggested(page("file:///work/site/web/a.html"), page("file:///work/site/api/b.html")), "/work/site")
        XCTAssertEqual(try suggested(page("file:///etc/hosts"), server("a")), "/work/site")
        XCTAssertNil(try suggested(page("https://example.com/")))
    }

    func testDoesNotSuggestFoldersOfAllKindsOfThings() throws {
        let documents = NSHomeDirectory() + "/Documents"
        XCTAssertNil(try suggested(page("file://\(documents)/a.html")))
        XCTAssertEqual(try suggested(page("file://\(documents)/site/a.html"), page("file://\(documents)/b.html")), documents + "/site")
    }

    func testSuggestsAFolderSpelledTwoWays() throws {
        let terminal = #"{"type": "surface", "kind": "terminal", "initialDir": "/tmp/site"}"#
        XCTAssertEqual(try suggested(terminal, page("file:///private/tmp/site/docs/a.html")), "/tmp/site")
    }

    // MARK: - Outline

    /// The outline as indented text, each value as it's shown.
    private func lines(_ layout: ReusableLayout) -> [String] {
        func lines(_ node: OutlineNode, _ depth: Int) -> [String] {
            let value: String? = switch node.value {
            case .readOnly(let text): "'\(text)'"
            case .text(let text, let prefix, _, _): (prefix ?? "") + text
            case .toggle(let isOn, _): isOn ? "on" : "off"
            case .choice(let value, _, _): value
            case nil: node.detail.map { "(\($0))" }
            }
            return [String(repeating: "  ", count: depth) + node.label + (value.map { ": " + $0 } ?? "")]
                + node.children.flatMap { lines($0, depth + 1) }
        }
        let root = AppProperty(key: "root", label: "Folder", type: .folder)
        let hidden = AppProperty(key: "hidden", label: "Hidden", type: .bool)
        return layout.outline(properties: { $0 == "preview" ? [root, hidden] : [] }, apply: { _, _ in })
            .flatMap { lines($0, 0) }
    }

    func testOutlinesEveryTabAsSaved() throws {
        let layout = try reusable(
            #"{"type": "surface", "kind": "preview", "args": {"root": "/work/site", "file": "/work/site/a.md", "watch": ""}}"#,
            #"{"type": "surface", "kind": "terminal", "title": "Server", "initialDir": "/work/site/web", "command": "dev --port 4001", "autorun": true}"#,
            page("http://localhost:4001/"), page("file:///work/site/docs/a.html"), page("file:///other/a.html"),
            #"{"type": "surface", "kind": "terminal", "sendSequence": [{"text": "ls"}, {"pause": 100}, {"press": "ctrl+c"}]}"#,
            #"{"type": "surface", "kind": "new"}"#)
        XCTAssertEqual(lines(layout), [
            "Group: (7 tabs)",
            "  preview", "    Title: ", "    Folder: <root>/", "    Hidden: off", "    file: a.md",
            "  Server: (Terminal)", "    Title: Server", "    Directory: <root>/web", "    Command: dev --port $DS_PORT_BASE", "    Auto-run: on",
            "  Browser", "    Title: ", "    URL: http://localhost:{{DS_PORT_BASE}}/", "    Auto-open: off",
            "  Browser", "    Title: ", "    URL: <root>/docs/a.html", "    Auto-open: off",
            "  Browser", "    Title: ", "    URL: file:///other/a.html", "    Auto-open: off",
            "  Terminal", "    Title: ", "    Directory: <root>/", "    Command: ", "    Auto-run: off", "    Types: 'ls [ctrl+c]'",
            "  New Tab", "    Title: ",
        ])
    }

    func testEditsReachTheLayout() throws {
        var layout = try reusable(page("https://example.com/"), server("one"), #"{"type": "surface", "kind": "preview", "args": {"root": "/work/site"}}"#)
        layout.apply(.title("Docs"), at: [0])
        layout.apply(.address("docs/my page.html?a=1"), at: [0])
        layout.apply(.autoOpen(true), at: [0])
        layout.apply(.directory(""), at: [1])
        layout.apply(.command("  two "), at: [1])
        layout.apply(.autorun(true), at: [1])
        layout.apply(.arg(key: "hidden", value: "true"), at: [2])
        let surfaces = layout.layout.allSurfaces
        XCTAssertEqual(surfaces[0].title, "Docs")
        XCTAssertEqual(surfaces[0].browser?.initialUrl?.relativeString, "docs/my%20page.html?a=1")
        XCTAssertEqual(surfaces[0].browser?.autoOpen, true)
        XCTAssertEqual(surfaces[1].terminal?.initialDir, ".")
        XCTAssertEqual(surfaces[1].terminal?.command, "two")
        XCTAssertEqual(surfaces[1].terminal?.autorun, true)
        XCTAssertEqual(surfaces[2].args, ["root": ".", "hidden": "true"])
        layout.apply(.command(""), at: [1])
        XCTAssertNil(layout.layout.allSurfaces[1].terminal?.command)
        XCTAssertNil(layout.layout.allSurfaces[1].terminal?.autorun)
    }

    func testTypedAddresses() throws {
        var layout = try reusable(page("https://example.com/"))
        func saved(_ text: String) -> String? {
            layout.apply(.address(text), at: [0])
            let browser = layout.layout.allSurfaces[0].browser
            return browser?.rawURLString ?? browser?.initialUrl?.relativeString
        }
        XCTAssertEqual(saved("localhost:3000"), "http://localhost:3000/")
        XCTAssertEqual(saved("https://a.b/c"), "https://a.b/c")
        XCTAssertEqual(saved("index.html"), "index.html")
        XCTAssertNil(saved("  "))
        _ = saved("http://[")
    }

    func testChangingTheFolderKeepsPlaces() throws {
        var layout = try reusable(server("a"), page("file:///work/site/docs/a%20b.html?x=1"), page("file:///other/a.html"),
                                  #"{"type": "surface", "kind": "preview", "args": {"root": "/work/site/docs"}}"#)
        let before = lines(layout)
        layout.setFolder("/work")
        XCTAssertEqual(lines(layout).filter { $0.contains("<root>") }.map { $0.trimmingCharacters(in: .whitespaces) },
                       ["Directory: <root>/site", "URL: <root>/site/docs/a%20b.html?x=1", "Folder: <root>/site/docs"])
        layout.setFolder("/else")
        XCTAssertFalse(lines(layout).contains { $0.contains("<root>") })
        layout.setFolder("/work/site")
        XCTAssertEqual(lines(layout), before)
    }

    func testEditsNestedTabs() throws {
        var layout = try reusable(#"{"type": "split", "title": "Files", "orientation": "vertical", "children": [{"type": "group", "children": [\#(server("a"))]}]}"#)
        layout.apply(.title("Shell"), at: [0, 0, 0])
        layout.apply(.title(""), at: [0])
        XCTAssertEqual(layout.layout.allSurfaces[0].title, "Shell")
        XCTAssertNil(layout.layout.children[0].title)
    }

    // MARK: - State

    func testLeavesOutTheMoment() throws {
        let layout = try reusable(
            #"{"type": "surface", "title": "README.md", "autoTitle": true, "kind": "preview"}"#, server("a"),
            #"{"type": "surface", "currentUrl": "https://example.com/inbox"}"#,
            #"{"type": "surface", "currentUrl": "file:///work/site/a.html"}"#,
            #"{"type": "surface", "currentUrl": "http://localhost:5173/a"}"#
        ).layout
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
        ).layout
        XCTAssertEqual(layout.allSurfaces.map { $0.target?.scope }, [nil, "here", nil])
    }

    // MARK: - Ports

    func testPortInACommandGetsAName() throws {
        let layout = try reusable(server("npm run dev -- --port 4001"), page("http://localhost:4001/a"))
        XCTAssertEqual(layout.ports, [.init(number: 4001, isOwn: true)])
        XCTAssertEqual(command(layout), "npm run dev -- --port $DS_PORT_BASE")
        let saved = layout.layout.allSurfaces
        XCTAssertEqual(saved[0].terminal?.command, "npm run dev -- --port $DS_PORT_BASE")
        XCTAssertEqual(saved[1].browser?.rawURLString, "http://localhost:{{DS_PORT_BASE}}/a")
    }

    func testOtherPortsStayUntilAsked() throws {
        var layout = try reusable(server("npm run dev"), page("http://localhost:5173/"))
        XCTAssertEqual(layout.ports, [.init(number: 5173, isOwn: false)])
        XCTAssertEqual(layout.layout.allSurfaces[1].browser?.initialUrl?.absoluteString,
                       "http://localhost:5173/")
        layout.setOwn(true, port: 5173)
        XCTAssertEqual(layout.name(for: 5173), "DS_PORT_BASE")
        layout.apply(.command("npm run dev -- --port $DS_PORT_BASE"), at: [0])
        layout.setOwn(false, port: 5173)
        XCTAssertEqual(command(layout), "npm run dev -- --port 5173")
        layout.apply(.address("http://localhost:8000/"), at: [1])
        layout.refreshPorts()
        XCTAssertEqual(layout.ports.map(\.number), [8000])
    }

    func testSeveralPorts() throws {
        var layout = try reusable(server("run --api 4002 --web=4001 --other 14001"), page("http://localhost:4001/"),
                                  page("http://127.0.0.1:4002/"))
        XCTAssertEqual(command(layout), "run --api $DS_PORT_1 --web=$DS_PORT_BASE --other 14001")
        layout.setOwn(false, port: 4001)
        XCTAssertEqual(command(layout), "run --api $DS_PORT_BASE --web=4001 --other 14001")
        XCTAssertEqual([4001, 4002].map(layout.name), [nil, "DS_PORT_BASE"])
    }
}
