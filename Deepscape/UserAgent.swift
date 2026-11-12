//
//  UserAgent.swift
//  Deepscape
//
//  The user agent every web view sends: Safari's by default, or the one set in
//  Settings → Browser → Custom user agent.
//

import AppKit

enum UserAgent {
    /// Safari's user agent, so sites serve the same content they give Safari. The `Version/`
    /// token comes from the installed Safari, which ships the same WebKit as `WKWebView`; a
    /// hardcoded version would fall behind every OS update and make sites see an older engine
    /// than they get. The OS and `AppleWebKit/` tokens are frozen by Safari itself.
    static let automatic = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(safariVersion()) Safari/605.1.15"

    /// The user agent to send: the custom one when it's turned on and not blank, else
    /// `automatic` — so switching the toggle on before typing anything changes nothing.
    static var current: String {
        let settings = AppSettings.shared
        guard settings.customUserAgentEnabled.boolValue else { return automatic }
        let custom = settings.customUserAgent.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return custom.isEmpty ? automatic : custom
    }

    /// The installed Safari's version (e.g. "26.6.2"). Falls back to the OS version, which
    /// Safari tracks from macOS 26 on, when Safari can't be located.
    private static func safariVersion() -> String {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Safari"),
           let version = Bundle(url: url)?.infoDictionary?["CFBundleShortVersionString"] as? String {
            return version
        }
        let os = ProcessInfo.processInfo.operatingSystemVersion
        return os.patchVersion == 0
            ? "\(os.majorVersion).\(os.minorVersion)"
            : "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
    }
}
