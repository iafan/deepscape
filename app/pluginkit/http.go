package pluginkit

import (
	"encoding/json"
	"io/fs"
	"net/http"
	"net/url"
	"strings"
)

// SplitPath splits a request path of the form /<token>/<first>/<rest>, where
// `first` is usually a tab UUID. ok is false, and the request should get a 404,
// unless the path starts with the app's token and names a first segment.
func SplitPath(r *http.Request, token string) (first, rest string, ok bool) {
	parts := strings.SplitN(strings.TrimPrefix(r.URL.Path, "/"), "/", 3)
	if len(parts) < 2 || parts[0] != token || parts[1] == "" {
		return "", "", false
	}
	if len(parts) > 2 {
		rest = parts[2]
	}
	return parts[1], rest, true
}

// QueryArgs reads a request's query as tab args (first value per key), the
// form Deepscape puts a tab's args in its page URL.
func QueryArgs(r *http.Request) map[string]string {
	args := map[string]string{}
	for key, vals := range r.URL.Query() {
		if len(vals) > 0 {
			args[key] = vals[0]
		}
	}
	return args
}

// EncodeQuery spells tab args as a URL query (without the "?"), the inverse of
// `QueryArgs`.
func EncodeQuery(args map[string]string) string {
	q := url.Values{}
	for k, v := range args {
		q.Set(k, v)
	}
	return q.Encode()
}

// ServeEmbedded serves the file `name` from the directory `dir` of an app's embedded files
// (its page's scripts, styles and images), as http.FileServer does: the content type from
// the extension, conditional and range requests. A rebuilt app restarts on a new token, so
// its pages load every file from a new URL and need no cache headers.
func ServeEmbedded(w http.ResponseWriter, r *http.Request, fsys fs.FS, dir, name string) {
	sub, err := fs.Sub(fsys, dir)
	if err != nil {
		http.NotFound(w, r)
		return
	}
	r2 := r.Clone(r.Context())
	r2.URL.Path = "/" + name
	http.FileServerFS(sub).ServeHTTP(w, r2)
}

// WriteJSON answers a request with `v` as JSON. It's never cached: an app's JSON reflects
// state that changes while the app runs.
func WriteJSON(w http.ResponseWriter, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	json.NewEncoder(w).Encode(v)
}
