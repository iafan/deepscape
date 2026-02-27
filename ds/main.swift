import Foundation

let help = HelpCommand()
let listCommand = ListCommand(commands: [ListWindowsCommand(), ListDisplaysCommand(), ListDesktopsCommand()])
let commands: [Command] = [OpenCommand(), CloseCommand(), QuitCommand(), listCommand, help]
help.commands = commands

let args = Array(CommandLine.arguments.dropFirst())
let commandName = args.first

guard let commandName else {
    try help.run(arguments: [])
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
