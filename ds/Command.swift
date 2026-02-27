import Foundation

protocol Command {
    var name: String { get }
    var aliases: [String] { get }
    var shortDescription: String { get }
    var longDescription: String { get }
    var commands: [Command] { get }
    func run(arguments: [String]) throws
}

extension Command {
    var commands: [Command] { [] }
}

func openURL(_ url: URL) throws {
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    task.arguments = [url.absoluteString]
    try task.run()
    task.waitUntilExit()
}
