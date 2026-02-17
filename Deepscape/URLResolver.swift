import Foundation

struct ResolvedTarget {
    var directory: String?
    var configPaths: [String]
}

class URLResolver {
    static let shared = URLResolver()

    func resolve(_ url: URL) -> ResolvedTarget? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let queryItems = components.queryItems ?? []
        let cwd = queryItems.first(where: { $0.name == "cwd" })?.value
        let name = queryItems.first(where: { $0.name == "name" })?.value
        let explicitConfig = queryItems.first(where: { $0.name == "config" })?.value

        if let explicitConfig {
            return ResolvedTarget(directory: nil, configPaths: [explicitConfig])
        } else if let name, let cwd {
            let path = (cwd as NSString).appendingPathComponent(".deepscape/\(name).json")
            return ResolvedTarget(directory: nil, configPaths: [path])
        } else if let cwd {
            let dir = (cwd as NSString).appendingPathComponent(".deepscape")
            let paths = (try? FileManager.default.contentsOfDirectory(atPath: dir))?
                .filter { $0.hasSuffix(".json") }.sorted()
                .map { (dir as NSString).appendingPathComponent($0) } ?? []
            return ResolvedTarget(directory: dir, configPaths: paths)
        }
        return nil
    }
}
