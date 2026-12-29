//
//  NSPasteboard+BlankTab.swift
//  Deepscape
//
//  Tells what pasting into a blank tab should open (`WindowController.chooseNewTab`).
//

import AppKit

extension NSPasteboard {
    /// The URL to open for this pasteboard: a file copied in Finder, or text that's an address or
    /// an existing file's path. Nil for anything else, such as a layout.
    var browsableURL: URL? {
        if holdsFiles { return droppedFileURLs(foldersIncluded: false).first }
        return string(forType: .string).flatMap(InputResolver.resolvePasted)
    }

    /// Whether the text is meant as a layout, valid or not: a JSON object. Tells a broken layout,
    /// whose JSON error helps to fix it, from text that was never one.
    var looksLikeLayout: Bool {
        string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{") == true
    }

    /// Text to offer as a search in the address field. Checked after `browsableURL` and
    /// `looksLikeLayout`, whose text can also be one short line.
    var searchText: String? {
        guard !holdsFiles else { return nil }
        return string(forType: .string).flatMap(InputResolver.searchText(fromPasted:))
    }

    /// Whether files or folders were copied in Finder. It also puts their names on the
    /// pasteboard as text, which mustn't be read: `notes.md` would pass for a domain.
    private var holdsFiles: Bool { types?.contains(.fileURL) == true }
}
