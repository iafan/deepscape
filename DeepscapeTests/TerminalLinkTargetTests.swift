//
//  TerminalLinkTargetTests.swift
//  DeepscapeTests
//

import XCTest
@testable import Deepscape

final class TerminalLinkTargetTests: XCTestCase {

    // MARK: - Line suffixes

    func testDropsLine() {
        XCTAssertEqual(TerminalContainer.droppingLineSuffix("~/.claude/settings.json:12"),
                       "~/.claude/settings.json")
    }

    func testDropsLineAndColumn() {
        XCTAssertEqual(TerminalContainer.droppingLineSuffix("Sources/main.swift:12:5"),
                       "Sources/main.swift")
    }

    func testKeepsPathWithoutSuffix() {
        XCTAssertEqual(TerminalContainer.droppingLineSuffix("/tmp/notes.txt"), "/tmp/notes.txt")
    }

    /// Only digits after the colon count as a line, so a colon inside a name is kept.
    func testKeepsNonNumericSuffix() {
        XCTAssertEqual(TerminalContainer.droppingLineSuffix("logs/run:latest"), "logs/run:latest")
    }

    // MARK: - Resolving files

    func testExistingFileWithLineSuffixResolves() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("main.swift")
        try Data().write(to: file)

        let stripped = TerminalContainer.droppingLineSuffix("main.swift:12:5")
        let resolved = TerminalContainer.existingFile(stripped, relativeTo: dir.path)
        XCTAssertEqual(resolved?.standardizedFileURL.path, file.standardizedFileURL.path)
    }

    func testMissingFileDoesNotResolve() {
        XCTAssertNil(TerminalContainer.existingFile("no-such-file-\(UUID().uuidString)",
                                                    relativeTo: NSTemporaryDirectory()))
    }
}
