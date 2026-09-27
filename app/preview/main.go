package main

import (
	"fmt"
	"html"
	"net/http"
	"os"
	"path/filepath"
	"strings"

	"github.com/iafan/deepscape-pluginkit"
	"github.com/iafan/deepscape-pluginkit/watch"
)

// server holds all state for the preview app. A tab's `file` arg is the file
// it previews, and its `watch` arg lists globs, relative to that file's folder,
// of further files whose changes reload the preview. The folders of the open
// tabs' files are watched.
type server struct {
	token   string
	tabs    *pluginkit.ArgsStore
	watcher *watch.Dirs
}

func newServer(tok string) *server {
	s := &server{token: tok}
	s.watcher = watch.NewDirs(s.notifyBatch)
	s.tabs = pluginkit.NewArgsStore(s.watchTabs)
	return s
}

// watchTabs watches the folder of every open tab's file.
func (s *server) watchTabs(all map[string]map[string]string) {
	dirs := make([]string, 0, len(all))
	for _, args := range all {
		dirs = append(dirs, filepath.Dir(args["file"]))
	}
	s.watcher.Set(dirs)
}

// notifyBatch tells each tab whose preview depends on one of the changed files
// to refetch it.
func (s *server) notifyBatch(paths []string) {
	for uuid, args := range s.tabs.All() {
		for _, p := range paths {
			if shouldReload(args, p) {
				pluginkit.TabMessage(uuid, map[string]string{"type": "fetch", "url": "raw"})
				break // one reload per tab per batch
			}
		}
	}
}

// shouldReload reports whether a change to `changedPath` affects the preview
// of a tab with `args`: the previewed file itself, or a file its `watch` globs
// match.
func shouldReload(args map[string]string, changedPath string) bool {
	filePath := args["file"]
	if filePath == changedPath {
		return true
	}
	rel, err := filepath.Rel(filepath.Dir(filePath), changedPath)
	if err != nil {
		return false
	}
	for _, pattern := range watchPatterns(args) {
		if matched, _ := filepath.Match(pattern, rel); matched {
			return true
		}
	}
	return false
}

// watchPatterns parses a tab's `watch` arg (comma-separated globs).
func watchPatterns(args map[string]string) []string {
	var patterns []string
	for _, p := range strings.Split(args["watch"], ",") {
		if p = strings.TrimSpace(p); p != "" {
			patterns = append(patterns, p)
		}
	}
	return patterns
}

// filePath returns the file a tab previews; false when the tab isn't open.
func (s *server) filePath(uuid string) (string, bool) {
	args, ok := s.tabs.Args(uuid)
	return args["file"], ok
}

func renderMarkdown(filePath string) (string, error) {
	data, err := os.ReadFile(filePath)
	if err != nil {
		return "", err
	}
	return html.EscapeString(string(data)), nil
}

func renderPage(content, filePath string) string {
	title := filepath.Base(filePath)
	return fmt.Sprintf(`<!DOCTYPE html>
<html>
<head>
<meta charset="utf-8">
<title>%s</title>
<link rel="stylesheet" href="deepscape://theme.css">
<link rel="stylesheet" href="deepscape://default.css">
<style>
* { margin: 0; padding: 0; box-sizing: border-box; }
body { background: var(--deepscape-bg); color: var(--deepscape-fg); }
pre {
  font-family: 'JetBrains Mono', monospace;
  font-size: 13px;
  line-height: 1.5;
  padding: 16px;
  white-space: pre-wrap;
  word-wrap: break-word;
}
</style>
</head>
<body>
<pre id="content">%s</pre>
<script>
window.addEventListener('message', function(e) {
  // The tab's args changed: reload on them (see pluginkit.ArgsChanged).
  if (e.data && e.data.type === 'args') { location.replace('?' + e.data.query); return; }
  if (e.data && e.data.type === 'fetch' && e.data.url) {
    fetch(e.data.url).then(r => r.text()).then(t => {
      document.getElementById("content").innerHTML = t;
    });
  }
});
</script>
</body>
</html>`, html.EscapeString(title), content)
}

func renderHTMLPage(filePath string) string {
	title := filepath.Base(filePath)
	return fmt.Sprintf(`<!DOCTYPE html>
<html>
<head>
<meta charset="utf-8">
<title>%s</title>
<style>
* { margin: 0; padding: 0; box-sizing: border-box; }
body { width: 100vw; height: 100vh; overflow: hidden; background: transparent; }
iframe {
  position: absolute; top: 0; left: 0;
  width: 100%%; height: 100%%;
  border: none; background: transparent; color-scheme: normal;
}
.hidden { visibility: hidden; }
</style>
</head>
<body>
<iframe id="f0" src="raw"></iframe>
<iframe id="f1" class="hidden"></iframe>
<script>
(function() {
  var frames = [document.getElementById("f0"), document.getElementById("f1")];
  var active = 0;
  var loading = false;

  window.addEventListener('message', function(e) {
    // The tab's args changed: reload on them (see pluginkit.ArgsChanged).
    if (e.data && e.data.type === 'args') { location.replace('?' + e.data.query); return; }
    if (!(e.data && e.data.type === 'fetch' && e.data.url)) return;
    if (loading) return;
    loading = true;
    var next = 1 - active;
    var nextFrame = frames[next];
    nextFrame.onload = function() {
      nextFrame.onload = null;
      try {
        var oldDoc = frames[active].contentDocument.documentElement;
        var newDoc = nextFrame.contentDocument.documentElement;
        newDoc.scrollTop = oldDoc.scrollTop;
        newDoc.scrollLeft = oldDoc.scrollLeft;
      } catch(e) {}
      frames[active].classList.add("hidden");
      nextFrame.classList.remove("hidden");
      active = next;
      loading = false;
    };
    var url = e.data.url;
    if (nextFrame.contentWindow && nextFrame.contentWindow.location.pathname.endsWith("/" + url)) {
      nextFrame.contentWindow.location.reload();
    } else {
      nextFrame.src = url;
    }
  });
})();
</script>
</body>
</html>`, html.EscapeString(title))
}

