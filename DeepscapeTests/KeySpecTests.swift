//
//  KeySpecTests.swift
//  DeepscapeTests
//

import XCTest
@testable import Deepscape

final class KeySpecTests: XCTestCase {

    // MARK: - Simple key names

    func testEnter() {
        let spec = KeySpec.parse("enter")
        XCTAssertNotNil(spec)
        XCTAssertEqual(spec?.keycode, 36)
        XCTAssertTrue(spec?.modifiers.isEmpty ?? false)
    }

    func testTab() {
        let spec = KeySpec.parse("tab")
        XCTAssertEqual(spec?.keycode, 48)
    }

    func testSpace() {
        let spec = KeySpec.parse("space")
        XCTAssertEqual(spec?.keycode, 49)
    }

    func testEscape() {
        let spec = KeySpec.parse("escape")
        XCTAssertEqual(spec?.keycode, 53)
    }

    func testBackspace() {
        let spec = KeySpec.parse("backspace")
        XCTAssertEqual(spec?.keycode, 51)
    }

    func testArrowKeys() {
        XCTAssertEqual(KeySpec.parse("up")?.keycode, 126)
        XCTAssertEqual(KeySpec.parse("down")?.keycode, 125)
        XCTAssertEqual(KeySpec.parse("left")?.keycode, 123)
        XCTAssertEqual(KeySpec.parse("right")?.keycode, 124)
    }

    // MARK: - Modifier combos

    func testCtrlC() {
        let spec = KeySpec.parse("ctrl+c")
        XCTAssertNotNil(spec)
        XCTAssertEqual(spec?.keycode, 8)
        XCTAssertEqual(spec?.modifiers, [.ctrl])
    }

    func testCtrlShiftA() {
        let spec = KeySpec.parse("ctrl+shift+a")
        XCTAssertNotNil(spec)
        XCTAssertEqual(spec?.keycode, 0)
        XCTAssertEqual(spec?.modifiers, [.ctrl, .shift])
    }

    func testShiftTab() {
        let spec = KeySpec.parse("shift+tab")
        XCTAssertEqual(spec?.keycode, 48)
        XCTAssertEqual(spec?.modifiers, [.shift])
    }

    // MARK: - Modifier aliases

    func testOptIsAlt() {
        let spec = KeySpec.parse("opt+c")
        XCTAssertEqual(spec?.modifiers, [.alt])
    }

    func testSuperIsCmd() {
        let spec = KeySpec.parse("super+a")
        XCTAssertEqual(spec?.modifiers, [.cmd])
    }

    func testCmdAlias() {
        let spec = KeySpec.parse("cmd+q")
        XCTAssertEqual(spec?.modifiers, [.cmd])
    }

    // MARK: - Key name aliases

    func testReturnIsEnter() {
        let ret = KeySpec.parse("return")
        let enter = KeySpec.parse("enter")
        XCTAssertEqual(ret?.keycode, enter?.keycode)
    }

    func testEscIsEscape() {
        let esc = KeySpec.parse("esc")
        let escape = KeySpec.parse("escape")
        XCTAssertEqual(esc?.keycode, escape?.keycode)
    }

    func testDeleteIsBackspace() {
        let del = KeySpec.parse("delete")
        let bs = KeySpec.parse("backspace")
        XCTAssertEqual(del?.keycode, bs?.keycode)
    }

    // MARK: - Raw keycode

    func testRawKeycodeDecoding() throws {
        let json = Data("36".utf8)
        let spec = try JSONDecoder().decode(KeySpec.self, from: json)
        XCTAssertEqual(spec.keycode, 36)
        XCTAssertTrue(spec.modifiers.isEmpty)
    }

    // MARK: - Codable round-trip

    func testStringDecoding() throws {
        let json = Data("\"ctrl+c\"".utf8)
        let spec = try JSONDecoder().decode(KeySpec.self, from: json)
        XCTAssertEqual(spec.keycode, 8)
        XCTAssertEqual(spec.modifiers, [.ctrl])
    }

    // MARK: - All named keys resolve

    func testAllNamedKeysResolve() {
        for (name, _) in KeySpec.keyNameToCode {
            XCTAssertNotNil(KeySpec.parse(name), "Key name '\(name)' should parse successfully")
        }
    }

