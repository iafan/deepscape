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
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"

	debouncer "github.com/iafan/fsnotify-debouncer"

	"github.com/fsnotify/fsnotify"
)

var (
	port  = flag.Int("port", 0, "port to listen on")
	token = flag.String("token", "", "security token")
)

// session tracks a single tab's file preview.
type session struct {
	filePath string
}

// server holds all state for the preview app.
type server struct {
	token    string
	sessions map[string]*session // keyed by tab UUID
	mu       sync.Mutex
	watcher  *fsnotify.Watcher
	deb      *debouncer.Debouncer
}

func newServer(tok string) (*server, error) {
	w, err := fsnotify.NewWatcher()
	if err != nil {
		return nil, err
	}
	s := &server{
		token:    tok,
		sessions: make(map[string]*session),
		watcher:  w,
		deb:      debouncer.NewDebouncer(50 * time.Millisecond),
	}
	go s.watchLoop()
	return s, nil
}

func (s *server) watchLoop() {
	for {
		select {
		case ev, ok := <-s.watcher.Events:
			if !ok {
				return
			}
			s.deb.Debounce(ev.Name, ev.Op, func(_ fsnotify.Op) {
				s.notifyFile(ev.Name)
			})
		case err, ok := <-s.watcher.Errors:
			if !ok {
				return
			}
			log.Printf("watcher error: %v", err)
		}
	}
}

func (s *server) notifyFile(path string) {
	s.mu.Lock()
	defer s.mu.Unlock()
	for uuid, sess := range s.sessions {
		if sess.filePath == path {
			emitTabMessage(uuid, map[string]string{"type": "fetch", "url": "raw"})
		}
	}
}

func (s *server) getOrCreateSession(uuid, filePath string) *session {
	s.mu.Lock()
	defer s.mu.Unlock()

	sess, ok := s.sessions[uuid]
	if ok {
		if sess.filePath != filePath {
			sess.filePath = filePath
			// Watch the new file's directory.
			dir := filepath.Dir(filePath)
			_ = s.watcher.Add(dir)
		}
		return sess
	}

	sess = &session{
		filePath: filePath,
	}
	s.sessions[uuid] = sess

	// Watch the file's directory so we catch renames/recreates.
	dir := filepath.Dir(filePath)
	_ = s.watcher.Add(dir)

	return sess
}

func (s *server) removeSession(uuid string) {
	s.mu.Lock()
	defer s.mu.Unlock()
	delete(s.sessions, uuid)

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
<style>
* { margin: 0; padding: 0; box-sizing: border-box; }
body { background: #1e1e1e; color: #d4d4d4; }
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
iframe { width: 100%%; height: 100%%; border: none; background: transparent; color-scheme: normal; }
</style>
</head>
<body>
<iframe id="frame" src="raw"></iframe>
<script>
window.addEventListener('message', function(e) {
  if (e.data && e.data.type === 'fetch' && e.data.url) {
    fetch(e.data.url).then(function(r) { return r.text(); }).then(function(html) {
      var frame = document.getElementById("frame");
      frame.srcdoc = html;
    });
  }
});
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
<style>
* { margin: 0; padding: 0; box-sizing: border-box; }
body {
  background: #1e1e1e;
  color: #888;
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
		http.NotFound(w, r)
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

	sess := s.getOrCreateSession(uuid, filePath)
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

	srv, err := newServer(*token)
	if err != nil {
		emitError(fmt.Sprintf("failed to create watcher: %v", err))
		os.Exit(1)
	}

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
				Event string `json:"event"`
				Tab   string `json:"tab"`
			}
			if json.Unmarshal(scanner.Bytes(), &ev) == nil && ev.Event == "close" {
				srv.removeSession(ev.Tab)
				emitInfo(fmt.Sprintf("closed session %s", ev.Tab))
			}
		}
		// EOF — Deepscape exited
		httpSrv.Shutdown(context.Background())
		os.Exit(0)
	}()

	// Block forever; stdin goroutine handles shutdown.
	select {}
}
