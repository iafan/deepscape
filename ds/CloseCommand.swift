import Foundation

class CloseCommand: Command {
    let name = "close"
    let aliases: [String] = []
    let shortDescription = "Close workspace windows"
    let longDescription = """
        Usage: ds close [name | config-path]

        Close workspace windows managed by configs in the current directory.

        When called without arguments, closes all windows opened from
        .deepscape/. When called with a name (e.g. 'app'), closes the
        window for .deepscape/app.json. When called with a path ending
        in .json, closes the window for that specific config file. Both
        absolute and relative paths are supported.
        """

    func run(arguments: [String]) throws {
        let cwd = FileManager.default.currentDirectoryPath
        var components = URLComponents(string: "deepscape://close")!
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
