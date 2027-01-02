//
//  PathField.swift
//  Deepscape
//
//  A filesystem path field for the Edit dialog: the path, editable as text, with a Choose…
//  button that picks one in an Open panel and stores its absolute path. Shared by a plugin
//  app's `file` and `folder` properties (`AppPropertyFields`) and a terminal's initial
//  working directory (`TabEditSheet`).
//

import SwiftUI

struct PathField: View {
    enum Kind {
        case file
        case folder
    }

    let placeholder: String
    @Binding var text: String
    /// What the Open panel lets the user pick: files only, or folders only.
    let kind: Kind
    /// The folder the panel starts in when `text` names none — a terminal's current
    /// directory, which its placeholder shows.
    var fallbackDirectory: String? = nil

    var body: some View {
        HStack {
            TextField(placeholder, text: $text)
                .singleLineInput($text, keeping: .firstLine)
            Button("Choose…", action: choose)
        }
    }

    private func choose() {
        Self.pick(kind, startingIn: startDirectory) { text = $0 }
    }

    /// Runs the Open panel as a sheet on the dialog's window, which is key while its button
    /// is clicked; a free panel when there's none. `onPick` gets the chosen path.
    static func pick(_ kind: Kind, startingIn startDirectory: URL?, onPick: @escaping (String) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = kind == .file
        panel.canChooseDirectories = kind == .folder
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.directoryURL = startDirectory
        let pick: (NSApplication.ModalResponse) -> Void = { response in
            if response == .OK, let url = panel.url { onPick(url.path) }
        }
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: pick)
        } else {
            panel.begin(completionHandler: pick)
        }
    }

    /// Where the panel starts: a folder's own value, a file's containing folder, else
    /// `fallbackDirectory`. A relative value doesn't count — its base, the config's folder,
    /// isn't known here — and nil leaves the panel in its last-used folder.
    private var startDirectory: URL? {
        if let url = Self.absoluteURL(text) {
            return kind == .folder ? url : url.deletingLastPathComponent()
        }
        return fallbackDirectory.flatMap(Self.absoluteURL)
    }

    static func absoluteURL(_ path: String) -> URL? {
        let expanded = (path.trimmingCharacters(in: .whitespaces) as NSString).expandingTildeInPath
        return expanded.hasPrefix("/") ? URL(fileURLWithPath: expanded) : nil
    }
}
