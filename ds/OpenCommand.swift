import Foundation

class OpenCommand: Command {
    let name = "open"
    let aliases: [String] = []
    let shortDescription = "Open workspace windows"
    let longDescription = """
        Usage: ds open [name | config-path]

        Open workspace windows from .deepscape/ in the current directory.

        When called without arguments, opens all JSON configs found in
        .deepscape/. When called with a name (e.g. 'app'), opens
        .deepscape/app.json. When called with a path ending in .json,
        opens that specific config file. Both absolute and relative paths
        are supported.

        If Deepscape is already running, existing windows are updated and
        brought to the front. Config files are watched for changes — edits
        update windows automatically.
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
