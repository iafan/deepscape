package main

import (
	"bufio"
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"html"
	"log"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"

	fsevents "github.com/iafan/go-fsevents"
)

var (
	port  = flag.Int("port", 0, "port to listen on")
	token = flag.String("token", "", "security token")
)

// session tracks a single tab's file preview.
type session struct {
	filePath      string
	baseDir       string   // filepath.Dir(filePath)
	watchPatterns []string // glob patterns relative to baseDir
}

// server holds all state for the preview app.
type server struct {
	token       string
	sessions    map[string]*session // keyed by tab UUID
	mu          sync.Mutex
	watcher     *fsevents.Watcher
	watchedDirs map[string]bool // dirs currently watched
}

func newServer(tok string) *server {
	return &server{
		token:       tok,
		sessions:    make(map[string]*session),
		watchedDirs: make(map[string]bool),
	}
}

// updateWatcher rebuilds the FSEvents watcher when the set of watched
// directories changes. Must be called with s.mu held.
func (s *server) updateWatcher() {
	// Collect unique baseDirs from all sessions.
	dirs := make(map[string]bool)
	for _, sess := range s.sessions {
		dirs[sess.baseDir] = true
	}

	// Check if anything changed.
	if len(dirs) == len(s.watchedDirs) {
		same := true
		for d := range dirs {
			if !s.watchedDirs[d] {
				same = false
				break
			}
		}
		if same {
			return
		}
	}

	// Stop old watcher.
	if s.watcher != nil {
		s.watcher.Stop()
		s.watcher = nil
	}
	s.watchedDirs = dirs

	if len(dirs) == 0 {
		return
	}

	paths := make([]string, 0, len(dirs))
	for d := range dirs {
		paths = append(paths, d)
	}

	w := fsevents.New(paths, 0.2, 16, true)
	if err := w.Start(); err != nil {
		log.Printf("fsevents: %v", err)
		return
	}
	s.watcher = w
	go func() {
		for ev := range w.Events {
			s.notifyBatch(ev.Paths)
		}
	}()
}

func (s *server) notifyBatch(paths []string) {
	s.mu.Lock()
	defer s.mu.Unlock()
	for uuid, sess := range s.sessions {
		for _, p := range paths {
			if s.shouldReload(sess, p) {
				emitTabMessage(uuid, map[string]string{"type": "fetch", "url": "raw"})
				break // one reload per session per batch
			}
		}
	}
}

func (s *server) shouldReload(sess *session, changedPath string) bool {
	if sess.filePath == changedPath {
		return true
	}
	rel, err := filepath.Rel(sess.baseDir, changedPath)
	if err != nil {
		return false
	}
	for _, pattern := range sess.watchPatterns {
		if matched, _ := filepath.Match(pattern, rel); matched {
			return true
		}
	}
	return false
}

func (s *server) getOrCreateSession(uuid, filePath string, watchPatterns []string) *session {
	s.mu.Lock()
	defer s.mu.Unlock()

	baseDir := filepath.Dir(filePath)

	sess, ok := s.sessions[uuid]
	if ok {
		oldDir := sess.baseDir
		sess.filePath = filePath
		sess.baseDir = baseDir
		sess.watchPatterns = watchPatterns
		if oldDir != baseDir {
			s.updateWatcher()
		}
		return sess
	}

	sess = &session{
		filePath:      filePath,
		baseDir:       baseDir,
		watchPatterns: watchPatterns,
	}
	s.sessions[uuid] = sess
	s.updateWatcher()

	return sess
}

func (s *server) removeSession(uuid string) {
	s.mu.Lock()
	defer s.mu.Unlock()
	delete(s.sessions, uuid)
	s.updateWatcher()

	if len(s.sessions) == 0 {
		emitStatus("idle")
	}
}

var stdoutMu sync.Mutex

func emitJSON(fields map[string]string) {
	stdoutMu.Lock()
	defer stdoutMu.Unlock()
	b, _ := json.Marshal(fields)
	fmt.Println(string(b))
}

func emitTabMessage(tab string, message map[string]string) {
	stdoutMu.Lock()
	defer stdoutMu.Unlock()
	b, _ := json.Marshal(map[string]any{"tab": tab, "message": message})
	fmt.Println(string(b))
}

// argsMessage tells a tab's page that the tab's args changed. The page reloads
// itself on the new query (`location.replace`): its content is built from the
// args at load, and Deepscape leaves the page's URL to the page.
func argsMessage(args map[string]string) map[string]string {
	q := url.Values{}
	for k, v := range args {
		q.Set(k, v)
	}
	return map[string]string{"type": "args", "query": q.Encode()}
}

func emitStatus(status string) {
	emitJSON(map[string]string{"status": status})
}

