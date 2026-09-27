package main

import (
	"fmt"
	"net/http"
	"os"
	"path/filepath"

	"github.com/iafan/deepscape-pluginkit"
)

func main() {
	pluginkit.Run(func(token string) (http.Handler, pluginkit.Hooks) {
		home, err := os.UserHomeDir()
		if err != nil {
			pluginkit.Error(fmt.Sprintf("no home directory: %v", err))
			os.Exit(1)
		}
		packs := newPackRegistry(filepath.Join(home, ".deepscape", "live-wallpapers"))
		sessions := newSessionStore(packs)
		// Pages reload a pack whose files changed; the Edit and Personalize
		// dialogs only need new choices when the listing did.
		packs.onChange = func(changed map[string]bool, listingChanged bool) {
			sessions.packsChanged(changed)
			if listingChanged {
				pluginkit.PropertiesChanged()
			}
		}
		packs.start()

		return &server{token: token, packs: packs, sessions: sessions},
			pluginkit.Hooks{OnClose: sessions.tabs.Remove, OnArgs: sessions.setArgs, OnExit: packs.stop}
	})
}
