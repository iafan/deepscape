package main

import (
	"bytes"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"fmt"
	"maps"
	"regexp"
	"strings"
	"sync"
	"time"
)

// imageTypes are the kinds of image a drawing can hold.
var imageTypes = map[string]bool{
	"image/svg+xml": true, "image/png": true, "image/jpeg": true, "image/gif": true, "image/webp": true,
}

type image struct {
	mediaType string
	data      []byte
}

// imageRefPrefix starts the `href` that stands for an image's data in the text
// exchanged with the page: `image:<id>`.
const imageRefPrefix = "image:"

var imageRef = regexp.MustCompile(`href="` + imageRefPrefix + `([0-9a-f]{32})"`)

// tabImages are the images of a tab's drawing. The page sends each one once, and
// from then on only its id: the data goes into the text on its way to the file
// (`embed`) and comes out of it on its way to the page (`extract`). Images stay
// until the tab closes, since undo can bring back a deleted one.
type tabImages struct {
	mu   sync.Mutex
	byID map[string]image
}

func (t *tabImages) add(img image) (id string) {
	sum := sha256.Sum256(append([]byte(img.mediaType+"\n"), img.data...))
	id = hex.EncodeToString(sum[:16])
	t.mu.Lock()
	defer t.mu.Unlock()
	t.byID[id] = img
	return id
}

func (t *tabImages) get(id string) (image, bool) {
	t.mu.Lock()
	defer t.mu.Unlock()
	img, ok := t.byID[id]
	return img, ok
}

// embed replaces the images' ids in a drawing's text with their data. An unknown
// id is an error: saved without its data, the picture would be lost.
func (t *tabImages) embed(text string) (string, error) {
	var unknown error
	embedded := imageRef.ReplaceAllStringFunc(text, func(ref string) string {
		id := imageRef.FindStringSubmatch(ref)[1]
		img, ok := t.get(id)
		if !ok {
			unknown = fmt.Errorf("unknown image %s", id)
			return ref
		}
		return `href="data:` + img.mediaType + ";base64," + base64.StdEncoding.EncodeToString(img.data) + `"`
	})
	return embedded, unknown
}

// extract replaces the images' data in a file's text with their ids. Data it
// can't take stays as it is, for the page to judge.
func (t *tabImages) extract(text string) string {
	const start = `href="data:`
	var out strings.Builder
	for {
		before, rest, found := strings.Cut(text, start)
		out.WriteString(before)
		if !found {
			return out.String()
		}
		url, after, closed := strings.Cut(rest, `"`)
		mediaType, encoded, isBase64 := strings.Cut(url, ";base64,")
		data, err := base64.StdEncoding.DecodeString(encoded)
		if closed && isBase64 && err == nil && imageTypes[mediaType] {
			out.WriteString(`href="` + imageRefPrefix + t.add(image{mediaType, data}) + `"`)
			text = after
		} else {
			out.WriteString(start)
			text = rest
		}
	}
}

// addFrom registers an image the page sends. An SVG file that the page takes in
// whole can have ids in it, put there by `extract`, and gets its data back.
func (t *tabImages) addFrom(mediaType string, data []byte) (id string, err error) {
	if !imageTypes[mediaType] {
		return "", fmt.Errorf("images of type %q aren’t supported", mediaType)
	}
	if mediaType == "image/svg+xml" && bytes.Contains(data, []byte(imageRefPrefix)) {
		// An id that isn't the tab's is just the artwork's own text.
		text, _ := t.embed(string(data))
		data = []byte(text)
	}
	return t.add(image{mediaType, data}), nil
}

// imageStore holds the images of all open tabs.
type imageStore struct {
	mu   sync.Mutex
	tabs map[string]*tabImages
}

// lastRequestsDelay outlasts the time in which a closed tab's page can still send
// changes that name images (see lastChangesDelay in pluginkit/document).
const lastRequestsDelay = 2 * time.Second

// open readies a loading page's images. A reloaded page's last request can come
// after this, so the ones it knew stay.
func (s *imageStore) open(tab string) {
	s.mu.Lock()
	defer s.mu.Unlock()
	opened := &tabImages{byID: map[string]image{}}
	if known := s.tabs[tab]; known != nil {
		known.mu.Lock()
		maps.Copy(opened.byID, known.byID)
		known.mu.Unlock()
	}
	s.tabs[tab] = opened
}

// of returns a tab's images, or nil for a tab that isn't open.
func (s *imageStore) of(tab string) *tabImages {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.tabs[tab]
}

func (s *imageStore) close(tab string) {
	closed := s.of(tab)
	time.AfterFunc(lastRequestsDelay, func() {
		s.mu.Lock()
		defer s.mu.Unlock()
		// The tab may have been opened again.
		if s.tabs[tab] == closed {
			delete(s.tabs, tab)
		}
	})
}
