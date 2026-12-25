package main

import (
	"bytes"
	"encoding/json"
	"io"
	"net/http"
	"strings"
)

// maxImageSize bounds an image the page sends, and maxTextSize a drawing's text,
// which has no images in it.
const (
	maxImageSize = 64 << 20
	maxTextSize  = 64 << 20
)

// strokesMarker is on the group that a drawing's strokes and pictures are in (see
// svg.js).
const strokesMarker = "data-deepscape-draw="

// handleNewImage registers the image in the request's body, and answers its id.
func handleNewImage(w http.ResponseWriter, r *http.Request, images *tabImages) {
	if r.Method != http.MethodPost {
		http.Error(w, "POST only", http.StatusMethodNotAllowed)
		return
	}
	data, err := io.ReadAll(http.MaxBytesReader(w, r.Body, maxImageSize))
	if err != nil {
		http.Error(w, err.Error(), http.StatusBadRequest)
		return
	}
	id, err := images.addFrom(r.Header.Get("Content-Type"), data)
	if err != nil {
		http.Error(w, err.Error(), http.StatusUnsupportedMediaType)
		return
	}
	io.WriteString(w, id)
}

func handleImage(w http.ResponseWriter, r *http.Request, images *tabImages, id string) {
	img, ok := images.get(id)
	if !ok {
		http.NotFound(w, r)
		return
	}
	w.Header().Set("Content-Type", img.mediaType)
	w.Header().Set("X-Content-Type-Options", "nosniff")
	// An SVG opened as a page of its own would run its scripts with the app's access.
	w.Header().Set("Content-Security-Policy", "sandbox")
	w.Write(img.data)
}

// serveDocument passes a request on to the tab's document, whose text has the
// images' data where the page's has their ids.
func (s *server) serveDocument(w http.ResponseWriter, r *http.Request, tab, name string, images *tabImages) {
	switch {
	case r.Method == http.MethodPost:
		body, err := withText(http.MaxBytesReader(w, r.Body, maxTextSize), images.embed)
		if err != nil {
			http.Error(w, err.Error(), http.StatusBadRequest)
			return
		}
		r.Body = io.NopCloser(bytes.NewReader(body))
		if !s.drawings.Serve(w, r, tab, name) {
			http.NotFound(w, r)
		}
	case r.Method == http.MethodGet && name == "document":
		answer := &heldResponse{header: w.Header(), status: http.StatusOK}
		s.drawings.Serve(answer, r, tab, name)
		if answer.status == http.StatusOK {
			body, err := withText(&answer.body, func(text string) (string, error) {
				if !strings.Contains(text, strokesMarker) {
					return text, nil
				}
				return images.extract(text), nil
			})
			if err != nil {
				http.Error(w, err.Error(), http.StatusInternalServerError)
				return
			}
			w.Write(body)
			return
		}
		w.WriteHeader(answer.status)
		w.Write(answer.body.Bytes())
	default:
		if !s.drawings.Serve(w, r, tab, name) {
			http.NotFound(w, r)
		}
	}
}

// withText returns the JSON object in `body` with its `text`, if it has one,
// changed.
func withText(body io.Reader, change func(string) (string, error)) ([]byte, error) {
	var fields map[string]json.RawMessage
	if err := json.NewDecoder(body).Decode(&fields); err != nil {
		return nil, err
	}
	var text *string
	if raw, ok := fields["text"]; ok {
		if err := json.Unmarshal(raw, &text); err != nil {
			return nil, err
		}
	}
	if text != nil {
		changed, err := change(*text)
		if err != nil {
			return nil, err
		}
		if fields["text"], err = json.Marshal(changed); err != nil {
			return nil, err
		}
	}
	return json.Marshal(fields)
}

// heldResponse keeps a handler's answer so that it can be changed.
type heldResponse struct {
	header http.Header
	status int
	body   bytes.Buffer
}

func (h *heldResponse) Header() http.Header         { return h.header }
func (h *heldResponse) WriteHeader(status int)      { h.status = status }
func (h *heldResponse) Write(b []byte) (int, error) { return h.body.Write(b) }
