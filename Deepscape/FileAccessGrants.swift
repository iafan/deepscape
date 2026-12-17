//
//  FileAccessGrants.swift
//  Deepscape
//
//  Which folder a local (file://) page may read. WebKit sandboxes a local page to the folder
//  given to `loadFileURL(_:allowingReadAccessTo:)` when it loads, and that can't be widened
//  while the page is open, so a grant takes effect by loading the page again with a wider
//  folder (see `WebView.load`).
//
//  A grant pairs a pages' folder with the folder they may read, and covers every page in the
//  pages' folder and the folders inside it — WebKit gives the access to the tab's web content
//  process, so a page reached from a granted one by link or history shares it anyway. A normal
//  browsing session keeps grants in `PermissionStore`; a private window's last as long as its
//  data store, like the rest of its data. A refusal lasts until Deepscape quits, so there's a
//  way back without a settings screen (mirrors `OwnedSurfaceApproval`).
//

import WebKit

final class FileAccessGrants {
    static let shared = FileAccessGrants()

    /// A private window's grants, by its data store: pages' folder → readable folder. Weak
    /// keys, so the grants go with the window's store.
    private let ephemeralGrants = NSMapTable<WKWebsiteDataStore, NSMutableDictionary>.weakToStrongObjects()

    /// Pages' folders whose request was refused this run, so the question isn't asked again on
    /// every reload.
    private var refused: Set<String> = []

    private init() {}

    // MARK: - Lookup

    /// The folder to give a local page when it loads: the widest folder granted to pages in its
    /// folder or a folder above it, else its own folder.
    func readAccessFolder(forPage page: URL, store: WKWebsiteDataStore) -> URL {
        let pageFolder = Self.realFolder(of: page).path
        let granted = grants(in: store)
            .filter { Self.contains($0.pages, pageFolder) }
            .map(\.readable)
            .min { $0.count < $1.count }
        return granted.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? page.deletingLastPathComponent()
    }

    /// Whether a request from `page`'s folder was refused this run.
    func isRefused(page: URL) -> Bool { refused.contains(Self.realFolder(of: page).path) }

    // MARK: - Decisions

    /// Lets the pages in `page`'s folder read `readable`, replacing the folder granted to them
    /// before.
    func grant(page: URL, readable: URL, store: WKWebsiteDataStore) {
        let key = Self.realFolder(of: page).path
        refused.remove(key)
        if store.isPersistent {
            for origin in PermissionStore.shared.grantedOrigins(feature: .fileAccess)
            where Self.decode(origin)?.pages == key {
                PermissionStore.shared.set(.default, origin: origin, feature: .fileAccess)
            }
            PermissionStore.shared.set(.granted, origin: Self.encode(pages: key, readable: readable.path),
                                       feature: .fileAccess)
        } else {
            let map = ephemeralGrants.object(forKey: store) ?? NSMutableDictionary()
            map[key] = readable.path
            ephemeralGrants.setObject(map, forKey: store)
        }
        sessionLog("FileAccessGrants: pages in \(key) may read \(readable.path)")
    }

    func refuse(page: URL) {
        let key = Self.realFolder(of: page).path
        refused.insert(key)
        sessionLog("FileAccessGrants: refused for pages in \(key)")
    }

    // MARK: - Paths

    /// The folder to ask for: the nearest one holding the page's folder and every file, or nil
    /// when that would be `/`, a top-level folder or the home folder (or above it) — more than
    /// one click should hand a local page.
    static func folderToRequest(page: URL, files: [URL]) -> URL? {
        var shared = realFolder(of: page).pathComponents
        for file in files {
            shared = zip(shared, realPath(file).pathComponents).prefix { $0 == $1 }.map(\.0)
        }
        let folder = URL(fileURLWithPath: NSString.path(withComponents: shared), isDirectory: true)
        let home = realPath(FileManager.default.homeDirectoryForCurrentUser).path
        guard shared.count > 2, !contains(folder.path, home) else { return nil }
        return folder
    }

    /// `url`'s folder with symlinks resolved. The sandbox checks real paths — a symlink inside
    /// the page's folder to a file elsewhere is blocked — so every comparison here uses them.
    static func realFolder(of url: URL) -> URL {
        realPath(url.deletingLastPathComponent())
    }

    static func realPath(_ url: URL) -> URL {
        url.standardizedFileURL.resolvingSymlinksInPath()
    }

    /// Whether `path` is `folder` or inside it.
    static func contains(_ folder: String, _ path: String) -> Bool {
        folder == "/" || path == folder || path.hasPrefix(folder.hasSuffix("/") ? folder : folder + "/")
    }

    // MARK: - Storage

    private func grants(in store: WKWebsiteDataStore) -> [(pages: String, readable: String)] {
        if store.isPersistent {
            return PermissionStore.shared.grantedOrigins(feature: .fileAccess).compactMap(Self.decode)
        }
        guard let map = ephemeralGrants.object(forKey: store) as? [String: String] else { return [] }
        return map.map { (pages: $0.key, readable: $0.value) }
    }

    /// A grant's `PermissionStore` origin: the two folders, newline-separated (no path a grant
    /// is made for contains one in practice).
    private static func encode(pages: String, readable: String) -> String {
        "file:\(pages)\n\(readable)"
    }

    private static func decode(_ origin: String) -> (pages: String, readable: String)? {
        guard origin.hasPrefix("file:") else { return nil }
        let parts = origin.dropFirst(5).split(separator: "\n", maxSplits: 1)
        guard parts.count == 2 else { return nil }
        return (String(parts[0]), String(parts[1]))
    }
}
