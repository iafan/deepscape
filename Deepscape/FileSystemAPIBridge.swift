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

import WebKit
import UniformTypeIdentifiers

class FileSystemAPIBridge: NSObject, WKScriptMessageHandlerWithReply {
    weak var webView: WKWebView?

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

    static let userScript = WKUserScript(
        source: jsSource,
        injectionTime: .atDocumentStart,
        forMainFrameOnly: false
    )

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

        switch action {
        case "showOpenFilePicker": showOpenFilePicker(body, reply: replyHandler)
        case "showSaveFilePicker": showSaveFilePicker(body, reply: replyHandler)
        case "getFile": getFile(body, reply: replyHandler)
        case "write": write(body, reply: replyHandler)
        case "queryPermission": queryPermission(body, reply: replyHandler)
        case "requestWritePermission": requestWritePermission(body, reply: replyHandler)
        default: replyHandler(nil, "Unknown action: \(action)")
        }
    }

    // MARK: - Pickers

    private func showOpenFilePicker(_ body: [String: Any], reply: @escaping (Any?, String?) -> Void) {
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
                let id = UUID().uuidString
                self.handles[id] = Handle(url: url, writable: false)
                return ["id": id, "name": url.lastPathComponent]
            }
            reply(["handles": handleList], nil)
        }
    }

    private func showSaveFilePicker(_ body: [String: Any], reply: @escaping (Any?, String?) -> Void) {
        let panel = NSSavePanel()
        if let name = body["suggestedName"] as? String, !name.isEmpty {
            panel.nameFieldStringValue = name
        }
        applyTypes(body, to: panel)

        present(panel) { [weak self] response in
            guard let self, response == .OK, let url = panel.url else {
                reply(["aborted": true], nil)
                return
            }
            let id = UUID().uuidString
            self.handles[id] = Handle(url: url, writable: true)
            reply(["handle": ["id": id, "name": url.lastPathComponent]], nil)
        }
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

    /// Whether the requesting frame may use the API. The main frame always may;
    /// a nested frame may only when its origin matches the top document's, so a
    /// cross-origin embed cannot trigger native file dialogs.
    private func isFrameAllowed(_ frame: WKFrameInfo) -> Bool {
        if frame.isMainFrame { return true }
        guard let top = webView?.url else { return false }
        let origin = frame.securityOrigin
        // WKSecurityOrigin reports the default port as 0; normalize both sides.
        let topScheme = top.scheme?.lowercased() ?? ""
        let topHost = top.host?.lowercased() ?? ""
        let topPort = top.port ?? 0
        return origin.protocol.lowercased() == topScheme
            && origin.host.lowercased() == topHost
            && origin.port == topPort
    }

    /// Whether the frame's origin is a secure context. Secure schemes qualify
    /// outright; plaintext http only on loopback hosts.
    private func isSecureContext(_ frame: WKFrameInfo) -> Bool {
        let origin = frame.securityOrigin
        let scheme = origin.protocol.lowercased()
        if ["https", "file", "deepscape"].contains(scheme) { return true }
        if scheme == "http" {
            let host = origin.host.lowercased()
            return host == "localhost" || host.hasSuffix(".localhost")
                || host == "127.0.0.1" || host == "::1"
        }
        return false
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
        let alert = NSAlert()
        alert.messageText = "Save changes to “\(handle.url.lastPathComponent)”?"
        alert.informativeText = "\(origin) is requesting permission to save changes to file \(handle.url.path)"
        alert.alertStyle = .warning
        // NSAlert has no width knob; it sizes to its widest subview, so a
        // zero-height spacer widens the whole dialog to fit long file paths.
        alert.accessoryView = NSView(frame: NSRect(x: 0, y: 0, width: 480, height: 0))
        alert.addButton(withTitle: "Allow")
        alert.addButton(withTitle: "Cancel")

        let grant: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            let allowed = (response == .alertFirstButtonReturn)
            if allowed { self?.handles[id]?.writable = true }
            reply(["state": allowed ? "granted" : "denied"], nil)
        }

        if let window = webView?.window {
            alert.beginSheetModal(for: window, completionHandler: grant)
        } else {
            grant(alert.runModal())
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

// MARK: - Injected JS polyfill

private let jsSource = """
(function() {
    if (window.showOpenFilePicker) return;
    // Secure contexts only (native side enforces this too).
    if (!window.isSecureContext) return;
    var mh = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.fileSystemAPI;
    if (!mh) return;

    function post(msg) { return mh.postMessage(msg); }

    function abortError() {
        return new DOMException('The user aborted a request.', 'AbortError');
    }

    // A picker must be triggered by a user gesture. Enforce only when the
    // UserActivation API is present (Safari 16.4+); older WebKit skips the check.
    function requireUserActivation() {
        if (navigator.userActivation && !navigator.userActivation.isActive) {
            throw new DOMException('Must be handling a user gesture to show a file picker.', 'SecurityError');
        }
    }

    function base64ToBytes(b64) {
        var bin = atob(b64 || '');
        var len = bin.length;
        var bytes = new Uint8Array(len);
        for (var i = 0; i < len; i++) bytes[i] = bin.charCodeAt(i);
        return bytes;
    }

    function bytesToBase64(bytes) {
        var binary = '';
        var chunk = 0x8000;
        for (var i = 0; i < bytes.length; i += chunk) {
            binary += String.fromCharCode.apply(null, bytes.subarray(i, i + chunk));
        }
        return btoa(binary);
    }

    class FileSystemWritableFileStream {
        constructor(id) {
            this._id = id;
            this._buf = new Uint8Array(0);
            this._size = 0;
            this._pos = 0;
            this._closed = false;
        }

        _ensure(capacity) {
            if (capacity <= this._buf.length) return;
            var cap = this._buf.length || 1024;
            while (cap < capacity) cap *= 2;
            var next = new Uint8Array(cap);
            next.set(this._buf.subarray(0, this._size));
            this._buf = next;
        }

        async _toBytes(data) {
            if (data == null) return new Uint8Array(0);
            if (typeof data === 'string') return new TextEncoder().encode(data);
            if (data instanceof Blob) return new Uint8Array(await data.arrayBuffer());
            if (data instanceof ArrayBuffer) return new Uint8Array(data);
            if (ArrayBuffer.isView(data)) return new Uint8Array(data.buffer, data.byteOffset, data.byteLength);
            throw new TypeError('Unsupported write data');
        }

        _writeBytes(bytes) {
            var end = this._pos + bytes.length;
            this._ensure(end);
            if (this._pos > this._size) this._buf.fill(0, this._size, this._pos);
            this._buf.set(bytes, this._pos);
            this._pos = end;
            if (end > this._size) this._size = end;
        }

        _truncate(size) {
            this._ensure(size);
            if (size > this._size) this._buf.fill(0, this._size, size);
            this._size = size;
            if (this._pos > size) this._pos = size;
        }

        async write(data) {
            if (this._closed) throw new DOMException('Stream closed', 'InvalidStateError');
            if (data && typeof data === 'object' && !(data instanceof Blob) &&
                !(data instanceof ArrayBuffer) && !ArrayBuffer.isView(data) && 'type' in data) {
                if (data.type === 'seek') { this._pos = data.position >>> 0; return; }
                if (data.type === 'truncate') { this._truncate(data.size >>> 0); return; }
                if (data.type === 'write') {
                    if (typeof data.position === 'number') this._pos = data.position >>> 0;
                    this._writeBytes(await this._toBytes(data.data));
                    return;
                }
                throw new TypeError('Invalid write params');
            }
            this._writeBytes(await this._toBytes(data));
        }

        async seek(position) { this._pos = position >>> 0; }
        async truncate(size) { this._truncate(size >>> 0); }

        async close() {
            if (this._closed) return;
            this._closed = true;
            var res = await post({ action: 'write', id: this._id, data: bytesToBase64(this._buf.subarray(0, this._size)) });
            if (!res || !res.ok) throw new DOMException('Write failed', 'InvalidStateError');
        }

        async abort() { this._closed = true; }
    }

    class FileSystemFileHandle {
        constructor(id, name) {
            this._id = id;
            this.kind = 'file';
            this.name = name;
        }

        async getFile() {
            var res = await post({ action: 'getFile', id: this._id });
            if (!res || res.error) throw new DOMException((res && res.error) || 'Read failed', 'NotReadableError');
            var bytes = base64ToBytes(res.data);
            return new File([bytes], res.name || this.name, {
                type: res.type || '',
                lastModified: res.lastModified || Date.now()
            });
        }

        async createWritable(options) {
            var perm = await this.requestPermission({ mode: 'readwrite' });
            if (perm !== 'granted') {
                throw new DOMException('Write permission was not granted.', 'NotAllowedError');
            }
            var stream = new FileSystemWritableFileStream(this._id);
            if (options && options.keepExistingData) {
                var res = await post({ action: 'getFile', id: this._id });
                if (res && res.data && !res.error) {
                    var bytes = base64ToBytes(res.data);
                    stream._ensure(bytes.length);
                    stream._buf.set(bytes, 0);
                    stream._size = bytes.length;
                }
            }
            return stream;
        }

        async queryPermission(descriptor) {
            var mode = (descriptor && descriptor.mode) || 'read';
            var res = await post({ action: 'queryPermission', id: this._id, mode: mode });
            return (res && res.state) || 'denied';
        }

        async requestPermission(descriptor) {
            var mode = (descriptor && descriptor.mode) || 'read';
            if (mode !== 'readwrite') return 'granted';
            var res = await post({ action: 'requestWritePermission', id: this._id });
            return (res && res.state) || 'denied';
        }
        async isSameEntry(other) { return !!other && other._id === this._id; }
    }

    window.showOpenFilePicker = async function(options) {
        requireUserActivation();
        options = options || {};
        var res = await post({
            action: 'showOpenFilePicker',
            multiple: !!options.multiple,
            types: options.types || [],
            excludeAcceptAllOption: !!options.excludeAcceptAllOption
        });
        if (!res || res.aborted) throw abortError();
        return (res.handles || []).map(function(h) { return new FileSystemFileHandle(h.id, h.name); });
    };

    window.showSaveFilePicker = async function(options) {
        requireUserActivation();
        options = options || {};
        var res = await post({
            action: 'showSaveFilePicker',
            suggestedName: options.suggestedName || '',
            types: options.types || [],
            excludeAcceptAllOption: !!options.excludeAcceptAllOption
        });
        if (!res || res.aborted || !res.handle) throw abortError();
        return new FileSystemFileHandle(res.handle.id, res.handle.name);
    };

    window.FileSystemFileHandle = FileSystemFileHandle;
    window.FileSystemWritableFileStream = FileSystemWritableFileStream;
})();
"""
