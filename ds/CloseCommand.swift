import Foundation

class CloseCommand: Command {
    let name = "close"
    let aliases: [String] = []
    let shortDescription = "Close workspace windows"
    let longDescription = """
        Usage: ds close [name | config-path]

        Close the open windows described by configs in the current directory.

        A window is closed when its id appears in a config's windows, so a
        config without ids closes nothing. When called without arguments,
        uses all configs in .deepscape/. When called with a name (e.g.
        'app'), uses .deepscape/app.json. When called with a path ending
        in .json, uses that specific config file. Both absolute and
        relative paths are supported.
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
