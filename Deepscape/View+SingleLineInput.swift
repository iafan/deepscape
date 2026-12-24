//
//  View+SingleLineInput.swift
//  Deepscape
//
//  Keeps a text field's value on one line. A SwiftUI `TextField` accepts pasted line breaks and
//  shows one line at a time, and `lineLimit(1)` swaps each break for a space without trimming.
//

import SwiftUI

/// What a single-line field keeps of a multi-line value.
enum SingleLineRule {
    /// Every line, joined with spaces: free text, such as a title.
    case joinedLines
    /// The first line that isn't blank: a value that joining would corrupt, such as a URL, a
    /// path, a password or a number.
    case firstLine

    func apply(to text: String) -> String {
        switch self {
        case .joinedLines: text.joiningLines()
        case .firstLine: text.keepingFirstLine()
        }
    }
}

extension View {
    /// Reduces any multi-line value `text` receives, such as a paste, to one line by `rule`.
    /// Apply to the `TextField` or `SecureField` bound to `text`, without `lineLimit(1)`, which
    /// would replace the line breaks before `rule` sees them.
    ///
    /// Watches the value rather than wrapping the binding: a setter that rewrites the text
    /// leaves the pasted lines on screen while the field is being edited.
    func singleLineInput(_ text: Binding<String>,
                         keeping rule: SingleLineRule = .joinedLines) -> some View {
        onChange(of: text.wrappedValue) { _, value in
            let line = rule.apply(to: value)
            if line != value { text.wrappedValue = line }
        }
    }
}

extension String {
    /// The text on one line: each line trimmed, blank ones dropped, the rest joined with a
    /// space. Text without line breaks is returned as is, so a space typed at the end of a
    /// field stays.
    func joiningLines() -> String {
        contains(where: \.isNewline) ? trimmedLines.joined(separator: " ") : self
    }

    /// The first line that isn't blank, trimmed. Like `joiningLines`, leaves text without line
    /// breaks as is.
    func keepingFirstLine() -> String {
        contains(where: \.isNewline) ? trimmedLines.first ?? "" : self
    }

    private var trimmedLines: [String] {
        split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}
