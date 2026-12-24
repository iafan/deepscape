package main

import (
	"net/http"
	"os"
	"os/signal"
	"path/filepath"
	"syscall"

	"github.com/iafan/deepscape-pluginkit"
)

func main() {
	pluginkit.Run(func(token string) (http.Handler, pluginkit.Hooks) {
		home, err := os.UserHomeDir()
		if err != nil {
			pluginkit.Error("no home folder to keep drafts in: " + err.Error())
			os.Exit(1)
		}
		srv := newServer(token, filepath.Join(home, ".deepscape", "draw"))
		saveOnTerminate(srv)
		return srv, pluginkit.Hooks{OnClose: srv.closeTab, OnArgs: srv.setArgs, OnExit: srv.saveAll}
	})
}

// saveOnTerminate saves the open drawings when Deepscape stops the app while
// it runs on, which it does to replace a rebuilt one.
func saveOnTerminate(srv *server) {
	terminated := make(chan os.Signal, 1)
	signal.Notify(terminated, syscall.SIGTERM)
	go func() {
		<-terminated
		srv.saveAll()
		os.Exit(0)
	}()
}
