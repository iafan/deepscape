import Foundation

class QuitCommand: Command {
    let name = "quit"
    let aliases = ["exit"]
    let shortDescription = "Quit Deepscape"
    let longDescription = """
        Usage: ds quit

        Signals the Deepscape app to quit.

        Alias: exit
        """

    func run(arguments: [String]) throws {
        try openURL(URL(string: "deepscape://quit")!)
    }
}
