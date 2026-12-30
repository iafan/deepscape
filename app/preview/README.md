# Preview

Previews a file in a Deepscape tab and live-reloads it when the file, or a file its `watch` globs match, changes. All in the Deepscape theme (`deepscape://theme.css`, `deepscape://default.css`):

- **Markdown** (`.md`) is rendered with marked — GitHub-flavored, with syntax highlighting, frontmatter tables, ASCII trees and Mermaid flowcharts. Its image paths resolve as on GitHub: one starting with `/` from the tab's `root` arg (default: the file's folder), any other from the file's folder, with `../` reaching up to the root and no further. The images load through `<uuid>/@root/<path>`, and the tab serves no file outside its root.
- **HTML** is shown as is, and a **PDF** in WebKit's viewer. Both load from `<uuid>/@root/<path>`, so an HTML file's relative paths resolve from its folder, with `../` reaching up to the root.
- **Images** (PNG, JPEG, GIF, WebP, SVG, HEIC, AVIF, …) are fitted to the pane.
- **Video** (MP4, M4V, MOV, WebM) and **audio** (MP3, M4A, AAC, WAV, FLAC, AIFF, Ogg, Opus) play in WebKit's player, and a live reload keeps the position.
- **Any other text file** is shown as source with line numbers, highlighted by highlight.js in the language its extension names. A file over 4 MB shows its first 4 MB; one over 500 KB isn't highlighted.
- **A binary file** — one whose first 8 KB hold a NUL byte — shows its size.

The Go server embeds the compiled views (`frontend/`) into a single binary. `kinds.go` decides how a file is shown, `pages.go` builds its page, and the frontend view the page names fills it in (`frontend/src/main.ts`).

## Build

```
cd frontend && npm install && npm run build && cd .. && go build -o dist/ds-preview .
```
