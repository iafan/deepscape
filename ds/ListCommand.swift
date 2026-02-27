import Foundation

class ListCommand: Command {
    let name = "list"
    let aliases = ["ls"]
    let shortDescription = "Show help on available list sub-commands"
    let commands: [Command]

    var longDescription: String {
        var lines = [
            "Usage: ds list <subcommand>",
            "",
            "List information about various objects.",
            "",
            "Subcommands:",
        ]
        let maxWidth = commands.map(\.name.count).max() ?? 0
        for cmd in commands {
            let padding = String(repeating: " ", count: maxWidth - cmd.name.count + 2)
            lines.append("  \(cmd.name)\(padding)\(cmd.shortDescription)")
        }
        return lines.joined(separator: "\n")
    }

    init(commands: [Command]) {
        self.commands = commands
    }

    func run(arguments: [String]) throws {
        guard let subName = arguments.first else {
            print(longDescription)
            return
        }

        guard let subcommand = commands.first(where: {
            $0.name == subName || $0.aliases.contains(subName)
        }) else {
            print("Unknown subcommand: \(subName)")
            print("Run 'ds list' for available subcommands.")
            exit(1)
        }

        try subcommand.run(arguments: Array(arguments.dropFirst()))
    }
}
