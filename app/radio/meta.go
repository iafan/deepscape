package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/url"
	"strings"
	"sync"
	"time"
)

// stationMeta describes a station URL for its card and its Settings row: the URL trimmed
// to what identifies the station (see `canonicalURL`), its kind, and what the station calls
// itself. A YouTube station's title, channel and thumbnail come from YouTube's oEmbed
// endpoint; a stream's title is the name its server announces (`icy-name`), when it does.
// The pages can't ask either themselves (CORS), so the app does.
type stationMeta struct {
	URL       string `json:"url"`
	Kind      string `json:"kind"`
	Title     string `json:"title"`
	Author    string `json:"author,omitempty"`
	Thumbnail string `json:"thumbnail,omitempty"`
}

var errNotStationURL = errors.New("not an http(s) URL")

// metaCache keeps each station's metadata for the app's lifetime: a card's title and
// thumbnail rarely change, and every tab, page load and Settings window asks again.
type metaCache struct {
	mu      sync.Mutex
	entries map[string]stationMeta
	client  *http.Client
}

func newMetaCache() *metaCache {
	return &metaCache{entries: map[string]stationMeta{}, client: &http.Client{Timeout: 10 * time.Second}}
}

// get describes the station at `raw`. A lookup that fails still returns the canonical URL
// and kind, with the error, so a caller can tidy a URL whose station is unreachable.
func (c *metaCache) get(ctx context.Context, raw string) (stationMeta, error) {
	u, kind, ok := canonicalURL(raw)
	if !ok {
		return stationMeta{}, errNotStationURL
	}
	key := u.String()
	c.mu.Lock()
	meta, cached := c.entries[key]
	c.mu.Unlock()
	if cached {
		return meta, nil
	}
	meta = stationMeta{URL: key, Kind: kind}
	var err error
	if kind == "youtube" {
		err = c.fetchYouTube(ctx, &meta)
	} else {
		err = c.fetchStream(ctx, &meta)
	}
	if err != nil {
		return meta, err
	}
	c.mu.Lock()
	c.entries[key] = meta
	c.mu.Unlock()
	return meta, nil
}

func (c *metaCache) fetchYouTube(ctx context.Context, meta *stationMeta) error {
	endpoint := "https://www.youtube.com/oembed?format=json&url=" + url.QueryEscape(meta.URL)
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, endpoint, nil)
	if err != nil {
		return err
	}
	resp, err := c.client.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return fmt.Errorf("oEmbed: %s", resp.Status)
	}
	var body struct {
		Title        string `json:"title"`
		AuthorName   string `json:"author_name"`
		ThumbnailURL string `json:"thumbnail_url"`
	}
	if err := json.NewDecoder(resp.Body).Decode(&body); err != nil {
		return err
	}
	meta.Title, meta.Author, meta.Thumbnail = body.Title, body.AuthorName, body.ThumbnailURL
	return nil
}

// fetchStream asks a stream's server for its name: Shoutcast and Icecast servers announce
// it in an `icy-name` header to a client that asks for in-stream metadata. Only the headers
// are read; the stream itself is never downloaded. A server that announces no name leaves
// the title empty.
func (c *metaCache) fetchStream(ctx context.Context, meta *stationMeta) error {
	ctx, cancel := context.WithTimeout(ctx, 5*time.Second)
	defer cancel()
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, meta.URL, nil)
	if err != nil {
		return err
	}
	req.Header.Set("Icy-MetaData", "1")
	resp, err := c.client.Do(req)
	if err != nil {
		return err
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return fmt.Errorf("stream: %s", resp.Status)
	}
	meta.Title = strings.TrimSpace(resp.Header.Get("icy-name"))
	return nil
}
