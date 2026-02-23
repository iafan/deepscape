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
| Cmd+Z | Undo |
| Cmd+Shift+Z | Redo |

### Task list items

| Shortcut | Action |
|---|---|
| Cmd+Enter | Toggle checked/unchecked |
| Cmd+Up | Move item up |
| Cmd+Down | Move item down |
