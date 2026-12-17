import Foundation

class OpenCommand: Command {
    let name = "open"
    let aliases: [String] = []
    let shortDescription = "Open workspace windows"
    let longDescription = """
        Usage: ds open [name | config-path | url | file-path]

        Open workspace windows from .deepscape/ in the current directory.

        When called without arguments, opens the windows of all JSON configs
        found in .deepscape/. When called with a name (e.g. 'app'), opens
        .deepscape/app.json. When called with a path ending in .json,
        opens that specific config file. Both absolute and relative paths
        are supported. When called with an http(s) or file:// URL, opens it
        as a new tab in the front window, as 'ds <url>' does. Any other
        argument that isn't the name of a config in .deepscape/ is a path
        to a file, such as a PDF, to open as a tab the same way. A missing
        config or file is reported as an error.

        A window whose "id" matches an open window updates that window in
        place; any other window (including one without an id) opens as a
        new window. Configs aren't watched: run 'ds open' again after
        editing one to apply the changes.
        """

    func run(arguments: [String]) throws {
        let cwd = FileManager.default.currentDirectoryPath
        var components = URLComponents(string: "deepscape://open")!
        components.queryItems = [URLQueryItem(name: "cwd", value: cwd)]

        if let arg = arguments.first {
            if let link = tabLink(arg) {
                try openLink(link)
                return
            }
            if let config = ConfigArgument.queryItem(for: arg, cwd: cwd) {
                components.queryItems?.append(config)
            } else {
                // Anything else is a file to view as a tab. A bare word is as likely a misspelled
                // config name, so its error names both; `openLink` reports a missing path.
                let path = absolutePath(arg, cwd: cwd)
                if !arg.contains("/"), !FileManager.default.fileExists(atPath: path) {
                    fail("no config .deepscape/\(arg).json and no file \(path)")
                }
                try openLink(URL(fileURLWithPath: path))
                return
            }
        }

        try openURL(components.url!)
    }
}
