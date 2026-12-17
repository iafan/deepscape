import Foundation

protocol Command {
    var name: String { get }
    var aliases: [String] { get }
    var shortDescription: String { get }
    var longDescription: String { get }
    var commands: [Command] { get }
    func run(arguments: [String]) throws
}

extension Command {
    var commands: [Command] { [] }
}

/// The app bundle this `ds` binary ships in (`<app>/Contents/MacOS/ds`), following the
/// `~/.local/bin/ds` symlink; nil when it runs from outside one.
let enclosingApp: URL? = {
    guard let executable = Bundle.main.executableURL?.resolvingSymlinksInPath() else { return nil }
    let app = executable.deletingLastPathComponent()   // MacOS
        .deletingLastPathComponent()                    // Contents
        .deletingLastPathComponent()
    return app.pathExtension == "app" ? app : nil
}()

/// Hand `url` to Deepscape — the build this `ds` belongs to. `open -a` delivers to that exact
/// app; plain `open` would deliver to whichever build is registered for the scheme, so `ds`
/// in a debug build's terminal would drive a stable copy (or the reverse).
func openURL(_ url: URL) throws {
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    task.arguments = (enclosingApp.map { ["-a", $0.path] } ?? []) + [url.absoluteString]
    try task.run()
    task.waitUntilExit()
}

/// `argument` as a link to open as a browser tab — an http(s) or file URL — or nil. The web
/// scheme check mirrors the app's `LinkRouter.isWebScheme`, which the CLI target doesn't compile.
func tabLink(_ argument: String) -> URL? {
    guard let url = URL(string: argument), let scheme = url.scheme?.lowercased(),
          ["http", "https", "file"].contains(scheme) else { return nil }
    return url
}

/// Open `link` (from `tabLink`) as a tab in the front window. A file link must name an existing
/// file: the app can't report back to `ds`, so a missing one would otherwise fail without a word.
func openLink(_ link: URL) throws {
    if link.isFileURL {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: link.path, isDirectory: &isFolder) else {
            fail("no such file: \(link.path)")
        }
        if isFolder.boolValue { fail("\(link.path) is a folder") }
    }
    try openURL(link)
}

/// `argument` as an absolute, standardized path: `~` expanded, a relative path taken from `cwd`.
func absolutePath(_ argument: String, cwd: String) -> String {
    let expanded = (argument as NSString).expandingTildeInPath
    let path = expanded.hasPrefix("/") ? expanded : (cwd as NSString).appendingPathComponent(expanded)
    return (path as NSString).standardizingPath
}

/// Report `message` on stderr as `ds: <message>` and exit with status 1.
func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("ds: \(message)\n".utf8))
    exit(1)
}
