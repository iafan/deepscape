//
//  FileSystemAPIBridge.swift
//  Deepscape
//
//  Native-backed polyfill for the File System Access API (showOpenFilePicker /
//  showSaveFilePicker). WebKit does not implement these Chromium APIs, so an
//  injected JS shim forwards to native NSOpenPanel/NSSavePanel dialogs here and
//  emulates FileSystemFileHandle / FileSystemWritableFileStream. Handles map to
//  real file URLs and live for the tab's lifetime (no persistence across restarts).
//

import SwiftUI
import WebKit
import UniformTypeIdentifiers

class FileSystemAPIBridge: NSObject, WKScriptMessageHandlerWithReply {
    weak var webView: WKWebView?

    /// The plugin app page this bridge serves; nil in a browser tab. The app's own page is told
    /// the path of a file the user picks (`window.deepscape.getPathForFile`), so the app can
    /// keep working with the file itself. A website gets only its name: a path gives away the
    /// user's name and folders.
    weak var appPage: AppPage?

    /// A file a panel returned, plus whether writes to it are authorized.
    /// Open-picker handles start read-only; save-picker handles are writable
    /// (the user chose where to save). A read-only handle can be upgraded via
    /// requestWritePermission, which prompts the user.
    private struct Handle {
        let url: URL
        var writable: Bool
    }

    /// Opaque handle id → handle. Retained for the tab's lifetime so
    /// getFile/write can resolve a handle after the picker closed.
    private var handles: [String: Handle] = [:]

    static let userScript = makeUserScript(appPage: false)
    static let appPageUserScript = makeUserScript(appPage: true)

    private static func makeUserScript(appPage: Bool) -> WKUserScript {
        WKUserScript(
            source: JSPreprocessor.loadScript("file-system-api", defines: ["APP_PAGE": appPage]),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )
    }

    func userContentController(
        _ controller: WKUserContentController,
        didReceive message: WKScriptMessage,
        replyHandler: @escaping (Any?, String?) -> Void
    ) {
        // Native enforcement is the real boundary: a cross-origin iframe (ad,
        // tracker, embed) must not be able to trigger native file dialogs. Allow
        // the main frame, and nested frames only when same-origin with the top
        // document — matching Chromium's Permissions-Policy default.
        guard isFrameAllowed(message.frameInfo) else {
            replyHandler(nil, "Access denied")
            return
        }

        // Secure-context only: no native file access for plaintext (or MITM'd)
        // pages. The JS shim also declines to install off a secure context.
        guard isSecureContext(message.frameInfo) else {
            replyHandler(nil, "Access denied")
            return
        }

        guard let body = message.body as? [String: Any],
              let action = body["action"] as? String else {
            replyHandler(nil, "Invalid message format")
            return
        }

        let revealsPath = appPage?.isMainFrame(message.frameInfo) ?? false
        switch action {
        case "showOpenFilePicker":
            showOpenFilePicker(body, revealsPath: revealsPath, reply: replyHandler)
        case "showSaveFilePicker":
            showSaveFilePicker(body, revealsPath: revealsPath, reply: replyHandler)
        case "getFile": getFile(body, reply: replyHandler)
        case "write": write(body, reply: replyHandler)
        case "queryPermission": queryPermission(body, reply: replyHandler)
        case "requestWritePermission": requestWritePermission(body, reply: replyHandler)
        default: replyHandler(nil, "Unknown action: \(action)")
        }
    }

    // MARK: - Pickers

    private func showOpenFilePicker(_ body: [String: Any], revealsPath: Bool,
                                    reply: @escaping (Any?, String?) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = (body["multiple"] as? Bool) ?? false
        applyTypes(body, to: panel)

        present(panel) { [weak self] response in
            guard let self, response == .OK, !panel.urls.isEmpty else {
                reply(["aborted": true], nil)
                return
            }
            let handleList: [[String: String]] = panel.urls.map { url in
                self.addHandle(url, writable: false, revealsPath: revealsPath)
            }
            reply(["handles": handleList], nil)
        }
    }

