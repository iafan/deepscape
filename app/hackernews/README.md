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
- Each row's bubble shows the story's comment count. Its size follows the count on a square-root scale against the busiest story in the list; its color is the theme's text color (the selection's on a selected row), whose opacity, once `api/last-comment` answers, runs from 100% (a comment within the last minute) to 30% (quiet for 12 hours), on a log scale of time; the count is in the background color, as if cut out of it. The time comes from the story's newest comment on Algolia (one small request per story, so each bubble colors as its answer arrives), or its posting when it has none. The open story — the one in the other panes — keeps a bar at its row's left edge, in the selection color (the selection's text color while the row is selected), and while another row is selected its bubble is solid in the selection colors.
- In a discussion, each comment has a smaller bubble before its toggle, for its thread — the comment and every reply under it, the count a collapsed thread shows — faded by the thread's newest comment on the same scale. Under 10 comments it's a bare dot, from a bullet for a lone comment to its largest at 9; from 10 it holds the count, sized on a square-root scale against the busiest thread in the discussion.
- Pages are built from their args. The list takes another feed, and a discussion pane another story, in place — the content on screen dims until the new one replaces it — and writes the new args into its own URL; any other change of args reloads the page. Sessions are keyed by surface UUID and rebuilt from the page URL on every load, so the app keeps no per-tab state of its own; it reports `idle` once the last tab closes.

## Keys (list)

The list is a `<ds-nav-list>` (`docs/webapi/ui-components.md`). `j`/`k` or ↓/↑ select a story, `g`/`G` or Home/End jump to the first or last, Enter or `o` opens it, `r`, or clicking the current feed, reloads it. A list last loaded over 10 minutes ago also refreshes by itself when it's activated — its tab selected or its pane clicked into — reloading the pages already shown and keeping the selection and the scroll position, while the stories under them are still in the feed. The last row, More, is selected and opened the same way, and loads the next page.
