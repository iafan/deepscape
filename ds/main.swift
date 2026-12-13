import Foundation

let help = HelpCommand()
let listCommand = ListCommand(commands: [ListDisplaysCommand(), ListDesktopsCommand()])
// User-facing commands (shown in `ds help`).
let visibleCommands: [Command] = [OpenCommand(), CloseCommand(), QuitCommand(), listCommand, help]
help.commands = visibleCommands
// Internal commands: dispatchable but hidden from help (used by the self-updater and the ad
// blocker's parallel list compile).
let commands: [Command] = visibleCommands + [UpdateApplyCommand(), InternalCompileAdblockCommand()]

let args = Array(CommandLine.arguments.dropFirst())
let commandName = args.first

guard let commandName else {
    try help.run(arguments: [])
    exit(0)
}

// A bare web link (`ds https://…`) opens as a browser tab, which is what lets terminals set
// BROWSER to this binary: a program asking for a browser runs `$BROWSER <url>`. The scheme
// check mirrors the app's `LinkRouter.isWebScheme`, which the CLI target doesn't compile.
if let url = URL(string: commandName), let scheme = url.scheme?.lowercased(),
   scheme == "http" || scheme == "https" {
    try openURL(url)
    exit(0)
}

guard let command = commands.first(where: {
    $0.name == commandName || $0.aliases.contains(commandName)
}) else {
    print("Unknown command: \(commandName)")
    print("Run 'ds help' for a list of commands.")
    exit(1)
}

try command.run(arguments: Array(args.dropFirst()))
