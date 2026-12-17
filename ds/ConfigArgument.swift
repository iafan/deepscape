import Foundation

/// A `ds open` / `ds close` argument resolved to the config it names, as the query item of the
/// `deepscape://` URL whose config the app's `URLResolver` loads. It's resolved here because the
/// app can't report back to `ds`: a misspelled name would otherwise do nothing without a word.
enum ConfigArgument {
    /// `config` for a path ending in .json, `name` for a bare name with a `.deepscape/<name>.json`
    /// in `cwd`; nil when `argument` is neither. A .json path to a missing file exits with an error.
    static func queryItem(for argument: String, cwd: String) -> URLQueryItem? {
        let fm = FileManager.default
        if argument.hasSuffix(".json") {
            let path = absolutePath(argument, cwd: cwd)
            guard fm.fileExists(atPath: path) else { fail("no such config file: \(path)") }
            return URLQueryItem(name: "config", value: path)
        }
        let named = (cwd as NSString).appendingPathComponent(".deepscape/\(argument).json")
        guard !argument.contains("/"), fm.fileExists(atPath: named) else { return nil }
        return URLQueryItem(name: "name", value: argument)
    }
}
