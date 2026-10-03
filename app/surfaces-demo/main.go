// surfaces-demo exercises app-owned surfaces: its page opens hidden browser
// panes, runs the handlers its content script defines in them, and logs the
// events they send back.
package main

import (
	"embed"
	"io/fs"
	"net/http"

	"github.com/iafan/deepscape-pluginkit"
)

//go:embed web
var webFS embed.FS

type server struct {
	token string
	tabs  *pluginkit.ArgsStore
}

func main() {
	pluginkit.Run(func(token string) (http.Handler, pluginkit.Hooks) {
		srv := &server{token: token, tabs: pluginkit.NewArgsStore(nil)}
		return srv, pluginkit.Hooks{OnClose: srv.tabs.Remove}
	})
}

// Routes, all under /<token>/:
//
//	static/<file>    the page's own scripts and styles
//	surfaces/<file>  the content scripts the manifest injects into owned panes
//	<uuid>/          the app's tab
func (s *server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	first, rest, ok := pluginkit.SplitPath(r, s.token)
	if !ok {
		http.NotFound(w, r)
		return
	}
	switch {
	case first == "static" || first == "surfaces":
		serveFile(w, r, first+"/"+rest)
	case rest == "":
		s.tabs.Set(first, pluginkit.QueryArgs(r))
		servePage(w)
	default:
		http.NotFound(w, r)
	}
}

// servePage writes the tab's page itself: a file server answers a request for
// index.html with a redirect to its directory, which would loop here.
func servePage(w http.ResponseWriter) {
	page, err := webFS.ReadFile("web/index.html")
	if err != nil {
		http.Error(w, err.Error(), http.StatusInternalServerError)
		return
	}
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.Header().Set("Cache-Control", "no-store")
	w.Write(page)
}

func serveFile(w http.ResponseWriter, r *http.Request, name string) {
	sub, _ := fs.Sub(webFS, "web")
	w.Header().Set("Cache-Control", "no-store")
	r2 := r.Clone(r.Context())
	r2.URL.Path = "/" + name
	http.FileServerFS(sub).ServeHTTP(w, r2)
}
