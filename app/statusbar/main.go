package main

import (
	"bufio"
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"log"
	"net/http"
	"net/url"
	"os"
	"strings"
	"sync"
	"time"

	fsevents "github.com/iafan/go-fsevents"

	"github.com/iafan/deepscape-statusbar/widgets"
)

var (
	port  = flag.Int("port", 0, "port to listen on")
	token = flag.String("token", "", "security token")
)

// session tracks a single tab's widget config and context.
type session struct {
	widgets  []widgets.Widget
	ctx      widgets.RenderContext
	font     string
	fontSize string
	watcher  *fsevents.Watcher
}

// server holds all state for the statusbar app.
type server struct {
	token    string
	sessions map[string]*session
	mu       sync.Mutex
}

func (s *server) notifySession(uuid string) {
	emitTabMessage(uuid, map[string]string{"type": "fetch", "url": "widgets"})
}

func (s *server) setupWatcher(uuid string, sess *session) {
	dir := sess.ctx.ProjectDir
	if dir == "" {
		return
	}
	w := fsevents.New([]string{dir}, 0.2, 16, false)
	if err := w.Start(); err != nil {
		log.Printf("fsevents: %v", err)
		return
	}
	sess.watcher = w
	go func() {
		for range w.Events {
			s.notifySession(uuid)
		}
	}()
}

func (s *server) getOrCreateSession(uuid string, args map[string]string) *session {
	s.mu.Lock()
	defer s.mu.Unlock()

	projectDir := args["path"]

	widgetCfg := args["widgets"]
	font := args["font"]
	if font == "" {
		font = `"SF Compact Display", sans-serif`
	}
	fontSize := args["fontSize"]
	if fontSize == "" {
		fontSize = "15"
	}

	// A known session takes the page's args too: the page reloads on its tab's new
	// args (see argsMessage), so they can differ from the ones it started with.
	if sess, ok := s.sessions[uuid]; ok {
		sess.widgets = widgets.ParseWidgetConfig(widgetCfg)
		sess.font = font
		sess.fontSize = fontSize
		if sess.ctx.ProjectDir != projectDir {
			sess.ctx.ProjectDir = projectDir
			if sess.watcher != nil {
				sess.watcher.Stop()
				sess.watcher = nil
			}
			s.setupWatcher(uuid, sess)
		}
		return sess
	}

	sess := &session{
		widgets:  widgets.ParseWidgetConfig(widgetCfg),
		ctx:      widgets.RenderContext{ProjectDir: projectDir},
		font:     font,
		fontSize: fontSize,
	}
	s.sessions[uuid] = sess

	s.setupWatcher(uuid, sess)

	return sess
}

func (s *server) removeSession(uuid string) {
	s.mu.Lock()
	defer s.mu.Unlock()

	if sess, ok := s.sessions[uuid]; ok {
		if sess.watcher != nil {
			sess.watcher.Stop()
		}
		delete(s.sessions, uuid)
	}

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

func emitError(msg string) {
	emitJSON(map[string]string{"status": "error", "message": msg})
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

	switch sub {
	case "", "/":
		s.handlePage(w, r, uuid)
	case "widgets":
		s.handleWidgets(w, r, uuid)
	default:
		http.NotFound(w, r)
	}
}

func (s *server) handlePage(w http.ResponseWriter, r *http.Request, uuid string) {
	// Parse args from query string
	args := map[string]string{}
	for key, vals := range r.URL.Query() {
		if len(vals) > 0 {
			args[key] = vals[0]
		}
	}

	sess := s.getOrCreateSession(uuid, args)

	inner := renderWidgets(sess.widgets, sess.ctx)

	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	fmt.Fprint(w, renderPage(inner, sess.font, sess.fontSize))
}

func (s *server) handleWidgets(w http.ResponseWriter, r *http.Request, uuid string) {
	s.mu.Lock()
	sess, ok := s.sessions[uuid]
	s.mu.Unlock()

	if !ok {
		http.NotFound(w, r)
		return
	}

	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	fmt.Fprint(w, renderWidgets(sess.widgets, sess.ctx))
}

func main() {
	flag.Parse()

	if *port == 0 || *token == "" {
		fmt.Fprintln(os.Stderr, "usage: ds-statusbar --port PORT --token TOKEN")
		os.Exit(1)
	}

	srv := &server{
		token:    *token,
		sessions: make(map[string]*session),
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
			case "args":
				emitTabMessage(ev.Tab, argsMessage(ev.Args))
			}
		}
		httpSrv.Shutdown(context.Background())
		os.Exit(0)
	}()

	select {}
}
