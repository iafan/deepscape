//
//  TerminalClipboardConfirmation.swift
//  Deepscape
//
//  A clipboard request libghostty wants confirmed — an unsafe paste
//  (`clipboard-paste-protection`) or a program reading, writing or listing the clipboard
//  (`clipboard-read` / `clipboard-write` set to "ask") — copied out of the confirm callback,
//  plus the wording the prompt shows for it. `TerminalContainer.confirmClipboardRequest`
//  presents it and answers libghostty.
//

import Foundation
import GhosttyKit

struct TerminalClipboardConfirmation {
    let request: ghostty_clipboard_request_e
    /// The would-be completion: what a paste inserts, or what a program would receive.
    let contents: [(mime: String, data: Data)]
    /// Every MIME type on the clipboard, delivered with the completion of a listing request.
    let available: [String]
    /// The requesting program's self-reported name (Kitty clipboard protocol only).
    let name: String?

    /// Copy the callback's payload, which libghostty only lends for the duration of the call,
    /// so the request can be answered after the prompt is dismissed.
    init(_ confirm: ghostty_clipboard_confirm_s, request: ghostty_clipboard_request_e) {
        self.request = request
        var contents: [(mime: String, data: Data)] = []
        for i in 0..<confirm.contents_len {
            guard let item = confirm.contents?[i] else { continue }
            let mime = item.mime.map { String(cString: $0) } ?? "text/plain"
            let data = item.data.map { Data(bytes: $0, count: item.len) } ?? Data()
            contents.append((mime, data))
        }
        self.contents = contents
        self.available = (0..<confirm.available_len).compactMap { i in
            confirm.available?[i].map { String(cString: $0) }
        }
        self.name = confirm.name.map { String(cString: $0) }
    }

    // MARK: - Prompt wording

    private var isPaste: Bool { request == GHOSTTY_CLIPBOARD_REQUEST_PASTE }
    private var isWrite: Bool {
        request == GHOSTTY_CLIPBOARD_REQUEST_OSC_52_WRITE
            || request == GHOSTTY_CLIPBOARD_REQUEST_KITTY_WRITE
    }
    private var isList: Bool { request == GHOSTTY_CLIPBOARD_REQUEST_LIST }

    /// Who is asking: the program's own name when it gave one.
    private var requester: String {
        if let name, !name.isEmpty { return "\"\(name)\"" }
        return "A program running in this terminal"
    }

    var title: String {
        if isPaste { return "Paste potentially unsafe text?" }
        if isWrite { return "Allow a program to change the clipboard?" }
        if isList { return "Allow a program to see what's on the clipboard?" }
        return "Allow a program to read the clipboard?"
    }

    var message: String {
        if isPaste {
            return "The text contains line breaks or control characters, so pasting it may run "
                + "commands immediately."
        }
        if isWrite { return "\(requester) wants to replace your clipboard contents with:" }
        if isList {
            return "\(requester) wants to know which kinds of content are on your clipboard."
        }
        return "\(requester) wants to read your clipboard contents. It can send them anywhere, "
            + "including to a remote host over SSH."
    }

    var confirmTitle: String { isPaste ? "Paste" : "Allow" }
    var cancelTitle: String { isPaste ? "Cancel" : "Deny" }

    /// Longest stretch of text shown before it's cut off, so a huge paste doesn't stretch the
    /// prompt off screen.
    private static let previewLimit = 1000

    /// The contents at stake, as the prompt's monospaced detail block.
    var detail: String? {
        if isList { return available.isEmpty ? nil : available.joined(separator: "\n") }
        guard let first = contents.first else { return nil }
        guard first.mime.hasPrefix("text/"), let text = String(data: first.data, encoding: .utf8)
        else { return "\(first.mime), \(first.data.count) bytes" }
        let visible = Self.revealingControlCharacters(text)
        return visible.count > Self.previewLimit
            ? String(visible.prefix(Self.previewLimit)) + "…"
            : visible
    }

    /// Show control characters in caret notation (ESC as `^[`) — the hidden escape sequences
    /// are what makes a paste unsafe, so the prompt mustn't swallow them. Line breaks and tabs
    /// stay as they are.
    private static func revealingControlCharacters(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x0A, 0x09:
                out.append(scalar)
            case 0x00..<0x20:
                out.append("^")
                out.append(Unicode.Scalar(scalar.value + 0x40)!)
            case 0x7F:
                out.append(contentsOf: "^?".unicodeScalars)
            default:
                out.append(scalar)
            }
        }
        return String(out)
    }

    // MARK: - Answering libghostty

    /// Approve the request, completing it with the copied contents.
    func complete(surface: ghostty_surface_t, state: UnsafeMutableRawPointer) {
        GhosttyClipboard.complete(surface: surface, state: state, contents: contents,
                                  available: available, confirmed: true)
    }
}
