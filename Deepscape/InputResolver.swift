import Foundation

enum InputResolver {
    struct Resolution {
        var url: URL
        var defaultTitle: String
    }

    /// Resolve typed input to something to load. Non-empty input always resolves — an address
    /// that doesn't parse is searched for — so the address bar never accepts text that goes
    /// nowhere. Returns nil only for empty input.
    static func resolve(_ input: String) -> Resolution? {
        let trimmed = input.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        return address(trimmed) ?? search(trimmed)
    }

    /// The URL that pasted text names, or nil when it's something else: it isn't searched for,
    /// and a bare path (`~` allowed) has to lead to an existing file. A folder doesn't count,
    /// since a browser tab can't show one.
    static func resolvePasted(_ text: String) -> URL? {
        guard let line = singleLine(text) else { return nil }
        if line.hasPrefix("/") || line.hasPrefix("~") {
            guard let file = URL.existingFile(atPath: line), !file.hasDirectoryPath else { return nil }
            return file
        }
        return address(line)?.url
    }

    /// Pasted text short enough to be meant as a search: one line of under 200 characters.
    static func searchText(fromPasted text: String) -> String? {
        guard let line = singleLine(text), line.count < 200 else { return nil }
        return line
    }

    /// `text` without the whitespace around it, or nil when that leaves nothing or several lines.
    private static func singleLine(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty || trimmed.contains(where: \.isNewline) ? nil : trimmed
    }

    /// The address `trimmed` reads as, or nil when it doesn't read as one.
    private static func address(_ trimmed: String) -> Resolution? {
        // File path
        if trimmed.hasPrefix("/") {
            return fileResolution(urlString: "file://" + trimmed, path: trimmed)
        }

        // Explicit file:// scheme
        if trimmed.hasPrefix("file://") {
            return fileResolution(urlString: trimmed, path: String(trimmed.dropFirst(7)))
        }

        // Inline content, which has no host for the checks below to recognize it by.
        if trimmed.lowercased().hasPrefix("data:"), let url = URL(string: trimmed) {
            return Resolution(url: url, defaultTitle: "Inline content")
        }

        if let schemeEnd = trimmed.range(of: "://") {
            // Explicit scheme (e.g. https://, http://, ftp://)
            let scheme = trimmed[..<schemeEnd.lowerBound].lowercased()
            let candidate = specialSchemes.contains(scheme) ? normalizingBackslashes(trimmed) : trimmed
            if let resolution = webResolution(candidate) { return resolution }
        } else if !trimmed.contains(" ") {
            let candidate = normalizingBackslashes(trimmed)
            // Localhost (localhost:3000, app.localhost:5173) and IP addresses are local
            // development servers, which rarely serve TLS; anything else is a public site.
            let scheme: String?
            if isLocalhost(candidate) || isIPAddress(candidate) {
                scheme = "http"
            } else if candidate.wholeMatch(of: domainPattern) != nil {
                scheme = "https"
            } else {
                scheme = nil
            }
            if let scheme, let resolution = webResolution("\(scheme)://\(candidate)") {
                return resolution
            }
        }

        return nil
    }

    /// A file URL, titled by its file name. The text is read as a URL first, so a fragment
    /// (`page.html#intro`) and percent-escapes keep their meaning; text that doesn't parse as
    /// one — a path with a space in it — is taken as a literal path.
    private static func fileResolution(urlString: String, path: String) -> Resolution {
        let url = URL(string: urlString) ?? URL(fileURLWithPath: path)
        return Resolution(url: url, defaultTitle: url.lastPathComponent)
    }

    /// A URL with a host, titled by its `host[:port]`. Nil when Foundation can't parse it.
    private static func webResolution(_ urlString: String) -> Resolution? {
        guard let url = URL(string: urlString), let host = url.host else { return nil }
        let title = url.port.map { "\(host):\($0)" } ?? host
        return Resolution(url: url.canonicalizedForBrowser, defaultTitle: title)
    }

    private static func search(_ query: String) -> Resolution? {
        guard let url = SearchEngine.searchURL(for: query) else { return nil }
        return Resolution(url: url, defaultTitle: "Search: \(query)")
    }

    /// Schemes the WHATWG URL standard parses as "special" (file is resolved separately).
    private static let specialSchemes: Set<String> = ["http", "https", "ws", "wss", "ftp"]

    /// WHATWG URL parsing — what browsers and WebKit follow — reads `\` as `/` in a special
    /// scheme's authority and path, so `example.com\` opens `example.com/`. Foundation's
    /// `URL(string:)` rejects a backslash in the host, so the same rule is applied first. The
    /// query and fragment keep their backslashes.
    private static func normalizingBackslashes(_ input: String) -> String {
        let end = input.firstIndex(where: { $0 == "?" || $0 == "#" }) ?? input.endIndex
        return input[..<end].replacingOccurrences(of: "\\", with: "/") + input[end...]
    }

    /// A scheme-less host that reads as a domain: dot-separated labels ending in a plausible
    /// top-level domain — letters only (or a punycode `xn--` label) — then an optional port
    /// and path. Without a list of real TLDs, `node.js` still matches; what this keeps from
    /// navigating is input like `v1.2`, `3.14` or `1.5"`, which is searched instead.
    private static let domainPattern =
        /(?:[\p{L}\p{N}](?:[\p{L}\p{N}-]*[\p{L}\p{N}])?\.)+(?:\p{L}{2,}|[xX][nN]--[a-zA-Z0-9-]+)\.?(?::\d{1,5})?(?:[\/?#]\S*)?/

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
