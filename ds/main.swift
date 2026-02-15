import Foundation

let cwd = FileManager.default.currentDirectoryPath
var components = URLComponents(string: "deepscape://open")!
components.queryItems = [URLQueryItem(name: "cwd", value: cwd)]

if CommandLine.arguments.count > 1 {
    let arg = CommandLine.arguments[1]
    if arg.hasSuffix(".json") {
        // Explicit path: ds ./path/to/file.json
        let resolved = arg.hasPrefix("/") ? arg : cwd + "/" + arg
        components.queryItems?.append(URLQueryItem(name: "config", value: resolved))
    } else {
        // Name: ds app (no .json suffix)
        components.queryItems?.append(URLQueryItem(name: "name", value: arg))
    }
}

let url = components.url!
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
task.arguments = [url.absoluteString]
try task.run()
task.waitUntilExit()
