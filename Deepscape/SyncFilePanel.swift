//
//  SyncFilePanel.swift
//  Deepscape
//
//  The panel that asks which file to keep a tab in (`LayoutSync`): a save panel that leaves it to the
//  caller what to do about a file that exists, where the system's own question offers only to replace it.
//

import AppKit
import UniformTypeIdentifiers

final class SyncFilePanel: NSObject, NSOpenSavePanelDelegate {
    private let panel = NSSavePanel()
    /// The file the user confirmed that exists already, for which the panel is dismissed.
    private var existing: URL?

    init(name: String, folder: URL?) {
        super.init()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = name
        panel.directoryURL = folder
        panel.canCreateDirectories = true
        panel.message = "The tab’s layout is kept in this file as it changes. Open the file to get the tab back."
        panel.prompt = "Choose"
        panel.delegate = self
    }

    func begin(on window: NSWindow, then: @escaping (URL) -> Void) {
        // Strong, as the panel doesn't keep its delegate.
        panel.beginSheetModal(for: window) { [self] response in
            if let url = existing ?? (response == .OK ? panel.url : nil) { then(url) }
        }
    }

    /// Runs as the user confirms, before the panel asks about replacing a file; nil stops it there.
    func panel(_ sender: Any, userEnteredFilename filename: String, confirmed okFlag: Bool) -> String? {
        guard okFlag, let folder = panel.directoryURL else { return filename }
        let name = filename.lowercased().hasSuffix(".json") ? filename : filename + ".json"
        let url = folder.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else { return filename }
        existing = url
        // After this question has returned, which the panel is waiting for.
        DispatchQueue.main.async { [panel] in panel.cancel(nil) }
        return nil
    }
}
