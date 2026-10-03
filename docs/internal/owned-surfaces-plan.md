# App-Owned Surfaces — Implementation Plan

Status: **phases 1–2 implemented** (awaiting testing); phase 3 planned. Test app: `app/surfaces-demo`.

## Goal

Let a plugin app's page **own Deepscape browser panes** and **script them**. An `<iframe>` can't
cover this: many sites refuse to be framed (`X-Frame-Options`, `frame-ancestors`), and a
cross-origin frame can't be scripted by its parent. An owned pane is a full Deepscape `WebView`
— ad blocking, the browsing profile's logins, media state, link routing — that the app drives
through scripts it injects, much like a browser extension's content scripts.

Fetching cross-origin *data* is out of scope: a plugin's backend is native and already has no
CORS. This is about driving a live third-party page — playing media, staying signed in, reading
and acting on its DOM.

## Model

An owned pane is in one of two states, and switching never reloads it (playback continues):

- **Hidden** — not on screen, but loaded and running: it plays media and runs its scripts.
- **Shown** — a real Deepscape pane, placed beside its owner's tab the way named targets are
  (`WindowController.placeNewTab`). Closing its tab or window returns it to hidden rather than
  destroying it. Which state a pane is in follows from the windows' tab trees.

Owned panes use the browsing profile's data store. There's no per-app data store option.

There is no placement inside the app's page (a native view laid over a DOM element): CSS
transforms, clipping and layering can't apply to a native view, so the app renders its own UI
(thumbnails, controls) and shows the live page as a pane when the user wants to see it.

## Manifest

```json
"surfaces": {
  "contentScripts": [
    { "match": ["*.example.com", "media.example.org"], "inject": ["surfaces/control.js"] }
  ]
}
```

- Only an app that declares `surfaces` gets the page API.
- `match` lists host patterns (host only for now; path patterns can come later). The union of
  all `match` lists is the app's host list: the user approves it on the app's first use, like
  an extension's permissions.
- `inject` paths resolve against the app's root, `http://127.0.0.1:<port>/<token>/` — the same
  `<base>` runtime properties use. The app serves them like any embedded asset, so they stay in
  the Go binary like the rest of its frontend. Not page-relative: the page URL carries the tab
  session, and an owned pane outlives page loads.
- Scripts are chosen by the manifest, never per call: a page can't inject anything that wasn't
  declared and approved.
- Main frame only for now.

## Page API

Available only in the main frame of the app's own token-gated origin.

```js
const p = await deepscape.surfaces.open({ key: 'player-1', url });
await deepscape.surfaces.get('player-1');   // the pane, or null; list() gives them all
p.show({ split: 'right' });   // or { window: true }, or a tab by default; focus: true takes the keyboard
p.focus();                    // brings a shown pane to the front
p.hide();
p.navigate(url);
p.reload();
p.close();

await p.call('play', { volume: 0.5 });   // command → reply
p.on('message', m => { … });             // event from the injected script
p.on('load' | 'shown' | 'hidden' | 'closed', …);
```

- `key` is stable: a page that reloads (e.g. through the `location.replace` args handler) gets
  its existing panes back with `open`, `get` or `list`, and the pane keeps playing.

## Communication

```
host page (plugin origin)        Deepscape                  owned pane (app's content world)
p.call('play', args)     ──▶   callAsyncJavaScript   ──▶   deepscape.handle('play', fn)
        ◀── promise resolves with fn's return value, or rejects with its error ──
p.on('message', fn)      ◀──   message handler       ◀──   deepscape.post(msg)
```

- **Commands** (page → pane) are request/reply. Args and results are JSON; a returned promise is
  awaited. A name with no handler rejects, and so does a call made while the pane is loading —
  the page waits for `load` or an app-defined ready message.
- **Events** (pane → page) are fire-and-forget through `deepscape.post`.
- **Lifecycle events** from Deepscape on the same handle: `load` (each page load, with its URL),
  `shown`, `hidden`, `closed`.

Injected script side:

```js
deepscape.handle('play', ({ volume }) => {
  const media = document.querySelector('video, audio');
  media.volume = volume;
  return media.play();
});
document.addEventListener('playing', () => deepscape.post({ type: 'state', playing: true }), true);
```

