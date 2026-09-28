# Hacker News

A Deepscape plugin app for reading Hacker News across panes. The tab shows a feed; clicking a story opens its discussion in a pane beside the list and the article it links to in a third, and later clicks load into those same panes. It's built on Deepscape's named targets (`docs/webapi/named-targets.md`), so the panes are real tabs — any site loads, with no `<iframe>` restrictions — and can be moved to another window or display without losing the link.

## Build

```
cd app/hackernews && go build -o dist/ds-hackernews .
```

The pages (`web/`) are embedded into the binary, so rebuild after changing them. `dist/` is symlinked from `~/.deepscape/apps/hackernews`.

## Args

| Key      | Values | Description |
|----------|--------|-------------|
| `feed`   | `top` (default), `new`, `best`, `ask`, `show` | The feed the list shows. The feed buttons in the page save it. |
| `layout` | `stacked` (default), `columns` | Where a story's panes open the first time: the discussion right of the list, and the article under it (`stacked`) or right of it (`columns`). |
| `view`   | `list` (default), `discussion` | `discussion` shows the story `item`'s comments; the list opens its discussion pane this way. |
| `item`   | story id | The story a discussion shows. |

## How it works

- `<uuid>/?<args>` serves the page for the tab's view. A click in the list calls `window.open` twice: `deepscape://app/hackernews/?view=discussion&item=<id>` into the target `discussion`, then the article URL into `article`, placed with `x-deepscape-of=discussion`. A story without a URL (Ask HN) opens only its discussion. Links in a discussion open into `article` too.
- The backend fetches feeds from the official API (`hacker-news.firebaseio.com`) and each discussion's whole comment tree from Algolia's mirror (`hn.algolia.com`), caching both briefly. Comment HTML is rebuilt from an allow-list of HN's own formatting before it's shown.
- Pages are built from their args. The list takes another feed, and a discussion pane another story, in place — the content on screen dims until the new one replaces it — and writes the new args into its own URL; any other change of args reloads the page. Sessions are keyed by surface UUID and rebuilt from the page URL on every load, so the app keeps no per-tab state of its own; it reports `idle` once the last tab closes.

## Keys (list)

`j`/`k` or ↓/↑ select a story, Enter or `o` opens it, `r` reloads the feed.
