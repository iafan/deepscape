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
        relative paths are supported. A missing config is reported as an
        error.
        """

    func run(arguments: [String]) throws {
        let cwd = FileManager.default.currentDirectoryPath
        var components = URLComponents(string: "deepscape://close")!
        components.queryItems = [URLQueryItem(name: "cwd", value: cwd)]

        if let arg = arguments.first {
            guard let config = ConfigArgument.queryItem(for: arg, cwd: cwd) else {
                fail("no config .deepscape/\(arg).json")
            }
            components.queryItems?.append(config)
        }

        try openURL(components.url!)
    }
}