    // MARK: - Invalid input

    func testInvalidNameReturnsNil() {
        XCTAssertNil(KeySpec.parse("nonexistent"))
    }

    func testInvalidModifierReturnsNil() {
        XCTAssertNil(KeySpec.parse("bogus+enter"))
    }

    func testEmptyStringReturnsNil() {
        XCTAssertNil(KeySpec.parse(""))
    }

    // MARK: - Symbol keys

    func testSymbolKeys() {
        XCTAssertEqual(KeySpec.parse("-")?.keycode, 27)
        XCTAssertEqual(KeySpec.parse("=")?.keycode, 24)
        XCTAssertEqual(KeySpec.parse("[")?.keycode, 33)
        XCTAssertEqual(KeySpec.parse("]")?.keycode, 30)
        XCTAssertEqual(KeySpec.parse("\\")?.keycode, 42)
        XCTAssertEqual(KeySpec.parse(";")?.keycode, 41)
        XCTAssertEqual(KeySpec.parse("'")?.keycode, 39)
        XCTAssertEqual(KeySpec.parse(",")?.keycode, 43)
        XCTAssertEqual(KeySpec.parse(".")?.keycode, 47)
        XCTAssertEqual(KeySpec.parse("/")?.keycode, 44)
        XCTAssertEqual(KeySpec.parse("`")?.keycode, 50)
    }

    func testShiftEquals() {
        let spec = KeySpec.parse("shift+=")
        XCTAssertEqual(spec?.keycode, 24)
        XCTAssertEqual(spec?.modifiers, [.shift])
    }

    // MARK: - Case insensitivity

    func testCaseInsensitive() {
        let spec = KeySpec.parse("CTRL+ENTER")
        XCTAssertNotNil(spec)
        XCTAssertEqual(spec?.keycode, 36)
        XCTAssertEqual(spec?.modifiers, [.ctrl])
    }

    func testSpacesAroundSeparator() {
        let spec = KeySpec.parse("ctrl + a")
        XCTAssertNotNil(spec)
        XCTAssertEqual(spec?.keycode, 0)
        XCTAssertEqual(spec?.modifiers, [.ctrl])
    }

    // MARK: - SendStep decoding

    func testSendStepTextDecoding() throws {
        let json = Data("{\"text\": \"hello\"}".utf8)
        let step = try JSONDecoder().decode(SendStep.self, from: json)
        XCTAssertEqual(step, .text("hello"))
    }

    func testSendStepPressDecoding() throws {
        let json = Data("{\"press\": \"enter\"}".utf8)
        let step = try JSONDecoder().decode(SendStep.self, from: json)
        XCTAssertEqual(step, .press(KeySpec(keycode: 36)))
    }

    func testSendStepPauseDecoding() throws {
        let json = Data("{\"pause\": 200}".utf8)
        let step = try JSONDecoder().decode(SendStep.self, from: json)
        XCTAssertEqual(step, .pause(200))
    }

    func testSendSequenceDecoding() throws {
        let json = Data("""
        [{"pause": 200}, {"text": "echo hello"}, {"press": "enter"}]
        """.utf8)
        let steps = try JSONDecoder().decode([SendStep].self, from: json)
        XCTAssertEqual(steps.count, 3)
        XCTAssertEqual(steps[0], .pause(200))
        XCTAssertEqual(steps[1], .text("echo hello"))
        XCTAssertEqual(steps[2], .press(KeySpec(keycode: 36)))
    }

    func testSendStepPressWithRawKeycode() throws {
        let json = Data("{\"press\": 36}".utf8)
        let step = try JSONDecoder().decode(SendStep.self, from: json)
        XCTAssertEqual(step, .press(KeySpec(keycode: 36)))
    }

    func testSendStepKeydownDecoding() throws {
        let json = Data("{\"keydown\": \"shift\"}".utf8)
        let step = try JSONDecoder().decode(SendStep.self, from: json)
        XCTAssertEqual(step, .keydown(KeySpec(keycode: 56)))
    }

    func testSendStepKeyupDecoding() throws {
        let json = Data("{\"keyup\": \"a\"}".utf8)
        let step = try JSONDecoder().decode(SendStep.self, from: json)
        XCTAssertEqual(step, .keyup(KeySpec(keycode: 0)))
    }
}