func renderUnsupported(filePath string) string {
	ext := filepath.Ext(filePath)
	if ext == "" {
		ext = "(no extension)"
	}
	title := filepath.Base(filePath)
	return fmt.Sprintf(`<!DOCTYPE html>
<html>
<head>
<meta charset="utf-8">
<title>%s</title>
<link rel="stylesheet" href="deepscape://theme.css">
<link rel="stylesheet" href="deepscape://default.css">
<style>
* { margin: 0; padding: 0; box-sizing: border-box; }
body {
  background: var(--deepscape-bg);
  color: var(--deepscape-text-secondary);
  display: flex;
  align-items: center;
  justify-content: center;
  height: 100vh;
  font-family: 'JetBrains Mono', monospace;
  font-size: 13px;
}
</style>
</head>
<body>
<div>Preview not supported for %s files</div>
</body>
</html>`, html.EscapeString(title), html.EscapeString(ext))
}

func (s *server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	uuid, sub, ok := pluginkit.SplitPath(r, s.token)
	if !ok {
		http.NotFound(w, r)
		return
	}

	switch sub {
	case "", "/":
		s.handlePage(w, r, uuid)
	case "raw":
		s.handleRaw(w, r, uuid)
	default:
		s.handleFile(w, r, uuid, sub)
	}
}

func (s *server) handlePage(w http.ResponseWriter, r *http.Request, uuid string) {
	args := pluginkit.QueryArgs(r)
	filePath := args["file"]
	if filePath == "" {
		http.Error(w, "missing file param", http.StatusBadRequest)
		return
	}

	w.Header().Set("Content-Type", "text/html; charset=utf-8")

	if !isSupportedExt(filePath) {
		fmt.Fprint(w, renderUnsupported(filePath))
		return
	}

	s.tabs.Set(uuid, args)

	if isHTMLFile(filePath) {
		fmt.Fprint(w, renderHTMLPage(filePath))
		return
	}

	content, err := renderMarkdown(filePath)
	if err != nil {
		http.Error(w, err.Error(), http.StatusInternalServerError)
		return
	}

	fmt.Fprint(w, renderPage(content, filePath))
}

func (s *server) handleRaw(w http.ResponseWriter, r *http.Request, uuid string) {
	filePath, ok := s.filePath(uuid)
	if !ok {
		http.NotFound(w, r)
		return
	}

	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.Header().Set("Cache-Control", "no-store")

	if isHTMLFile(filePath) {
		data, err := os.ReadFile(filePath)
		if err != nil {
			http.Error(w, err.Error(), http.StatusInternalServerError)
			return
		}
		fmt.Fprint(w, string(data))
		return
	}

	content, err := renderMarkdown(filePath)
	if err != nil {
		http.Error(w, err.Error(), http.StatusInternalServerError)
		return
	}
	fmt.Fprint(w, content)
}

func (s *server) handleFile(w http.ResponseWriter, r *http.Request, uuid, sub string) {
	filePath, ok := s.filePath(uuid)
	if !ok {
		http.NotFound(w, r)
		return
	}

	// Resolve the requested path relative to the HTML file's directory.
	baseDir := filepath.Dir(filePath)
	requested := filepath.Join(baseDir, sub)

	// Path traversal protection: ensure resolved path is under baseDir.
	absRequested, err := filepath.Abs(requested)
	if err != nil {
		http.NotFound(w, r)
		return
	}
	absBase, err := filepath.Abs(baseDir)
	if err != nil {
		http.NotFound(w, r)
		return
	}
	if !strings.HasPrefix(absRequested, absBase+string(filepath.Separator)) {
		http.NotFound(w, r)
		return
	}

	w.Header().Set("Cache-Control", "no-store")
	http.ServeFile(w, r, absRequested)
}

func isMarkdownFile(path string) bool {
	return strings.EqualFold(filepath.Ext(path), ".md")
}

func isHTMLFile(path string) bool {
	ext := strings.ToLower(filepath.Ext(path))
	return ext == ".html" || ext == ".htm"
}

func isSupportedExt(path string) bool {
	return isMarkdownFile(path) || isHTMLFile(path)
}

func main() {
	pluginkit.Run(func(token string) (http.Handler, pluginkit.Hooks) {
		srv := newServer(token)
		return srv, pluginkit.Hooks{OnClose: srv.tabs.Remove}
	})
}