Injected scripts run in a per-app `WKContentWorld` (the pattern of `PageFind.world`,
`HintNavigation.world`), so the page can't see or tamper with them. The `deepscape` object
there is a small runtime Deepscape installs in that world before the app's scripts — separate
from the host page's `window.deepscape`. Its message handler is registered only in that world.

## Lifecycle

- Owned panes belong to the host tab's session (its surface id), not to one page load.
- **Host tab closes** → its owned panes close, shown ones included.
- **Host page reloads and doesn't reclaim a key** within a grace period → that pane closes.
- Owned panes feed the host tab's media state (speaker icon, mute), and tab suspension must spare
  a host whose owned panes are playing (verify how suspension treats a playing tab today).
- Owned panes aren't persisted as their own state; the app rebuilds them from its args after a
  relaunch. A shown pane is saved with the session like any tab, and restores as an ordinary
  browser tab the app doesn't own.

### App restart (rebuilt binary)

No hot-swapping of scripts into live pages — a restart reloads everything, which stops playback;
acceptable, since it only happens during development:

1. The app restarts on a new port and token.
2. Deepscape fetches the `inject` scripts from the new instance and replaces the world's user
   scripts (`removeAllUserScripts(from:)`, then add).
3. It reloads every owned pane of that app, so each page runs only the new scripts.
4. The host page follows its app to the new instance (`AppPage.followInstance`) and reclaims its
   panes with `open({ key })`.

This is driven natively, not by the page calling `p.reload()`: the old host page's server is
gone by then.

## Where the code goes

All under `Deepscape/OwnedSurfaces/`, plus the two scripts in `resources/injected-scripts/`
(`owned-surfaces` for the host page, `owned-surface-runtime` for the pane):

- `OwnedPanes` — one app page's panes, by key, held by its `AppPage` (only a tab's page of an
  app that declares `surfaces` gets one, and with it the page API): opening, keyed reclaim, the
  reclaim window, and event delivery to the page.
- `OwnedPane` — one pane: a browser surface registered live in `SurfaceRegistry`
  (`registerLiveBrowserSurface`) but referenced by no window while hidden; show/hide/focus,
  `call`, and the pane runtime's messages.
- `OwnedPaneParking` — where a hidden pane's view waits: a zero-size, clipping lot at the back
  of its owner's window, where WebKit still treats the page as visible. Out of every window,
  WebKit loads no media for it; in a window off screen, it suspends the page's media
  buffering soon after the page loads.
- `OwnedSurfacesBridge` — the host page's message handler, beside `NamedTargetBridge`
  (`DeepscapeBridge` is limited to `deepscape:` pages).
- `OwnedSurfaceScripts` — the per-app content world and the fetched, host-fenced user scripts.
- `OwnedSurfaceApproval` — the host-list prompt (`MessageSheet`), stored in `PermissionStore`.
- `AppSurfaces` — the manifest field, parsed by `PluginManager`.
- A shown pane's tab leaves its window through `closeTab(…, replacingLastTab: false)`.
- In `SurfaceRegistry`, two generic hooks the registry doesn't tie to this feature:
  `keepAlive(_:with:)` / `endKeepAlive` hold a surface alive whether or not a window has it
  (`closeView` passes over it, GC never reaps it, its media follows its owner's), and
  `observeWindowReferences` reports the surfaces the windows hold, from which each pane derives
  its shown/hidden events.

## Phases

1. Hidden owned panes, injected scripts, commands/events, keyed reclaim, host approval.
2. Show/hide and focus, including closes that return a pane to hidden.
3. Media state and suspension hooks; the restart flow.

## Documentation

- `docs/plugin-apps.md`: the `surfaces` manifest field.
- A new user-facing page under `docs/webapi/` on app-owned surfaces: the model, the manifest
  declaration, the page API, the injected script's `deepscape` runtime, lifecycle — with a
  complete worked example (manifest entry, injected script, host page code). Keep it generic:
  no real sites or services in the text or the example (use `example.com`-style
  hosts and a generic media page).
