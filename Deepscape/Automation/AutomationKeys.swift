//
//  AutomationKeys.swift
//  Deepscape
//
//  Presses keys in a page for a program, as events handed straight to its web view, so they reach it
//  wherever its tab is and leave the user's keyboard focus alone.
//

import WebKit

enum AutomationKeys {
    struct Press {
        let characters: String
        let keyCode: UInt16
        var modifiers: NSEvent.ModifierFlags = []

        /// Whether it opens the menu of a `<select>` that has focus: space, up and down.
        var opensMenu: Bool { [49, 126, 125].contains(keyCode) }
        /// Whether it only leaves a field: tab and escape.
        var leavesField: Bool { [48, 53].contains(keyCode) }
    }

    // MARK: - Naming keys

    /// The press `name` stands for: a character or a key's name, after any modifiers, as in `enter`
    /// or `cmd+shift+z`. Nil for a name that isn't one.
    static func press(named name: String) -> Press? {
        var parts = name.split(separator: "+", omittingEmptySubsequences: false).map(String.init)
        // The plus key itself, alone or after modifiers.
        if name.hasSuffix("+") { parts = Array(parts.dropLast(2)) + ["+"] }
        guard let key = parts.popLast(), !key.isEmpty else { return nil }
        var modifiers: NSEvent.ModifierFlags = []
        for part in parts {
            guard let modifier = modifier(named: part) else { return nil }
            modifiers.insert(modifier)
        }
        if let (characters, keyCode) = named[key.lowercased()] {
            return Press(characters: characters, keyCode: keyCode, modifiers: modifiers.union(
                (0xF700...0xF8FF).contains(characters.unicodeScalars.first?.value ?? 0) ? .function : []))
        }
        guard key.count == 1, let character = key.first else { return nil }
        var press = press(typing: character)
        press.modifiers.formUnion(modifiers)
        return press
    }

    static func modifier(named name: String) -> NSEvent.ModifierFlags? {
        switch name.lowercased() {
        case "cmd", "command", "meta": return .command
        case "shift": return .shift
        case "alt", "option": return .option
        case "ctrl", "control": return .control
        default: return nil
        }
    }

    /// The press that types `character`. Its text comes from the characters, whatever keyboard layout
    /// is in use; the key code only tells a page which key it was, as on a US keyboard.
    static func press(typing character: Character) -> Press {
        switch character {
        case "\n", "\r", "\r\n": return Press(characters: "\r", keyCode: 36)
        case "\t": return Press(characters: "\t", keyCode: 48)
        default:
            let keyCode = character.lowercased().first.flatMap { usKeyCodes[$0] } ?? 0
            return Press(characters: String(character), keyCode: keyCode,
                         modifiers: character.isUppercase ? .shift : [])
        }
    }

    private static let named: [String: (String, UInt16)] = {
        func function(_ code: Int) -> String { String(UnicodeScalar(UInt32(code)).map(Character.init) ?? " ") }
        var keys: [String: (String, UInt16)] = [
            "enter": ("\r", 36), "return": ("\r", 36), "tab": ("\t", 48), "space": (" ", 49),
            "backspace": ("\u{7f}", 51), "escape": ("\u{1b}", 53), "esc": ("\u{1b}", 53),
            "delete": (function(NSDeleteFunctionKey), 117),
            "home": (function(NSHomeFunctionKey), 115), "end": (function(NSEndFunctionKey), 119),
            "pageup": (function(NSPageUpFunctionKey), 116), "pagedown": (function(NSPageDownFunctionKey), 121),
            "up": (function(NSUpArrowFunctionKey), 126), "down": (function(NSDownArrowFunctionKey), 125),
            "left": (function(NSLeftArrowFunctionKey), 123), "right": (function(NSRightArrowFunctionKey), 124),
        ]
        let functionKeyCodes: [UInt16] = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111]
        for (index, keyCode) in functionKeyCodes.enumerated() {
            keys["f\(index + 1)"] = (function(NSF1FunctionKey + index), keyCode)
        }
        return keys
    }()

    private static let usKeyCodes: [Character: UInt16] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13,
        "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25,
        "7": 26, "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "l": 37, "j": 38,
        "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47, " ": 49, "`": 50,
    ]

    // MARK: - Pressing

    static func send(_ press: Press, to webView: WKWebView) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: press.modifiers,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: webView.window?.windowNumber ?? 0,
                context: nil, characters: press.characters, charactersIgnoringModifiers: press.characters.lowercased(),
                isARepeat: false, keyCode: press.keyCode) else { continue }
            remember(event, webView)
            if type == .keyDown { webView.keyDown(with: event) } else { webView.keyUp(with: event) }
        }
    }

    // MARK: - Keys the page didn't use

    /// The keys pressed lately, kept until they'd have come back.
    private static var pressed: [(event: NSEvent, webView: () -> WKWebView?, at: Date)] = []
    /// Longer than a page takes to answer whether it used a key, unless it hangs.
    private static let memory: TimeInterval = 60

    private static func remember(_ event: NSEvent, _ webView: WKWebView) {
        pressed.removeAll { $0.at.timeIntervalSinceNow < -memory }
        pressed.append((event, { [weak webView] in webView }, Date()))
    }

    /// Whether `event` is a program's key that its page left unused. ⌘A does what the Edit menu
    /// would, in that page; the rest do nothing. The clipboard is the user's, and undo covers
    /// everything in the window, so neither is a program's to reach this way.
    static func takeBack(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown || event.type == .keyUp,
              let index = pressed.firstIndex(where: { $0.event === event }) else { return false }
        let webView = pressed.remove(at: index).webView()
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if event.type == .keyDown, event.charactersIgnoringModifiers == "a", modifiers == .command {
            webView?.selectAll(nil)
        }
        return true
    }
}
