package pluginkit

import (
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
