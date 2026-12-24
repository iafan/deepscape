package main

import (
	"net/http"
	"os"
	"path/filepath"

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
		return srv, pluginkit.Hooks{OnClose: srv.closeTab, OnArgs: srv.setArgs, OnExit: srv.saveAll}
	})
}
