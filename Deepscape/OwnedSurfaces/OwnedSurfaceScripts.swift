//
//  OwnedSurfaceScripts.swift
//  Deepscape
//
//  The scripts an app injects into its owned panes (see `OwnedPanes`), and the isolated
//  content world they run in. Each app gets a world of its own, so the pages it scripts can't
//  see or tamper with its scripts, and two apps' scripts can't see each other. The world first
//  gets the pane runtime (`resources/injected-scripts/owned-surface-runtime`), which defines
//  the scripts' `deepscape` object, then each script the manifest declares, fetched from the
//  app's running instance and fenced to its `match` hosts — WebKit's user scripts can't be
//  limited by URL, so the fence is a runtime check at the top of the script.
//

import WebKit

enum OwnedSurfaceScripts {
    /// The message handler the runtime posts to, registered only in the app's world.
    static let handlerName = "ownedSurface"

    /// An app's scripts for its panes, with the world they run in — each pane's message handler
    /// and `call`s go to that same world.
    struct AppScripts {
        let world: WKContentWorld
        let userScripts: [WKUserScript]
    }

    private static let runtimeSource = JSPreprocessor.loadScript("owned-surface-runtime")

    /// The fetched scripts of each app, by directory, with the instance they came from — a
    /// restarted app has a new base URL, so its scripts are fetched again.
    private static var cache: [String: (base: URL, scripts: AppScripts)] = [:]

    /// The scripts for a new owned pane of the app: the runtime, then the declared scripts in
    /// manifest order, all main frame only, in a world named by the app's directory so a project
    /// app and a global app of the same name stay apart. Fetches them from the instance at
    /// `base` unless they're cached for it; throws when one can't be fetched.
    static func load(appDir: String, surfaces: AppSurfaces, base: URL) async throws -> AppScripts {
        if let cached = cache[appDir], cached.base == base { return cached.scripts }
        let world = WKContentWorld.world(name: "DeepscapeOwnedSurface:\(appDir)")
        var userScripts = [WKUserScript(source: runtimeSource, injectionTime: .atDocumentStart,
                                        forMainFrameOnly: true, in: world)]
        for entry in surfaces.contentScripts ?? [] {
            let patterns = String(data: try JSONEncoder().encode(entry.match), encoding: .utf8) ?? "[]"
            for path in entry.inject {
                let source = try await fetch(path, from: base)
                // The fence shares the script's first line, so its line numbers stay true in
                // errors and the Web Inspector.
                userScripts.append(WKUserScript(source: "if (deepscape._matches(\(patterns))) { \(source)\n}",
                                                injectionTime: .atDocumentStart, forMainFrameOnly: true, in: world))
            }
        }
        let scripts = AppScripts(world: world, userScripts: userScripts)
        cache[appDir] = (base, scripts)
        return scripts
    }

    private static func fetch(_ path: String, from base: URL) async throws -> String {
        let url = base.appendingPathComponent(path)
        let (data, response) = try await URLSession.shared.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let source = String(data: data, encoding: .utf8) else {
            throw OwnedSurfaceError.scriptUnavailable(path)
        }
        return source
    }
}
