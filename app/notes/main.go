package main

import (
	"bufio"
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"html"
	"io"
	"log"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

var (
	port  = flag.Int("port", 0, "port to listen on")
	token = flag.String("token", "", "security token")
)

// session tracks a single tab's file editor.
type session struct {
	filePath string
}

// server holds all state for the notes app.
type server struct {
	token    string
	sessions map[string]*session // keyed by tab UUID
	mu       sync.Mutex
}

func newServer(tok string) *server {
	return &server{
		token:    tok,
		sessions: make(map[string]*session),
	}
}

func (s *server) getOrCreateSession(uuid, filePath string) *session {
	s.mu.Lock()
	defer s.mu.Unlock()

	sess, ok := s.sessions[uuid]
	if ok {
		return sess
	}

	sess = &session{
		filePath: filePath,
	}
	s.sessions[uuid] = sess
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

func emitStatus(status string) {
	emitJSON(map[string]string{"status": status})
}

func emitInfo(msg string) {
	emitJSON(map[string]string{"status": "info", "message": msg})
}

func emitError(msg string) {
	emitJSON(map[string]string{"status": "error", "message": msg})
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
body {
  background: #1e1e1e;
  color: #d4d4d4;
  height: 100vh;
  overflow: hidden;
}
textarea {
  width: 100%%;
  height: 100vh;
  background: #1e1e1e;
  color: #d4d4d4;
  font-family: 'JetBrains Mono', monospace;
  font-size: 13px;
  line-height: 1.5;
  padding: 16px;
  border: none;
  outline: none;
  resize: none;
  overflow-wrap: break-word;
  word-wrap: break-word;
  white-space: pre-wrap;
}
</style>
</head>
<body>
<textarea id="editor" spellcheck="false">%s</textarea>
<script>
(function() {
  var editor = document.getElementById('editor');
  var lastSaved = editor.value;
  var saveTimer = null;

  function save() {
    var content = editor.value;
    if (content === lastSaved) return;
    lastSaved = content;
    fetch('save', {
      method: 'POST',
      headers: {'Content-Type': 'text/plain'},
      body: content
    });
  }

  function resetTimer() {
    if (saveTimer) clearInterval(saveTimer);
    saveTimer = setInterval(save, 60000);
  }

  editor.addEventListener('blur', function() { save(); });
  editor.addEventListener('input', function() { resetTimer(); });

  resetTimer();
})();
</script>
</body>
</html>`, html.EscapeString(title), html.EscapeString(content))
}

func (s *server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	path := strings.TrimPrefix(r.URL.Path, "/")
	parts := strings.SplitN(path, "/", 3)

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
	case "save":
		s.handleSave(w, r, uuid)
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

	s.getOrCreateSession(uuid, filePath)

	// Read the file; if it doesn't exist, start with empty content.
	content := ""
	data, err := os.ReadFile(filePath)
	if err == nil {
		content = string(data)
	}

	fmt.Fprint(w, renderPage(content, filePath))
}

func (s *server) handleSave(w http.ResponseWriter, r *http.Request, uuid string) {
	if r.Method != http.MethodPost {
		http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
		return
	}

	s.mu.Lock()
	sess, ok := s.sessions[uuid]
	s.mu.Unlock()

	if !ok {
		http.NotFound(w, r)
		return
	}

	body, err := io.ReadAll(r.Body)
	if err != nil {
		http.Error(w, "failed to read body", http.StatusInternalServerError)
		return
	}

	if err := os.WriteFile(sess.filePath, body, 0644); err != nil {
		log.Printf("save error: %v", err)
		http.Error(w, "failed to save", http.StatusInternalServerError)
		return
	}

	w.WriteHeader(http.StatusNoContent)
}

func main() {
	flag.Parse()

	if *port == 0 {
		fmt.Fprintln(os.Stderr, "usage: ds-notes --port PORT --token TOKEN")
		os.Exit(1)
	}
	if *token == "" {
		fmt.Fprintln(os.Stderr, "usage: ds-notes --port PORT --token TOKEN")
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

	time.Sleep(50 * time.Millisecond)
	emitStatus("ready")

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
		httpSrv.Shutdown(context.Background())
		os.Exit(0)
	}()

	select {}
}
