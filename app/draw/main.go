package main

import (
	"net/http"
	"os"
	"path/filepath"

	"github.com/iafan/deepscape-pluginkit"
	"github.com/iafan/deepscape-pluginkit/document"
)

func main() {
	pluginkit.Run(func(token string) (http.Handler, pluginkit.Hooks) {
		home, err := os.UserHomeDir()
		if err != nil {
			pluginkit.Error("no home folder to keep drafts in: " + err.Error())
			os.Exit(1)
		}
		dir := filepath.Join(home, ".deepscape", "draw")
		srv := &server{
			token:    token,
			drawings: document.NewStore(dir, ".svg"),
			images:   &imageStore{tabs: map[string]*tabImages{}},
			settings: newSettingsStore(dir),
		}
		hooks := srv.drawings.Hooks()
		closeDrawing := hooks.OnClose
		hooks.OnClose = func(tab string) {
			closeDrawing(tab)
			srv.images.close(tab)
		}
		return srv, hooks
	})
}
