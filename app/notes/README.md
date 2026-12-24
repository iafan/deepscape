# Notes

A WYSIWYG markdown editor for Deepscape. Files are stored as markdown on disk and rendered using TipTap. The Go server embeds the compiled React frontend into a single binary.

## Build

```
cd frontend && npm install && npm run build && cd .. && go build -o dist/ds-notes .
```

## Keyboard Shortcuts

| Shortcut | Action |
|---|---|
| Cmd+B | Bold |
| Cmd+I | Italic |
| Cmd+E | Code (inline) |
| Cmd+Shift+X | Strikethrough |
| Cmd+Shift+7 | Ordered list |
| Cmd+Shift+8 | Bullet list |
| Cmd+Shift+9 | Task list |
| Cmd+S / Cmd+Shift+S | Save / save to another file, which becomes the tab's |
| Cmd+O | Open a file in the tab |
| Cmd+Z | Undo |
| Cmd+Shift+Z | Redo |

### Task list items

| Shortcut | Action |
|---|---|
| Cmd+Enter | Toggle checked/unchecked |
| Cmd+Up | Move item up |
| Cmd+Down | Move item down |

## Args

| Key    | Values | Description |
|--------|--------|-------------|
| `file` | path   | The Markdown file to edit, created with the first change if it doesn't exist. Without one the app gives the tab a draft, `~/.deepscape/notes/<id>.md`. |

Saving, reloading a file that something else changed, and drafts work as in every app with documents: see [app/pluginkit/document](../pluginkit/document/README.md). `frontend/src/noteTab.ts` sets that up for the page, with `NoteEditor.ts` as its view of the editor.
