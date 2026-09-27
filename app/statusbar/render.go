package main

import (
	"fmt"
	"strings"

	"github.com/iafan/deepscape-statusbar/widgets"
)

func renderWidgets(ws []widgets.Widget, ctx widgets.RenderContext) string {
	var buf strings.Builder
	for _, w := range ws {
		buf.WriteString(w.Render(ctx))
	}
	return buf.String()
}

func renderPage(inner, font, fontSize string) string {
	return fmt.Sprintf(`<!DOCTYPE html>
<html>
<head>
<meta charset="utf-8">
<title>Statusbar</title>
<link rel="stylesheet" href="deepscape://theme.css">
<link rel="stylesheet" href="deepscape://default.css">
<style>
* { margin: 0; padding: 0; box-sizing: border-box; }
html, body { height: 100%%; overflow: hidden; }
body {
  font-family: %s;
  font-size: %spx;
  -webkit-font-smoothing: antialiased;
  cursor: default;
  user-select: none;
  -webkit-user-select: none;
}
.selectable {
  user-select: text;
  -webkit-user-select: text;
}
#bar {
  display: flex;
  align-items: center;
  height: 100%%;
  padding: 0 8px;
}
.w {
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
</style>
</head>
<body>
<div id="bar">%s</div>
<script>
window.addEventListener('message', function(e) {
  // The tab's args changed: reload on them (see argsMessage in main.go).
  if (e.data && e.data.type === 'args') { location.replace('?' + e.data.query); return; }
  if (e.data && e.data.type === 'fetch' && e.data.url) {
    fetch(e.data.url).then(function(r) { return r.text(); }).then(function(t) {
      document.getElementById('bar').innerHTML = t;
    });
  }
});
</script>
</body>
</html>`, font, fontSize, inner)
}