    private func showSaveFilePicker(_ body: [String: Any], revealsPath: Bool,
                                    reply: @escaping (Any?, String?) -> Void) {
        let panel = NSSavePanel()
        if let name = body["suggestedName"] as? String, !name.isEmpty {
            panel.nameFieldStringValue = name
        }
        applyTypes(body, to: panel)
        // Show the page's full suggested name; with Finder's "Show all filename extensions" off,
        // the panel hides the extension.
        panel.isExtensionHidden = false

        present(panel) { [weak self] response in
            guard let self, response == .OK, let url = panel.url else {
                reply(["aborted": true], nil)
                return
            }
            reply(["handle": self.addHandle(url, writable: true, revealsPath: revealsPath)], nil)
        }
    }

    /// Registers a picked file, and returns what the page's script makes its handle from.
    private func addHandle(_ url: URL, writable: Bool, revealsPath: Bool) -> [String: String] {
        let id = UUID().uuidString
        handles[id] = Handle(url: url, writable: writable)
        var description = ["id": id, "name": url.lastPathComponent]
        if revealsPath { description["path"] = url.path }
        return description
    }

    // MARK: - Read / Write

    private func getFile(_ body: [String: Any], reply: @escaping (Any?, String?) -> Void) {
        guard let id = body["id"] as? String, let url = handles[id]?.url else {
            reply(["error": "Unknown handle"], nil)
            return
        }
        if isBlockedPath(url) {
            reply(["error": "Access to this location is not permitted"], nil)
            return
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
            let modified = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? Date().timeIntervalSince1970
            let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? ""
            reply([
                "name": url.lastPathComponent,
                "size": data.count,
                "lastModified": Int(modified * 1000),
                "type": mime,
                "data": data.base64EncodedString()
            ], nil)
        } catch {
            reply(["error": error.localizedDescription], nil)
        }
    }

    private func write(_ body: [String: Any], reply: @escaping (Any?, String?) -> Void) {
        guard let id = body["id"] as? String, let handle = handles[id] else {
            reply(nil, "Unknown handle")
            return
        }
        // Hard gate: never write a read-only handle, whatever the JS side did.
        guard handle.writable else {
            reply(nil, "Write not permitted")
            return
        }
        let url = handle.url
        if isBlockedPath(url) {
            reply(nil, "Write not permitted: protected location")
            return
        }
        guard let data = Data(base64Encoded: body["data"] as? String ?? "") else {
            reply(nil, "Invalid data")
            return
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            try data.write(to: url, options: .atomic)
            reply(["ok": true], nil)
        } catch {
            reply(nil, error.localizedDescription)
        }
    }

    // MARK: - Path blocklist

