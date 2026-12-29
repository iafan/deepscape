//
//  SurfaceRegistry+Entry.swift
//  Deepscape
//
//  The record `SurfaceRegistry` keeps per surface: everything the app holds for one surface
//  outside its tab model — its live view and page, and the transient state that must outlive
//  them. One record per surface, rather than a map per field, so dropping a surface is one
//  removal and a new field can't be forgotten by one of the teardown paths.
//

import AppKit

extension SurfaceRegistry {
    /// One surface's registry state, grouped by how long each part lives:
    /// - `host` — the registered view, from `TabViewStore.view(for:)` until `removeView`.
    /// - the page fields — torn down together by `tearDownPage` (recycle, suspend) while the
    ///   host stays, so the page can be rebuilt in place.
    /// - the surface fields — kept until the surface itself is reaped, across recycle,
    ///   suspend and moves between windows.
    ///
    /// Mutated only through `SurfaceRegistry.update`, which drops an entry once it is empty,
    /// so a record exists only while it holds something.
    struct Entry {
        // MARK: Host

        /// The registered view and the `Surface` it was built or last updated from. Paired so
        /// a cached surface can't outlive its view, or a view lack the surface it shows.
        var host: Host?

        // MARK: Page

        /// A web-backed surface's coordinator (a browser tab's, or a plugin tab's page).
        var coordinator: WebView.Coordinator?
        /// An open plugin app page — a plugin tab's, or a toolbar wallpaper's, which has no
        /// host. A plugin's backing instance is shared app-wide, so a page must be reachable
        /// for its tab messages regardless of which window shows it. `AppPage` registers
        /// itself while open.
        var appPage: AppPage?
        /// Live match info of an in-progress find (web page or terminal).
        var search: SearchState?

        // MARK: Surface

        /// The surface's lifecycle beyond "live and referenced" (see `SurfaceLifecycle`).
        var lifecycle: SurfaceLifecycle = .open
        /// Session state (`WKWebView.interactionState`: scroll, form fields, back/forward list)
        /// of a browser surface torn down by recycle or suspend, consumed when its web view is
        /// rebuilt. App-level rather than per window, so a suspended tab moved to another
        /// window still wakes where it was.
        var restoreState: Any?
        /// A browser tab's address field editing state, so an edit in progress survives the URL
        /// bar being rebuilt (switching tabs, moving windows). Created when the tab first shows
        /// its bar, or when text is pasted into the blank tab it's made from.
        var addressField: AddressFieldModel?

        /// Whether the entry holds nothing, so `update` can drop it. Lists every field: a
        /// field left out here would be lost whenever the others are empty.
        var isEmpty: Bool {
            guard case .open = lifecycle else { return false }
            return host == nil && coordinator == nil && appPage == nil && search == nil
                && restoreState == nil && addressField == nil
        }
    }

    struct Host {
        /// The surface's `SurfaceHostView` (a `WebHostView`, `TerminalHostView` or
        /// `NewTabHostView`), or a blank view for a detached tab's placeholder, which the
        /// pane draws itself.
        var view: NSView
        /// The `Surface` the view was created or last updated from — what `updateView`
        /// diffs a changed tab against.
        var surface: Surface
    }

    struct SearchState {
        var total: Int?
        var selected: Int?
        /// The search stopped at `total` matches; there are more (see the find script's
        /// `MAX_MATCHES`).
        var capped = false
    }
}
