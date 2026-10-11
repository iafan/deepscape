package main

import (
	"net/http"

	"github.com/iafan/deepscape-pluginkit"
)

func main() {
	pluginkit.Run(func(token string) (http.Handler, pluginkit.Hooks) {
		srv := &server{token: token, tabs: pluginkit.NewArgsStore(nil), tower: newTower()}
		return srv, pluginkit.Hooks{OnClose: srv.tabs.Remove, OnArgs: srv.setArgs, OnHostEvent: srv.record}
	})
}
