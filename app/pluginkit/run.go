package pluginkit

import (
	"bufio"
	"context"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"net"
	"net/http"
	"os"
	"os/signal"
	"path/filepath"
	"sync"
	"syscall"
	"time"
)

// Hooks are an app's handlers for the stdin events Deepscape sends.
type Hooks struct {
	// OnClose runs when a tab closes; the app drops the tab's session.
	OnClose func(tab string)
	// OnArgs runs when a tab's args change. Nil sends `ArgsChanged`, which
	// suits a page built from its args at load.
	OnArgs func(tab string, args map[string]string)
	// OnHostEvent runs for each Deepscape event of a type the app's manifest
	// lists in `events` (the stdin `host` event).
	OnHostEvent func(HostEvent)
	// OnExit runs once, before the app exits: when Deepscape has gone, and when it
	// stops the app while it runs on itself, as it does to replace a rebuilt one with
	// tabs open. The app saves what it hasn't, and releases what it holds beyond its
	// sessions (e.g. file watchers).
	OnExit func()
}

// Run serves an app for its whole life and never returns: it takes the
// `--port`/`--token` launch flags, builds the app with `setup(token)`, serves
// its handler on the port, reports "ready", dispatches stdin events to its
// hooks, and exits when stdin reaches EOF or on SIGTERM.
func Run(setup func(token string) (http.Handler, Hooks)) {
	port := flag.Int("port", 0, "port to listen on")
	token := flag.String("token", "", "security token")
	flag.Parse()
	if *port == 0 || *token == "" {
		fmt.Fprintf(os.Stderr, "usage: %s --port PORT --token TOKEN\n", filepath.Base(os.Args[0]))
		os.Exit(1)
	}

	handler, hooks := setup(*token)

	// Bind before reporting "ready": Deepscape loads the tab's URL as soon as
	// it reads it, and a request ahead of the bind fails the page load.
	ln, err := net.Listen("tcp", fmt.Sprintf("127.0.0.1:%d", *port))
	if err != nil {
		Error(fmt.Sprintf("failed to start: %v", err))
		os.Exit(1)
	}
	srv := &http.Server{Handler: handler}
	go func() {
		if err := srv.Serve(ln); err != nil && !errors.Is(err, http.ErrServerClosed) {
			Error(fmt.Sprintf("server stopped: %v", err))
			os.Exit(1)
		}
	}()

	// Stopping can come both ways at once, as Deepscape quits; the second waits
	// for the first to finish.
	onExit := sync.OnceFunc(func() {
		if hooks.OnExit != nil {
			hooks.OnExit()
		}
	})
	terminated := make(chan os.Signal, 1)
	signal.Notify(terminated, syscall.SIGTERM)
	go func() {
		<-terminated
		onExit()
		// Without waiting for requests in progress: Deepscape has moved on from
		// this instance.
		os.Exit(0)
	}()
	Status("ready")

	readEvents(hooks)

	// EOF: Deepscape exited (even via kill -9), so don't linger as an orphan.
	onExit()
	srv.Shutdown(context.Background())
	os.Exit(0)
}

// HostEvent is an event inside Deepscape, such as a notification or a
// terminal program's status, sent to apps that subscribed to its type.
type HostEvent struct {
	Type string `json:"type"`
	// SourceTab is the Deepscape tab the event came from; empty when it came
	// from none. It is Deepscape's tab, not one of the app's own.
	SourceTab string            `json:"sourceTab"`
	Payload   map[string]string `json:"payload"`
	Time      time.Time         `json:"time"`
}

// stdinEvent is one line Deepscape writes to the app's stdin.
type stdinEvent struct {
	Event string            `json:"event"`
	Tab   string            `json:"tab"`
	Args  map[string]string `json:"args"`
}

// maxEventSize bounds one stdin line. bufio.Scanner stops at a line over its
// limit, which the caller would read as EOF and exit on, so it sits far above
// any real `args` event.
const maxEventSize = 16 << 20

// readEvents dispatches stdin events to `hooks` until stdin ends.
func readEvents(hooks Hooks) {
	scanner := bufio.NewScanner(os.Stdin)
	scanner.Buffer(make([]byte, 64<<10), maxEventSize)
	for scanner.Scan() {
		line := scanner.Bytes()
		var ev stdinEvent
		if json.Unmarshal(line, &ev) != nil {
			continue
		}
		switch ev.Event {
		case "close":
			if hooks.OnClose != nil {
				hooks.OnClose(ev.Tab)
			}
		case "args":
			if hooks.OnArgs != nil {
				hooks.OnArgs(ev.Tab, ev.Args)
			} else {
				ArgsChanged(ev.Tab, ev.Args)
			}
		case "host":
			var host HostEvent
			if hooks.OnHostEvent != nil && json.Unmarshal(line, &host) == nil {
				hooks.OnHostEvent(host)
			}
		}
	}
}
