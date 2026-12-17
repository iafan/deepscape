//
//  FileAccessApproval.swift
//  Deepscape
//
//  Asks whether the local pages in a folder may read a wider folder, and records the answer in
//  `FileAccessGrants`. Asked when a page's files outside its folder were blocked, or before
//  following a link to one (see WebView+FileAccess.swift).
//

import SwiftUI
import WebKit

enum FileAccessApproval {
    /// Requests waiting on a question already showing, by pages' folder, so several tabs of one
    /// report ask once and share the answer.
    private static var pending: [String: [(Bool) -> Void]] = [:]

    /// Asks on `window` whether the pages in `page`'s folder may read `readable`, then records
    /// and reports the answer. Refuses without asking when there's no window to ask on.
    static func request(page: URL, readable: URL, store: WKWebsiteDataStore, window: NSWindow?,
                        completion: @escaping (Bool) -> Void) {
        let key = FileAccessGrants.realFolder(of: page).path
        if pending[key] != nil {
            pending[key]?.append(completion)
            return
        }
        guard let window else {
            completion(false)
            return
        }
        pending[key] = [completion]
        let finish: (Bool) -> Void = { granted in
            if granted {
                FileAccessGrants.shared.grant(page: page, readable: readable, store: store)
            } else {
                FileAccessGrants.shared.refuse(page: page)
            }
            for waiter in pending.removeValue(forKey: key) ?? [] { waiter(granted) }
        }
        let quoted = { (name: String) in "\u{201C}\(name)\u{201D}" }
        let pages = quoted(page.deletingLastPathComponent().lastPathComponent)
        let folder = quoted(readable.lastPathComponent)
        SheetPresenter.present(on: window) { dismiss in
            MessageSheet(
                title: "Allow pages in \(pages) to load files from \(folder)?",
                message: "\(quoted(page.lastPathComponent)) uses files from outside its own folder. If you "
                    + "allow it, every page in \(pages) and the folders inside it can load any file "
                    + "in \(folder). Allow this only if you trust these pages.",
                detail: readable.path,
                confirmTitle: "Allow", cancelTitle: "Don\u{2019}t Allow",
                onConfirm: { _ in dismiss(); finish(true) },
                onCancel: { dismiss(); finish(false) }
            )
        }
    }
}
