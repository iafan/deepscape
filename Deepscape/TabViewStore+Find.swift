//
//  TabViewStore+Find.swift
//  Deepscape
//
//  Find in page for the find bar: starting, updating, stepping and ending a search on a
//  surface — ghostty's search on a terminal, `PageFind`'s script (or a plugin app's own
//  provider) on a web page — and reporting its match info through `onSearchMatchInfo`.
//

import WebKit

extension TabViewStore {
    func startSearch(for tab: Tab) {
        guard case .surface(let surface) = tab.pane else { return }
        let tabID = surface.id  // the store keys everything by surface id
        reg.update(tabID) { $0.search = SurfaceRegistry.SearchState() }

        if surface.app == .terminal {
            guard let container = reg.terminal(for: tabID) else { return }
            container.sendBindingAction("start_search")
            container.onSearchTotal = { [weak self] total in
                guard let self else { return }
                reg.update(tabID) { $0.search?.total = total }
                self.emitMatchInfo(for: tabID)
            }
            container.onSearchSelected = { [weak self] selected in
                guard let self else { return }
                reg.update(tabID) { $0.search?.selected = selected }
                self.emitMatchInfo(for: tabID)
            }
        }
    }

    func updateSearchQuery(for tab: Tab, query: String) {
        guard case .surface(let surface) = tab.pane else { return }
        let tabID = surface.id  // the store keys everything by surface id
        reg.update(tabID) { $0.search = SurfaceRegistry.SearchState() }

        guard !query.isEmpty else {
            emitMatchInfo(for: tabID)
            return
        }

        switch surface.app {
        case .new, .detachedPlaceholder:
            break
        case .browser, .plugin:
            webFind(surface, "find", query: query)
        case .terminal:
            guard let container = reg.terminal(for: tabID) else { return }
            container.sendBindingAction("search:\(query)")
        }
    }

    func findNext(for tab: Tab, query: String) {
        guard case .surface(let surface) = tab.pane, !query.isEmpty else { return }
        let tabID = surface.id  // the store keys everything by surface id
        switch surface.app {
        case .new, .detachedPlaceholder:
            break
        case .browser, .plugin:
            webFind(surface, "findNext")
        case .terminal:
            guard let container = reg.terminal(for: tabID) else { return }
            container.sendBindingAction("navigate_search:next")
        }
    }

    func findPrevious(for tab: Tab, query: String) {
        guard case .surface(let surface) = tab.pane, !query.isEmpty else { return }
        let tabID = surface.id  // the store keys everything by surface id
        switch surface.app {
        case .new, .detachedPlaceholder:
            break
        case .browser, .plugin:
            webFind(surface, "findPrev")
        case .terminal:
            guard let container = reg.terminal(for: tabID) else { return }
            container.sendBindingAction("navigate_search:previous")
        }
    }

    func endSearch(for tab: Tab) {
        guard case .surface(let surface) = tab.pane else { return }
        let tabID = surface.id  // the store keys everything by surface id
        reg.update(tabID) { $0.search = nil }

        switch surface.app {
        case .new, .detachedPlaceholder:
            break
        case .browser, .plugin:
            guard let webView = reg.coordinator(for: tabID)?.wkWebView else { return }
            webView.evaluateJavaScript("window.__dsFind && window.__dsFind.clear()",
                                       in: nil, in: PageFind.world)
            if case .plugin = surface.app {
                webView.evaluateJavaScript("window.deepscapeFindProvider?.clear()")
            }
        case .terminal:
            guard let container = reg.terminal(for: tabID) else { return }
            container.sendBindingAction("end_search")
            container.onSearchTotal = nil
            container.onSearchSelected = nil
        }
    }

    func useSelectionForFind(for tab: Tab, completion: @escaping (String?) -> Void) {
        guard case .surface(let surface) = tab.pane else {
            completion(nil)
            return
        }
        switch surface.app {
        case .new, .detachedPlaceholder:
            completion(nil)
        case .browser, .plugin:
            guard let coordinator = reg.coordinator(for: surface.id),
                  let webView = coordinator.wkWebView else {
                completion(nil)
                return
            }
            webView.evaluateJavaScript("window.getSelection().toString()") { result, _ in
                completion(result as? String)
            }
        case .terminal:
            guard let container = reg.terminal(for: surface.id) else {
                completion(nil)
                return
            }
            let previousCallback = container.onSearchStart
            container.onSearchStart = { needle in
                container.onSearchStart = previousCallback
                completion(needle.isEmpty ? nil : needle)
            }
            container.sendBindingAction("search_selection")
        }
    }

    /// Make a find call — `find` with `query`, `findNext` or `findPrev` — on a web surface and
    /// publish the `{total, selected, capped}` it returns. A plugin app's page may define
    /// `window.deepscapeFindProvider` for domain-specific search (docs/webapi/plugin-apps.md), which
    /// takes the call when present; every other page, and every browser page, uses
    /// `window.__dsFind` in `PageFind.world`, which also takes the theme's match colors.
    private func webFind(_ surface: Surface, _ method: String, query: String? = nil) {
        let surfaceID = surface.id
        guard let webView = reg.coordinator(for: surfaceID)?.wkWebView else { return }
        var arguments: [String: Any] = ["colors": MatchColors(for: webView).dictionary]
        if let query { arguments["query"] = query }
        let queryArg = query == nil ? "" : "query"
        let publish: ([String: Any]?) -> Void = { [weak self] dict in
            // A reply landing after the find bar closed must not revive its match info.
            guard let self, reg.entries[surfaceID]?.search != nil else { return }
            let total = dict?["total"] as? Int ?? 0
            let selected = dict?["selected"] as? Int
            reg.update(surfaceID) {
                $0.search = SurfaceRegistry.SearchState(
                    total: total, selected: total > 0 ? selected : nil,
                    capped: dict?["capped"] as? Bool ?? false)
            }
            emitMatchInfo(for: surfaceID)
        }
        let builtIn = {
            let args = query == nil ? "colors" : "query, colors"
            let js = "return window.__dsFind.\(method)(\(args));"
            webView.callAsyncJavaScript(js, arguments: arguments, in: nil,
                                        in: PageFind.world) { result in
                publish(try? result.get() as? [String: Any])
            }
        }
        guard case .plugin = surface.app else {
            builtIn()
            return
        }
        let js = "const p = window.deepscapeFindProvider; "
            + "return p ? p.\(method)(\(queryArg)) : null;"
        webView.callAsyncJavaScript(js, arguments: arguments, in: nil, in: .page) { result in
            if let dict = try? result.get() as? [String: Any] {
                publish(dict)
            } else {
                builtIn()
            }
        }
    }

    private func emitMatchInfo(for surfaceID: UUID) {
        guard let state = reg.entries[surfaceID]?.search else {
            onSearchMatchInfo?(surfaceID, nil)
            return
        }
        guard let total = state.total else {
            onSearchMatchInfo?(surfaceID, nil)
            return
        }
        if total == 0 {
            onSearchMatchInfo?(surfaceID, "Not found")
        } else if let selected = state.selected {
            let isTerminal = reg.cachedSurface(for: surfaceID)?.app == .terminal
            let display = isTerminal ? total - selected : selected + 1
            onSearchMatchInfo?(surfaceID, "\(display) of \(total)\(state.capped ? "+" : "")")
        } else {
            onSearchMatchInfo?(surfaceID, "\(total) found")
        }
    }
}
