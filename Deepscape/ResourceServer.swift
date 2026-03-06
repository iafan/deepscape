import WebKit

/// Serves files from the bundled `resources/` directory for `deepscape://…` URLs.
/// Directory paths and extensionless paths resolve to `index.html` automatically.
enum ResourceServer {

    /// Serve a bundled resource. `pathComponents` is the resource path relative to `resources/`,
    /// e.g. `["theme-preview"]` or `["theme.css"]`.
    static func handle(url: URL, pathComponents: [String], urlSchemeTask: WKURLSchemeTask) {
        guard let resourcesDir = Bundle.main.resourceURL?.appendingPathComponent("resources") else {
            urlSchemeTask.didFailWithError(schemeError("Bundle resources not found"))
            return
        }

        var fileURL = resourcesDir
        for component in pathComponents {
            fileURL = fileURL.appendingPathComponent(component)
        }

        // If the path points to a directory (or has no extension), try index.html
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: fileURL.path, isDirectory: &isDirectory)

        if exists && isDirectory.boolValue {
            fileURL = fileURL.appendingPathComponent("index.html")
        } else if !exists && fileURL.pathExtension.isEmpty {
            let indexURL = fileURL.appendingPathComponent("index.html")
            if FileManager.default.fileExists(atPath: indexURL.path) {
                fileURL = indexURL
            }
        }

        guard let data = try? Data(contentsOf: fileURL) else {
            debugLog("ResourceServer: not found – \(fileURL.path)")
            urlSchemeTask.didFailWithError(schemeError("Resource not found: \(url.path)"))
            return
        }

        let mimeType = mimeType(for: fileURL.pathExtension)
        debugLog("ResourceServer: serving \(fileURL.path) (\(mimeType))")

        let response = URLResponse(
            url: url,
            mimeType: mimeType,
            expectedContentLength: data.count,
            textEncodingName: mimeType.hasPrefix("text/") ? "utf-8" : nil
        )
        urlSchemeTask.didReceive(response)
        urlSchemeTask.didReceive(data)
        urlSchemeTask.didFinish()
    }

    private static func mimeType(for ext: String) -> String {
        switch ext.lowercased() {
        case "html", "htm": return "text/html"
        case "css":         return "text/css"
        case "js":          return "application/javascript"
        case "json":        return "application/json"
        case "svg":         return "image/svg+xml"
        case "png":         return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "gif":         return "image/gif"
        case "woff":        return "font/woff"
        case "woff2":       return "font/woff2"
        case "ttf":         return "font/ttf"
        default:            return "application/octet-stream"
        }
    }

    private static func schemeError(_ message: String) -> NSError {
        NSError(domain: "DeepscapeScheme", code: -1,
                userInfo: [NSLocalizedDescriptionKey: message])
    }
}
