import Foundation

enum InputResolver {
    struct Resolution {
        var url: URL
        var defaultTitle: String
    }

    static func resolve(_ input: String) -> Resolution? {
        let trimmed = input.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }

        // File path
        if trimmed.hasPrefix("/") {
            let fileURL = "file://" + trimmed
            guard let url = URL(string: fileURL) else { return nil }
            let filename = URL(fileURLWithPath: trimmed).lastPathComponent
            return Resolution(url: url, defaultTitle: filename.isEmpty ? "" : filename)
        }

        // Explicit file:// scheme
        if trimmed.hasPrefix("file://") {
            let path = String(trimmed.dropFirst(7))
            guard let url = URL(string: trimmed) else { return nil }
            let filename = URL(fileURLWithPath: path).lastPathComponent
            return Resolution(url: url, defaultTitle: filename.isEmpty ? "" : filename)
        }

        // Explicit scheme (e.g. https://, http://, ftp://)
        if trimmed.contains("://") {
            guard let url = URL(string: trimmed), let host = url.host else { return nil }
            let title = url.port != nil ? "\(host):\(url.port!)" : host
            return Resolution(url: url.canonicalizedForBrowser, defaultTitle: title)
        }

        let hasSpaces = trimmed.contains(" ")

        if !hasSpaces {
            // Localhost: localhost, localhost:3000, app.localhost:5173
            if isLocalhost(trimmed) {
                let urlString = "http://" + trimmed
                guard let url = URL(string: urlString), let host = url.host else { return nil }
                let title = url.port != nil ? "\(host):\(url.port!)" : host
                return Resolution(url: url.canonicalizedForBrowser, defaultTitle: title)
            }

            // IP address: 192.168.1.1, 192.168.1.1:8080
            if isIPAddress(trimmed) {
                let urlString = "http://" + trimmed
                guard let url = URL(string: urlString), let host = url.host else { return nil }
                let title = url.port != nil ? "\(host):\(url.port!)" : host
                return Resolution(url: url.canonicalizedForBrowser, defaultTitle: title)
            }

            // Contains a dot → likely a domain name
            if trimmed.contains(".") {
                let urlString = "https://" + trimmed
                guard let url = URL(string: urlString), let host = url.host else { return nil }
                let title = url.port != nil ? "\(host):\(url.port!)" : host
                return Resolution(url: url.canonicalizedForBrowser, defaultTitle: title)
            }
        }

        // Everything else → DuckDuckGo search
        guard let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://duckduckgo.com/?q=\(encoded)") else { return nil }
        return Resolution(url: url, defaultTitle: "Search: \(trimmed)")
    }

    private static func isLocalhost(_ input: String) -> Bool {
        // Strip port if present for hostname check
        let host = input.components(separatedBy: ":").first ?? input
        // Strip path
        let hostOnly = host.components(separatedBy: "/").first ?? host
        return hostOnly == "localhost" || hostOnly.hasSuffix(".localhost")
    }

    private static func isIPAddress(_ input: String) -> Bool {
        // Strip port and path: "192.168.1.1:8080/path" → "192.168.1.1"
        let hostPort = input.components(separatedBy: "/").first ?? input
        let host = hostPort.components(separatedBy: ":").first ?? hostPort
        let parts = host.components(separatedBy: ".")
        guard parts.count == 4 else { return false }
        return parts.allSatisfy { part in
            guard let num = Int(part) else { return false }
            return num >= 0 && num <= 255
        }
    }
}
