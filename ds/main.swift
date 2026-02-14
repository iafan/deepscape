import Foundation

let cwd = FileManager.default.currentDirectoryPath
var components = URLComponents(string: "deepscape://open")!
components.queryItems = [URLQueryItem(name: "cwd", value: cwd)]

if CommandLine.arguments.count > 1 {
    let configPath = CommandLine.arguments[1]
    let resolved = configPath.hasPrefix("/") ? configPath : cwd + "/" + configPath
    components.queryItems?.append(URLQueryItem(name: "config", value: resolved))
}

let url = components.url!
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
task.arguments = [url.absoluteString]
try task.run()
task.waitUntilExit()
