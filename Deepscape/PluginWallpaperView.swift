//
//  PluginWallpaperView.swift
//  Deepscape
//
//  A plugin app running as a window's toolbar wallpaper (`PersonalizationBackground.wallpaper`):
//  its page fills the band behind a top-level tab strip, as the image fill does. Each
//  top-level pane hosts its own `AppPage` — a web view lives in one place — under a surface
//  id minted here, which names the app's session while the view lives, as a tab's surface id
//  does. What persists is the window's `AppWallpaper` args. The page takes no clicks (the tab
//  strip on top gets them) and learns it runs as a wallpaper from
//  `window.deepscape.wallpaperMode`, so it can leave out anything interactive, and which of
//  its edges lie hidden under the window's content from `wallpaperInsets`. Its web view wears
//  the window's toolbar theme, so the page's `prefers-color-scheme` (and `deepscape://theme.css`)
//  follows the window's light/dark style.
//

import SwiftUI
import WebKit

struct PluginWallpaperView: NSViewRepresentable {
    let wallpaper: AppWallpaper
    let projectDir: String?
    let appOverrides: [String: AppOverride]?
    /// Bumped when a plugin binary restarts (`WindowController.pluginReloadToken`), so the page
    /// follows its app to the new instance's port and token.
    let reloadToken: UUID
    /// How far the page reaches under the window's content on each side — the fill's bleed
    /// past the strip — so it can keep what matters in the visible part.
    let hiddenInsets: EdgeInsets
    /// The window's toolbar scheme, which the band behind the strip belongs to.
    let colorScheme: ColorScheme

    func makeCoordinator() -> WallpaperInstance { WallpaperInstance() }

    func makeNSView(context: Context) -> NSView {
        updateNSView(context.coordinator.host, context: context)
        return context.coordinator.host
    }

    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.update(wallpaper, projectDir: projectDir, appOverrides: appOverrides,
                                   reloadToken: reloadToken, hiddenInsets: hiddenInsets,
                                   colorScheme: colorScheme)
    }

    static func dismantleNSView(_ view: NSView, coordinator: WallpaperInstance) {
        coordinator.close()
    }
}

/// One wallpaper: an `AppPage` for the chosen app, behind a view that lets clicks through,
/// told by its page script that it runs as a wallpaper and which edges are hidden.
final class WallpaperInstance {
    /// Passes every click through, so the wallpaper never takes one meant for the tab strip.
    private final class InputTransparentView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    /// Tells the page it runs as a wallpaper, and which part of it is hidden: sets
    /// `window.deepscape.wallpaperMode` and `.wallpaperInsets` ({ top, right, bottom, left },
    /// in points), and the CSS variables `--deepscape-wallpaper-inset-{top,right,bottom,left}`.
    /// Run at document start, before the page's own scripts, so it survives reloads — a query
    /// arg would be dropped when the page rewrites its query from its args. The variables sit
    /// in an adopted style sheet, which a document takes before it has any element.
    private static func pageScript(_ insets: EdgeInsets) -> String {
        let (t, r, b, l) = (insets.top, insets.trailing, insets.bottom, insets.leading)
        return """
            (() => {
              window.deepscape = Object.assign(window.deepscape || {}, {
                wallpaperMode: true,
                wallpaperInsets: { top: \(t), right: \(r), bottom: \(b), left: \(l) },
              });
              const sheet = window.__deepscapeWallpaperSheet || (window.__deepscapeWallpaperSheet = new CSSStyleSheet());
              sheet.replaceSync(':root { --deepscape-wallpaper-inset-top: \(t)px; --deepscape-wallpaper-inset-right: \(r)px; --deepscape-wallpaper-inset-bottom: \(b)px; --deepscape-wallpaper-inset-left: \(l)px; }');
              if (!document.adoptedStyleSheets.includes(sheet)) document.adoptedStyleSheets = [...document.adoptedStyleSheets, sheet];
            })();
            """
    }

    let host: NSView = InputTransparentView()
    private var page: AppPage?
    private var hiddenInsets = EdgeInsets()

    func update(_ wallpaper: AppWallpaper, projectDir: String?, appOverrides: [String: AppOverride]?,
                reloadToken: UUID, hiddenInsets: EdgeInsets, colorScheme: ColorScheme) {
        defer { page?.container.applyColorScheme(colorScheme) }
        let insetsChanged = hiddenInsets != self.hiddenInsets
        self.hiddenInsets = hiddenInsets
        if let page, page.app == wallpaper.app {
            if insetsChanged, let webView = page.coordinator.wkWebView {
                // Each change adds a script that runs after the earlier ones, so the latest
                // insets win on any later load; the page already showing gets them at once.
                let source = Self.pageScript(hiddenInsets)
                webView.configuration.userContentController.addUserScript(
                    WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
                webView.evaluateJavaScript(source)
            }
            page.setArgs(wallpaper.args)
            // `reloadToken` changes after a plugin restart, re-rendering this view.
            page.followInstance()
            return
        }
        // A new app is a new session, under a surface id of its own.
        close()
        let page = AppPage(
            app: wallpaper.app, surfaceID: UUID(), args: wallpaper.args,
            projectDir: projectDir, appOverrides: appOverrides,
            extraUserScripts: [WKUserScript(source: Self.pageScript(hiddenInsets),
                                            injectionTime: .atDocumentStart, forMainFrameOnly: true)])
        page.container.frame = host.bounds
        page.container.autoresizingMask = [.width, .height]
        host.addSubview(page.container)
        self.page = page
        page.start()
    }

    func close() {
        page?.close()
        page?.container.removeFromSuperview()
        page = nil
    }
}
