package main

import (
	"bufio"
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"net/http"
	"os"
	"sync"
	"time"
)

var (
	port  = flag.Int("port", 0, "port to listen on")
	token = flag.String("token", "", "security token")
)

var stdoutMu sync.Mutex

// emit writes one JSON line to stdout, the channel Deepscape reads lifecycle
// events and tab messages from.
func emit(v any) {
	stdoutMu.Lock()
	defer stdoutMu.Unlock()
	b, _ := json.Marshal(v)
	fmt.Println(string(b))
}

func emitStatus(status string) {
	emit(map[string]string{"status": status})
}

func emitError(msg string) {
	emit(map[string]string{"status": "error", "message": msg})
}

// emitTabMessage pushes a message to the web view of the surface `tab`.
func emitTabMessage(tab string, message any) {
	emit(map[string]any{"tab": tab, "message": message})
}

// stdinEvent is one line Deepscape writes to the app's stdin.
type stdinEvent struct {
	Event string            `json:"event"`
	Tab   string            `json:"tab"`
	Args  map[string]string `json:"args"`
}

func main() {
	flag.Parse()
	if *port == 0 || *token == "" {
		fmt.Fprintln(os.Stderr, "usage: ds-calendar --port PORT --token TOKEN")
		os.Exit(1)
	}

	sessions := newSessionStore()
	srv := &server{token: *token, sessions: sessions}
	httpSrv := &http.Server{
		Addr:    fmt.Sprintf("127.0.0.1:%d", *port),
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
			var ev stdinEvent
			if json.Unmarshal(scanner.Bytes(), &ev) != nil {
				continue
			}
			switch ev.Event {
			case "close":
				sessions.remove(ev.Tab)
			case "args":
				sessions.setArgs(ev.Tab, ev.Args)
			}
		}
		// EOF: Deepscape exited (even via kill -9), so don't linger as an orphan.
		httpSrv.Shutdown(context.Background())
		os.Exit(0)
	}()

	select {}
}
