# Git Diff

A Deepscape plugin app for reviewing a repository's uncommitted changes across two panes. The tab lists the files that differ from HEAD; clicking one opens its diff in a pane beside the list, and later clicks load into that same pane. The pane is a Deepscape named target (`docs/webapi/named-targets.md`), so it's a real tab that can be moved to another window or display without losing the link.

## Build

```
cd app/git-diff && go build -o dist/ds-git-diff .
```

The pages (`web/`) are embedded into the binary, so rebuild after changing them. `dist/` is symlinked from `~/.deepscape/apps/git-diff`.

## Args

| Key    | Values | Description |
|--------|--------|-------------|
| `path` | folder | The repository (or any folder inside it) the list shows. Defaults to the project Deepscape launched the app for. |
| `view` | `list` (default), `diff` | `diff` shows the diff of `file`; the list opens its diff pane this way. |
| `file` | path   | The file a diff shows, relative to the top of the repository. |
| `from` | path   | A renamed file's path in HEAD, so its diff pairs the two. |

## How it works

- The list shows every file that differs from HEAD — staged or not, and untracked files — from `git status` and `git diff HEAD --numstat` (against the empty tree before the first commit). A click calls `window.open` with `deepscape://app/git-diff/?view=diff&path=…&file=…` into the target `diff`, split right of the list.
- Each row's bubble holds the file's added and deleted line counts, `+N` over `−M`, leaving out a count that is zero. Its size follows the two counts together, on a square-root scale against the most changed file in the list; its color runs from red (only deletions) to green (only additions) by the share of its lines that are additions, mixed in OKLCH, from the theme's terminal red and green. A binary file's bubble is a neutral `bin`. The file showing in the diff pane keeps a bar at its row's left edge.
- The diff pane shows `git diff HEAD` of the file (`git diff --no-index` against nothing for an untracked one) in the theme's terminal font, size and line height: added and deleted lines tinted green and red, each with its old and new line numbers.
- The repository folder is watched (`pluginkit/watch`). A change to the work tree, the index, HEAD or the refs tells every tab on that repository to refetch, so both panes follow edits, staging, commits and checkouts; the list keeps its selection and the diff its scroll position. Git runs with optional locks off, so reading the status never rewrites the index it watches.
- The list takes another repository, and the diff pane another file, in place; any other change of args reloads the page. Sessions are keyed by surface UUID and rebuilt from the page URL on every load, so the app keeps no per-tab state of its own; it reports `idle` once the last tab closes.

## Keys (list)

`j`/`k` or ↓/↑ select a file, Enter or `o` opens its diff, `r` reloads. In either pane, clicking the totals at the right of the bar reloads it too.
