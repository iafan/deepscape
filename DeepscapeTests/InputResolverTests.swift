//
//  InputResolverTests.swift
//  DeepscapeTests
//
//  Unit tests for what pasted text opens, and that typed text is still searched for when it isn't
//  an address.
//

import XCTest
@testable import Deepscape

final class InputResolverTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    private func pasted(_ text: String) -> String? {
        InputResolver.resolvePasted(text)?.absoluteString
    }

    func testPastedAddresses() {
        XCTAssertEqual(pasted("https://example.com/a?b=c#d"), "https://example.com/a?b=c#d")
        XCTAssertEqual(pasted(" \n\thttps://example.com/a \r\n"), "https://example.com/a")
        XCTAssertEqual(pasted("example.com/a"), "https://example.com/a")
        XCTAssertEqual(pasted("localhost:3000"), "http://localhost:3000/")
        XCTAssertEqual(pasted("file:///tmp/page.html\n"), "file:///tmp/page.html")
    }

    func testPastedPathHasToBeAnExistingFile() throws {
        let file = folder.appendingPathComponent("a file #1.html")
        try Data().write(to: file)
        XCTAssertEqual(InputResolver.resolvePasted("  \(file.path)\n")?.lastPathComponent, "a file #1.html")
        XCTAssertNil(pasted(file.path + ".missing"))
        XCTAssertNil(pasted(folder.path))
        XCTAssertNil(pasted("~/no-such-file-\(UUID().uuidString).txt"))
        XCTAssertNil(pasted("~"))
    }

    func testPastedLayoutOrProseIsNotAnAddress() {
        XCTAssertNil(pasted(#"{"type":"surface","initialUrl":"https://example.com/"}"#))
        XCTAssertNil(pasted("{\n  \"initialUrl\": \"https://example.com/\"\n}"))
        XCTAssertNil(pasted("see https://example.com"))
        XCTAssertNil(pasted("https://example.com\nhttps://example.org"))
        XCTAssertNil(pasted("hello"))
        XCTAssertNil(pasted("  \n"))
    }

    func testPastedSearchTextIsOneShortLine() {
        XCTAssertEqual(InputResolver.searchText(fromPasted: "\n  hello world \r\n"), "hello world")
        XCTAssertNil(InputResolver.searchText(fromPasted: "hello\nworld"))
        XCTAssertNil(InputResolver.searchText(fromPasted: " \n"))
        XCTAssertNotNil(InputResolver.searchText(fromPasted: String(repeating: "a", count: 199)))
        XCTAssertNil(InputResolver.searchText(fromPasted: String(repeating: "a", count: 200)))
    }

    func testTypedTextThatIsNoAddressIsSearched() {
        XCTAssertEqual(InputResolver.resolve("hello world")?.defaultTitle, "Search: hello world")
        XCTAssertEqual(InputResolver.resolve("example.com")?.url.absoluteString, "https://example.com/")
        XCTAssertNil(InputResolver.resolve("  "))
    }
}
