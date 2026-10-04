# Preview

Previews an HTML or Markdown file in a Deepscape tab and live-reloads it when the file, or a file its `watch` globs match, changes. HTML is shown as is; Markdown is rendered with marked — GitHub-flavored, with syntax highlighting, frontmatter tables, ASCII trees and Mermaid flowcharts — and styled by the Deepscape theme (`deepscape://theme.css`, `deepscape://default.css`). The Go server embeds the compiled renderer into a single binary.

## Build

```
cd frontend && npm install && npm run build && cd .. && go build -o dist/ds-preview .
```
