import WebKit

/// Serves files from the bundled `resources/` directory for `deepscape://…` URLs.
/// Directory paths and extensionless paths resolve to `index.html` automatically.
/// Files with a `.template` extension are rendered by replacing `{{key}}` placeholders
/// with values from SettingsStore before serving.
enum ResourceServer {

    /// Cache of rendered templates, keyed by the `.template` file path.
    private static var templateCache: [String: Data] = [:]

    /// Clear all cached rendered templates. Call when settings change.
    static func invalidateTemplateCache() {
        templateCache.removeAll()
        sessionLog("ResourceServer: template cache invalidated")
        ThemeStylesheet.settingsChanged()
    }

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

        // If the exact file doesn't exist, check for a .template version
        let isTemplate: Bool
        let servedFileURL = fileURL // Remember the original path for MIME type / logging
        if !FileManager.default.fileExists(atPath: fileURL.path) {
            let templateURL = fileURL.appendingPathExtension("template")
            if FileManager.default.fileExists(atPath: templateURL.path) {
                fileURL = templateURL
                isTemplate = true
            } else {
                isTemplate = false
            }
        } else {
            isTemplate = false
        }

        guard isTemplate || FileManager.default.fileExists(atPath: fileURL.path) else {
            sessionLog("ResourceServer: not found – \(fileURL.path)")
            urlSchemeTask.didFailWithError(schemeError("Resource not found: \(url.path)"))
            return
        }

        let data: Data
        if isTemplate {
            if let cached = templateCache[fileURL.path] {
                data = cached
            } else {
                guard let templateString = try? String(contentsOf: fileURL, encoding: .utf8) else {
                    sessionLog("ResourceServer: failed to read template – \(fileURL.path)")
                    urlSchemeTask.didFailWithError(schemeError("Resource not found: \(url.path)"))
                    return
                }
                let rendered = renderTemplate(templateString)
                data = Data(rendered.utf8)
                templateCache[fileURL.path] = data
                sessionLog("ResourceServer: rendered template \(fileURL.path)")
            }
        } else {
            guard let fileData = try? Data(contentsOf: fileURL) else {
                sessionLog("ResourceServer: not found – \(fileURL.path)")
                urlSchemeTask.didFailWithError(schemeError("Resource not found: \(url.path)"))
                return
            }
            data = fileData
        }

        if pathComponents == ["theme.css"] { ThemeStylesheet.served(data) }

        let mimeType = mimeType(for: servedFileURL.pathExtension)
        sessionLog("ResourceServer: serving \(url) (\(mimeType))")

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

    // MARK: - Template Rendering

    /// Replace `{{key}}` placeholders with values from SettingsStore.
    /// When `variant` is non-nil and a key isn't found directly, the renderer
    /// tries `key.{variant}` as a fallback (e.g. `colors.bg` → `colors.bg.dark`).
    /// `derived` supplies values computed from settings rather than stored in them; they take
    /// precedence over settings of the same key.
    static func renderTemplate(_ template: String, variant: String? = nil,
                               derived: [String: Any] = [:]) -> String {
        let allValues = SettingsStore.shared.allValues().merging(derived) { _, new in new }

        guard let regex = try? NSRegularExpression(pattern: "\\{\\{([^}]+)\\}\\}") else {
            return template
        }

        let nsTemplate = template as NSString
        var result = ""
        var lastEnd = 0

        regex.enumerateMatches(in: template, range: NSRange(location: 0, length: nsTemplate.length)) { match, _, _ in
            guard let match else { return }
            let fullRange = match.range
            let keyRange = match.range(at: 1)

            // Append text before this match
            result += nsTemplate.substring(with: NSRange(location: lastEnd, length: fullRange.location - lastEnd))
            lastEnd = fullRange.location + fullRange.length

            let placeholder = nsTemplate.substring(with: keyRange)

            if let value = allValues[placeholder] {
                result += formatValue(value)
            } else if let variant, let value = allValues["\(placeholder).\(variant)"] {
                result += formatValue(value)
            } else {
                sessionLog("ResourceServer: unresolved template placeholder: {{\(placeholder)}}")
                result += nsTemplate.substring(with: fullRange)
            }
        }

        // Append any remaining text after the last match
        result += nsTemplate.substring(from: lastEnd)
        return result
    }

    private static func formatValue(_ value: Any) -> String {
        switch value {
        case let s as String: return s
        case let i as Int: return String(i)
        case let d as Double:
            // Avoid trailing ".0" for whole numbers
            return d.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(d)) : String(d)
        case let b as Bool: return b ? "true" : "false"
        default: return String(describing: value)
        }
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
