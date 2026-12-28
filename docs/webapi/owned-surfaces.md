# App-Owned Surfaces

A [plugin app](plugin-apps.md)'s page can own browser panes and script them. An owned pane
is a full Deepscape browser — ad blocking, and the sign-ins of the profile its tab belongs to —
that the app's page opens, drives and listens to. It reaches what an `<iframe>` can't: a site
that refuses to be framed, and a site's page the app needs to script — play its media, read its
content, act on it.

An owned pane opens hidden: it isn't on screen, but it loads, runs scripts and plays media like
a page in a tab. The app can show it beside its own tab — as a tab, a split pane or a window —
and hide it again, and the page never reloads in between, so playback carries on. When the user
closes a shown pane's tab or window, the pane goes back to hidden rather than closing.

## Declaring surfaces

An app opts in with `surfaces` in its manifest. Each content script entry names the hosts it
runs on and the scripts it injects there:

```json
{
    "name": "player",
    "command": "./ds-player",
    "surfaces": {
        "contentScripts": [
            { "match": ["media.example.com", "*.example.org"], "inject": ["surfaces/control.js"] }
        ]
    }
}
```

| Field | Description |
|-------|-------------|
| `match` | Host patterns. `example.com` matches that host; `*.example.com` matches it and every subdomain. |
| `inject` | Scripts to inject into an owned pane's pages on those hosts, as paths under the app's root (`http://127.0.0.1:<port>/<token>/`). The app serves them like its other assets. |

Before the app opens its first pane, Deepscape asks the user to allow it, listing the hosts
its content scripts run on. An app that later adds a host asks again.

## The content script

Injected scripts run at the start of each page load on a matching host, in the page's main
frame, in a world of their own: the page can't see them or their variables, and they can't
see the page's. They share its DOM. A `deepscape` object connects them to the app's page:

| Member | Description |
|--------|-------------|
| `deepscape.handle(name, fn)` | Answers the app page's `call(name, args)` with `fn(args)`. A returned promise is awaited. |
| `deepscape.post(message)` | Sends `message` to the app page's `message` listeners. |

Arguments, results and messages are anything JSON can hold.

```js
// surfaces/control.js
const media = () => document.querySelector('video, audio');

deepscape.handle('play', async ({ volume }) => {
  const m = media();
  m.volume = volume;
  await m.play();
  return { paused: m.paused };
});

deepscape.handle('pause', () => { media().pause(); });

// Media events don't bubble, so listen in the capture phase.
document.addEventListener('playing', () => deepscape.post({ type: 'state', playing: true }), true);
document.addEventListener('pause', () => deepscape.post({ type: 'state', playing: false }), true);
```

## The app page

The app's page opens panes with `window.deepscape.surfaces.open`:

```js
const pane = await deepscape.surfaces.open({ key: 'player', url: 'https://media.example.com/live' });

pane.on('load', () => pane.call('play', { volume: 0.5 }));
pane.on('message', (m) => { if (m.type === 'state') showPlaying(m.playing); });

pauseButton.onclick = () => pane.call('pause');
watchButton.onclick = () => pane.show({ split: 'right' });
```

| Member | Description |
|--------|-------------|
| `surfaces.open({ key, url })` | Opens the pane named `key` on `url`, hidden, resolving with its handle. If the page already owns a pane by that name, resolves with it as it is, and `url` is ignored. |
| `surfaces.get(key)` | Resolves with the page's pane named `key`, or `null` when it has none. |
| `surfaces.list()` | Resolves with all of the page's panes, ordered by key. |
| `pane.call(name, args)` | Runs the content script's `name` handler, resolving with its result. Rejects when the pane's page has no such handler — while it loads, or on a host no content script matches. |
| `pane.on(type, fn)` / `pane.off(type, fn)` | Listens for the pane's events (below). |
| `pane.show(options)` | Shows the pane beside the app's tab: `{ split: 'right' }` (or `'left'`, `'above'`, `'below'`) splits the app's tab, or its group when that tab is alone and unnamed, `{ window: true }` opens a window, and with neither it opens as a tab next to the app's. Add `focus: true` to give it the keyboard. A pane already shown stays where it is. |
| `pane.focus()` | Brings a shown pane to the front — selects its tab and activates its window — and gives it the keyboard. Rejects when the pane is hidden. |
| `pane.hide()` | Takes the pane off screen, wherever it is; it keeps running. |
| `pane.navigate(url)` | Loads another page in the pane. |
| `pane.reload()` | Reloads the pane's page. |
| `pane.close()` | Closes the pane. |
| `pane.key`, `pane.url`, `pane.shown` | The pane's name, its current page, and whether it's on screen. |

| Event | Description |
|-------|-------------|
| `message` | The content script posted a message; the listener gets the message. |
| `load` | The pane started loading a page, and its content scripts have run; the listener gets `{ url }`. |
| `shown` | The pane came on screen. |
| `hidden` | The pane went off screen — hidden by the app, or its tab or window closed by the user. |
| `closed` | The pane closed. |

Panes load `http` and `https` pages only.

## Lifecycle

A pane belongs to its app tab, not to one load of the app's page. When the page reloads — for
instance to apply new arguments — its panes keep running, and the new page gets them back with
`open`, `get` or `list`. Panes the new page doesn't get back within a few seconds close.

All of a tab's panes close when the tab closes or is suspended, and they go quiet with it while
a closed tab can still be brought back with Undo.

`window.deepscape.surfaces` exists only on the page of an app that declares `surfaces`, in a
tab; a [wallpaper](plugin-apps.md#running-as-a-wallpaper) doesn't get it.
