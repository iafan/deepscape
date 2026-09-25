import Foundation

class OpenCommand: Command {
    let name = "open"
    let aliases: [String] = []
    let shortDescription = "Open workspace windows"
    let longDescription = """
        Usage: ds open [name | config-path]

        Open workspace windows from .deepscape/ in the current directory.

        When called without arguments, opens the windows of all JSON configs
        found in .deepscape/. When called with a name (e.g. 'app'), opens
        .deepscape/app.json. When called with a path ending in .json,
        opens that specific config file. Both absolute and relative paths
        are supported.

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
            if arg.hasSuffix(".json") {
                let resolved = arg.hasPrefix("/") ? arg : cwd + "/" + arg
                components.queryItems?.append(URLQueryItem(name: "config", value: resolved))
            } else {
                components.queryItems?.append(URLQueryItem(name: "name", value: arg))
            }
        }

        try openURL(components.url!)
    }
}
