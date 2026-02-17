import Foundation

class HelpCommand: Command {
    let name = "help"
    let aliases: [String] = []
    let shortDescription = "Show help information"
    let longDescription = """
        Usage: ds help [command]

        Lists available commands. Run 'ds help <command>' for detailed
        information about a specific command.
        """

    var commands: [Command] = []

    func run(arguments: [String]) throws {
        if let name = arguments.first {
            guard let command = commands.first(where: {
                $0.name == name || $0.aliases.contains(name)
            }) else {
                print("Unknown command: \(name)")
                print("Run 'ds help' for a list of commands.")
                exit(1)
            }
            print(command.longDescription)
        } else {
            print("Usage: ds <command> [arguments]")
            print("")
            print("Commands:")
            let maxWidth = commands.map(\.name.count).max() ?? 0
            for command in commands {
                let padding = String(repeating: " ", count: maxWidth - command.name.count + 2)
                print("  \(command.name)\(padding)\(command.shortDescription)")
            }
            print("")
            print("Run 'ds help <command>' for more information about a command.")
        }
    }
}
