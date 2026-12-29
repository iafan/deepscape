//
//  NSPasteboard+DroppedFiles.swift
//  Deepscape
//
//  The files a drag carries, read one way by every drop target that takes them: a terminal
//  (`TerminalView`), a browser page (`DeepscapeWebView`), a browser or blank tab's host
//  (`SurfaceHostView`) and a tab bar (`DraggableTabBar`). Also reads files copied in Finder
//  (`browsableURL`).
//

import AppKit

extension NSPasteboard {
    /// The file URLs on this pasteboard, in drag order. With `foldersIncluded` false, folders
    /// are left out — a browser tab can't show one, so a drop of only folders opens nothing.
    func droppedFileURLs(foldersIncluded: Bool) -> [URL] {
        let urls = readObjects(forClasses: [NSURL.self],
                               options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        guard !foldersIncluded else { return urls }
        return urls.filter { url in
            (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory != true
        }
    }
}
