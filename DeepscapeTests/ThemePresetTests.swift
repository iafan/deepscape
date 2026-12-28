//
//  ThemePresetTests.swift
//  DeepscapeTests
//

import XCTest
@testable import Deepscape

final class ThemePresetTests: XCTestCase {

    private let rules = ThemePresetRules(
        light: ["bg": "#ffffff", "fg": "#111111"],
        dark: ["bg": "#000000", "fg": "#eeeeee"],
        typography: ["fontMono": "Menlo", "headingWeight": "400", "headingSize": 2.5, "headingMarginTop": 1],
        choices: ["headingWeight": ["400", "700"]])

    private func read(_ json: String, _ kind: ThemePresetKind = .colors) throws -> ThemePresetFile.Contents {
        try ThemePresetFile.read(Data(json.utf8), kind: kind, rules: rules)
    }

    /// A missing color comes from the Default theme that suits the file's own background.
    func testMissingColorsFollowBackgroundBrightness() throws {
        XCTAssertEqual(try read(##"{"colors":{"bg":"#dddddd"}}"##).values["fg"] as? String, "#111111")
        XCTAssertEqual(try read(##"{"colors":{"bg":"#222222"}}"##).values["fg"] as? String, "#eeeeee")
    }

    func testInvalidValueIsReportedAndReplaced() throws {
        let contents = try read(##"{"colors":{"bg":"#FFFFFF","fg":"red"}}"##)
        XCTAssertEqual(contents.values["bg"] as? String, "#ffffff")
        XCTAssertEqual(contents.values["fg"] as? String, "#111111")
        XCTAssertEqual(contents.problems.count, 1)
    }

    func testUnreadableFilesThrow() {
        XCTAssertThrowsError(try read("{ nope"))
        XCTAssertThrowsError(try read("[]"))
        XCTAssertThrowsError(try read(##"{"name":"No colors"}"##))
    }

    func testMetaKeepsOnlyShownTextFields() throws {
        let contents = try read(##"{"colors":{},"meta":{"author":"Jane","url":5,"license":"","extra":"x"}}"##)
        XCTAssertEqual(contents.meta, ["author": "Jane"])
    }

    /// A font stack is written into stylesheets and Ghostty's config, so it mustn't be able to end
    /// the declaration or the line it's in.
    func testFontStacks() {
        for stack in ["Charter, serif", "'SF Pro Text', system-ui", "\"A B\""] {
            XCTAssertNotNil(rules.normalized(stack, key: "fontMono", kind: .typography), stack)
        }
        for stack in ["a; } body {}", "a\ncommand = b", "url(a)", "'a", "", ",a"] {
            XCTAssertNil(rules.normalized(stack, key: "fontMono", kind: .typography), stack)
        }
    }

    func testNumbersAndChoices() {
        let normalized = { self.rules.normalized($0, key: $1, kind: .typography) }
        XCTAssertEqual(normalized(700, "headingWeight") as? String, "700")
        XCTAssertNil(normalized("950", "headingWeight"))
        XCTAssertNil(normalized(0, "headingSize"))
        XCTAssertNil(normalized(true, "headingSize"))
        XCTAssertNotNil(normalized(0, "headingMarginTop"))
    }

    func testFileNames() {
        XCTAssertEqual(ThemePresetStore.fileName(for: "Derived / One"), "derived-one")
        XCTAssertEqual(ThemePresetStore.fileName(for: "builtin:default"), "builtin-default")
        XCTAssertEqual(ThemePresetStore.fileName(for: "../.."), "")
    }

    // MARK: - Ghostty

    private func convert(_ text: String) -> [String: Any]? {
        GhosttyTheme.colors(from: text) { _ in ["terminalAnsi1": "#ff0000"] }
    }

    func testGhosttyThemeCopiesItsOwnColors() throws {
        let colors = try XCTUnwrap(convert("""
            # comment
            background = 1e1e2e
            foreground = #cdd6f4
            cursor-color = #f5e0dc
            palette = 2=#a6e3a1
            """))
        XCTAssertEqual(colors["bg"] as? String, "#1e1e2e")
        XCTAssertEqual(colors["terminalCursor"] as? String, "#f5e0dc")
        XCTAssertEqual(colors["terminalAnsi2"] as? String, "#a6e3a1")
        XCTAssertEqual(colors["terminalAnsi1"] as? String, "#ff0000", "left out, so from the fallback")
        XCTAssertEqual(colors["terminalAnsi3"] as? String, "#cdd6f4", "no fallback either")
        XCTAssertEqual(colors.count, 52)
    }

    func testGhosttyThemeNeedsBackgroundAndForeground() {
        XCTAssertNil(convert("background = #000000"))
    }

    func testFaintColorsAreMadeReadable() throws {
        let colors = try XCTUnwrap(convert("background = #000000\nforeground = #ffffff\npalette = 8=#050505"))
        let rgb = { (key: String) in ThemeRGB(hex: colors[key] as! String)! }
        XCTAssertGreaterThanOrEqual(rgb("syntaxComment").contrast(with: rgb("codeBg")), 2.9)
    }
}
