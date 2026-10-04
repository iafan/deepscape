# Git Diff

A Deepscape plugin app for reviewing a repository's uncommitted changes. The tab lists the changed files; clicking one opens its diff in a pane beside the list, and later clicks reuse that pane. The pane is a named target (`docs/webapi/named-targets.md`), so it can be moved to another window without losing the link.

## Build

```
cd app/git-diff && go build -o dist/ds-git-diff .
```

The pages (`web/`) are embedded into the binary, so rebuild after changing them. `dist/` is symlinked from `~/.deepscape/apps/git-diff`.

## Args

| Key    | Description |
|--------|-------------|
| `path` | The repository folder. Defaults to the project Deepscape launched the app for. |
| `view` | `list` (default) or `diff`; the list opens its diff pane with `diff`. |
| `file` | The file a diff shows, relative to the repository's top. |
| `from` | A renamed file's previous path. |

## How it works

- The list shows every file that differs from HEAD: staged, unstaged and untracked. Each row's bubble shows the lines added and deleted, sized by how much the file changed and colored from red to green by whether deletions or additions prevail.
- The diff pane shows the file's diff in the theme's terminal font, with added and deleted lines highlighted.
- The repository folder is watched, so both panes update in place as files change, are staged or committed.

## Keys (list)

The list is a `<ds-nav-list>` (`docs/webapi/ui-components.md`). `j`/`k` or ↓/↑ select a file, `g`/`G` or Home/End jump to the first or last, Enter or `o` opens its diff, `r` reloads. Clicking the totals in either pane's bar reloads that pane.
