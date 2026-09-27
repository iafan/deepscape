package main

import (
	"bufio"
	"context"
	"embed"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"io/fs"
	"log"
	"net/http"
	"net/url"
	"os"
	"strings"
	"sync"
	"time"
)

//go:embed frontend/dist/*
var frontendFS embed.FS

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
	assets   http.Handler
}

func newServer(tok string) *server {
	// Strip the "frontend/dist" prefix so files are served from root.
	sub, err := fs.Sub(frontendFS, "frontend/dist")
	if err != nil {
		log.Fatalf("failed to create sub FS: %v", err)
	}

	return &server{
		token:    tok,
		sessions: make(map[string]*session),
		assets:   http.FileServer(http.FS(sub)),
	}
}

func (s *server) getOrCreateSession(uuid, filePath string) *session {
	s.mu.Lock()
	defer s.mu.Unlock()

	sess, ok := s.sessions[uuid]
	if ok {
		sess.filePath = filePath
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

// emitTabMessage pushes a message to the web view of the surface `tab`.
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

func (s *server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	path := strings.TrimPrefix(r.URL.Path, "/")

	// Serve static assets without token auth.
	if strings.HasPrefix(path, "assets/") {
		s.assets.ServeHTTP(w, r)
		return
	}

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
	case "load":
		s.handleLoad(w, r, uuid)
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

	s.getOrCreateSession(uuid, filePath)

	// Serve index.html from embedded frontend.
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	data, err := frontendFS.ReadFile("frontend/dist/index.html")
	if err != nil {
		http.Error(w, "frontend not found", http.StatusInternalServerError)
		return
	}
	w.Write(data)
}

func (s *server) handleLoad(w http.ResponseWriter, r *http.Request, uuid string) {
	s.mu.Lock()
	sess, ok := s.sessions[uuid]
	s.mu.Unlock()

	if !ok {
		http.NotFound(w, r)
		return
	}

	w.Header().Set("Content-Type", "text/plain; charset=utf-8")

	data, err := os.ReadFile(sess.filePath)
	if err != nil {
		// File doesn't exist yet — return empty content.
		w.Write([]byte(""))
		return
	}
	w.Write(data)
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
		httpSrv.Shutdown(context.Background())
		os.Exit(0)
	}()

	select {}
}