func emitInfo(msg string) {
	emitJSON(map[string]string{"status": "info", "message": msg})
}

func emitError(msg string) {
	emitJSON(map[string]string{"status": "error", "message": msg})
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
  // The tab's args changed: reload on them (see argsMessage in main.go).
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
    // The tab's args changed: reload on them (see argsMessage in main.go).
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
	// Strip leading slash and split path segments.
	path := strings.TrimPrefix(r.URL.Path, "/")
	parts := strings.SplitN(path, "/", 3)

	// Validate token (first segment).
	if len(parts) < 1 || parts[0] != s.token {
		http.NotFound(w, r)
		return
	}

	if len(parts) < 2 || parts[1] == "" {
		http.NotFound(w, r)
		return
	}

	uuid := parts[1]
	sub := ""
	if len(parts) > 2 {
		sub = parts[2]
	}

	filePath := r.URL.Query().Get("file")

	switch sub {
	case "", "/":
		s.handlePage(w, r, uuid, filePath)
	case "raw":
		s.handleRaw(w, r, uuid)
	default:
		s.handleFile(w, r, uuid, sub)
	}
}

func (s *server) handlePage(w http.ResponseWriter, r *http.Request, uuid, filePath string) {
	if filePath == "" {
		http.Error(w, "missing file param", http.StatusBadRequest)
		return
	}

	w.Header().Set("Content-Type", "text/html; charset=utf-8")

	if !isSupportedExt(filePath) {
		fmt.Fprint(w, renderUnsupported(filePath))
		return
	}

	// Parse watch patterns from query param (comma-separated globs).
	var watchPatterns []string
	if watchParam := r.URL.Query().Get("watch"); watchParam != "" {
		for _, p := range strings.Split(watchParam, ",") {
			p = strings.TrimSpace(p)
			if p != "" {
				watchPatterns = append(watchPatterns, p)
			}
		}
	}

	sess := s.getOrCreateSession(uuid, filePath, watchPatterns)
	_ = sess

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
	s.mu.Lock()
	sess, ok := s.sessions[uuid]
	s.mu.Unlock()

	if !ok {
		http.NotFound(w, r)
		return
	}

	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.Header().Set("Cache-Control", "no-store")

	if isHTMLFile(sess.filePath) {
		data, err := os.ReadFile(sess.filePath)
		if err != nil {
			http.Error(w, err.Error(), http.StatusInternalServerError)
			return
		}
		fmt.Fprint(w, string(data))
		return
	}

	content, err := renderMarkdown(sess.filePath)
	if err != nil {
		http.Error(w, err.Error(), http.StatusInternalServerError)
		return
	}
	fmt.Fprint(w, content)
}

func (s *server) handleFile(w http.ResponseWriter, r *http.Request, uuid, sub string) {
	s.mu.Lock()
	sess, ok := s.sessions[uuid]
	s.mu.Unlock()

	if !ok {
		http.NotFound(w, r)
		return
	}

	// Resolve the requested path relative to the HTML file's directory.
	baseDir := filepath.Dir(sess.filePath)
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
	flag.Parse()

	if *port == 0 {
		fmt.Fprintln(os.Stderr, "usage: ds-preview --port PORT --token TOKEN")
		os.Exit(1)
	}
	if *token == "" {
		fmt.Fprintln(os.Stderr, "usage: ds-preview --port PORT --token TOKEN")
		os.Exit(1)
	}

	srv := newServer(*token)

	addr := fmt.Sprintf("127.0.0.1:%d", *port)
	httpSrv := &http.Server{
		Addr:    addr,
		Handler: srv,
	}

	go func() {
		if err := httpSrv.ListenAndServe(); err != nil && err != http.ErrServerClosed {
			emitError(fmt.Sprintf("failed to start: %v", err))
			os.Exit(1)
		}
	}()

	// Give the server a moment to bind, then emit ready.
	time.Sleep(50 * time.Millisecond)
	emitStatus("ready")

	// Read JSON events from stdin; EOF means Deepscape exited.
	go func() {
		scanner := bufio.NewScanner(os.Stdin)
		for scanner.Scan() {
			var ev struct {
				Event string            `json:"event"`
				Tab   string            `json:"tab"`
				Args  map[string]string `json:"args"`
			}
			if json.Unmarshal(scanner.Bytes(), &ev) != nil {
				continue
			}
			switch ev.Event {
			case "close":
				srv.removeSession(ev.Tab)
				emitInfo(fmt.Sprintf("closed session %s", ev.Tab))
			case "args":
				emitTabMessage(ev.Tab, argsMessage(ev.Args))
			}
		}
		// EOF — Deepscape exited
		httpSrv.Shutdown(context.Background())
		os.Exit(0)
	}()

	// Block forever; stdin goroutine handles shutdown.
	select {}
}
