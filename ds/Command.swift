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
