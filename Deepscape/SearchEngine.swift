import Foundation

/// The web search the URL bar sends text that isn't an address to. The engine is the
/// `searchEngine.prefix` setting: a URL that the URL-encoded query is appended to. Both building a
/// search and recognizing its results page read that one prefix, so history's exclusion of
/// results pages (`URLHistoryStore.shouldRecord`) follows whichever engine is configured.
enum SearchEngine {
    /// The configured prefix, or the schema default when the stored one is blank or isn't an
    /// http(s) URL with a host — a typo there would otherwise send every search nowhere.
    static var prefix: String {
        let setting = AppSettings.shared.searchEnginePrefix
        let stored = setting.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return isUsable(stored) ? stored : SettingsStore.shared.defaultString(forKey: setting.id)
    }

    static func searchURL(for query: String) -> URL? {
        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: queryValueAllowed) else {
            return nil
        }
        return URL(string: prefix + encoded)
    }

    /// Whether `url` is a results page of the configured engine. A prefix ending in a query
    /// parameter (`…/search?q=`) matches by host, path and the presence of that parameter, since
    /// engines reorder and add parameters (`&ia=web`) once the results load; any other prefix
    /// matches as a literal string prefix.
    static func isResultsPage(_ url: URL) -> Bool {
        let prefix = prefix
        guard let template = URLComponents(string: prefix),
              let host = template.host?.lowercased(),
              url.host?.lowercased() == host else { return false }
        if let param = template.queryItems?.last, param.value?.isEmpty ?? true {
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            return normalizedPath(url.path) == normalizedPath(template.path)
                && items.contains { $0.name == param.name }
        }
        return url.absoluteString.count > prefix.count && url.absoluteString.hasPrefix(prefix)
    }

    private static func isUsable(_ prefix: String) -> Bool {
        guard let components = URLComponents(string: prefix),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else { return false }
        return components.host?.isEmpty == false
    }

    /// `https://example.com?q=` and `https://example.com/?q=` name the same page.
    private static func normalizedPath(_ path: String) -> String {
        path.isEmpty ? "/" : path
    }

    /// Characters a query value carries literally. `&`, `=` and `+` are legal in a query but
    /// delimit it, so a search for `c++ & rust` would reach the engine as `c  `.
    private static let queryValueAllowed: CharacterSet = {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+")
        return allowed
    }()
}
