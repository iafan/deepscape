package main

import (
	"net/http"

	"github.com/iafan/deepscape-pluginkit"
)

func main() {
	pluginkit.Run(func(token string) (http.Handler, pluginkit.Hooks) {
		srv := &server{token: token, tabs: pluginkit.NewArgsStore(nil)}
		return srv, pluginkit.Hooks{OnClose: srv.tabs.Remove, OnHostEvent: srv.record}
	})
}