    /// The user's real home directory. `NSHomeDirectory` returns the sandbox
    /// container in a sandboxed app, but powerbox-picked files carry their true
    /// path, so we resolve the actual home via the password database.
    private var realHomeDirectory: URL {
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: dir))
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    /// Whether the path is a protected location the API must not read or write:
    /// /Applications, ~/Library, ~/Applications, and any dotfile/dot-directory
    /// at the top level of the home directory (which covers ~/.ssh, shell rc
    /// files, etc.). A best-effort subset of Chromium's blocklist.
    private func isBlockedPath(_ url: URL) -> Bool {
        let target = url.resolvingSymlinksInPath().standardizedFileURL
        let path = target.path

        if path == "/Applications" || path.hasPrefix("/Applications/") { return true }

        let home = realHomeDirectory.resolvingSymlinksInPath().standardizedFileURL.path
        guard path == home || path.hasPrefix(home + "/") else { return false }

        // First path component below home.
        let relative = path.dropFirst(home.count).drop(while: { $0 == "/" })
        let first = relative.split(separator: "/", maxSplits: 1).first.map(String.init) ?? ""

        if first.hasPrefix(".") { return true }   // ~/.ssh, ~/.zshrc, any home dotfile
        if first == "Library" { return true }
        if first == "Applications" { return true }
        return false
    }

    // MARK: - Frame gating

    /// Whether the requesting frame may use the API (shared rule; see `WebFrameGuards`).
    private func isFrameAllowed(_ frame: WKFrameInfo) -> Bool {
        WebFrameGuards.isAllowed(frame, topURL: webView?.url)
    }

    /// Whether the frame's origin is a secure context (shared rule; see `WebFrameGuards`).
    private func isSecureContext(_ frame: WKFrameInfo) -> Bool {
        WebFrameGuards.isSecureContext(frame)
    }

    // MARK: - Permissions

    /// Report the true permission state for a handle. `read` is always granted
    /// (the user picked the file); `readwrite` is granted only once the handle
    /// has been authorized for writing, otherwise `prompt`.
    private func queryPermission(_ body: [String: Any], reply: @escaping (Any?, String?) -> Void) {
        guard let id = body["id"] as? String, let handle = handles[id] else {
            reply(["state": "denied"], nil)
            return
        }
        let mode = body["mode"] as? String ?? "read"
        if mode == "readwrite" {
            reply(["state": handle.writable ? "granted" : "prompt"], nil)
        } else {
            reply(["state": "granted"], nil)
        }
    }

    /// Upgrade a read-only handle to writable after confirming with the user.
    /// Already-writable handles (and, trivially, read requests) resolve without
    /// a prompt.
    private func requestWritePermission(_ body: [String: Any], reply: @escaping (Any?, String?) -> Void) {
        guard let id = body["id"] as? String, let handle = handles[id] else {
            reply(["state": "denied"], nil)
            return
        }
        if handle.writable {
            reply(["state": "granted"], nil)
            return
        }

        let origin = webView?.url?.absoluteString ?? "This page"
        let grant: (Bool) -> Void = { [weak self] allowed in
            if allowed { self?.handles[id]?.writable = true }
            reply(["state": allowed ? "granted" : "denied"], nil)
        }

        guard let window = webView?.window else {
            grant(false)
            return
        }
        SheetPresenter.present(on: window) { dismiss in
            MessageSheet(
                title: "Save changes to “\(handle.url.lastPathComponent)”?",
                message: "\(origin) is requesting permission to save changes to file:",
                detail: handle.url.path,
                kind: .warning, confirmTitle: "Allow", cancelTitle: "Cancel",
                onConfirm: { _ in dismiss(); grant(true) },
                onCancel: { dismiss(); grant(false) }
            )
        }
    }

    // MARK: - Helpers

    /// Present a save/open panel as a sheet on the web view's window when possible.
    /// NSOpenPanel is an NSSavePanel subclass, so this serves both.
    private func present(_ panel: NSSavePanel, completion: @escaping (NSApplication.ModalResponse) -> Void) {
        if let window = webView?.window {
            panel.beginSheetModal(for: window, completionHandler: completion)
        } else {
            panel.begin(completionHandler: completion)
        }
    }

    /// Translate the API's `types[].accept` (MIME → [extension]) map into the
    /// panel's `allowedContentTypes`. Unknown extensions are dropped; if none
    /// resolve the panel stays unrestricted.
    private func applyTypes(_ body: [String: Any], to panel: NSSavePanel) {
        guard let types = body["types"] as? [[String: Any]] else { return }
        var extensions: [String] = []
        for type in types {
            guard let accept = type["accept"] as? [String: Any] else { continue }
            for value in accept.values {
                if let list = value as? [String] { extensions.append(contentsOf: list) }
                else if let single = value as? String { extensions.append(single) }
            }
        }
        let contentTypes = extensions.compactMap { ext -> UTType? in
            let clean = ext.hasPrefix(".") ? String(ext.dropFirst()) : ext
            return UTType(filenameExtension: clean)
        }
        guard !contentTypes.isEmpty else { return }
        panel.allowedContentTypes = contentTypes
        panel.allowsOtherFileTypes = !((body["excludeAcceptAllOption"] as? Bool) ?? false)
    }
}
