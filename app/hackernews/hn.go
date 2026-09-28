package main

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"sync"
	"time"
)

// The official API (Firebase) ranks the feeds; Algolia's mirror serves a whole
// discussion — the story and its comment tree — in one request, where Firebase
// would take one per comment.
const (
	firebaseBase = "https://hacker-news.firebaseio.com/v0/"
	algoliaBase  = "https://hn.algolia.com/api/v1/"
)

// feedLists maps a feed arg to its Firebase ranking.
var feedLists = map[string]string{
	"top":  "topstories",
	"new":  "newstories",
	"best": "beststories",
	"ask":  "askstories",
	"show": "showstories",
}

// pageSize is how many stories one page of a feed lists, as on the site.
const pageSize = 30

// story is one feed entry as the list page shows it.
type story struct {
	ID       int    `json:"id"`
	Title    string `json:"title"`
	URL      string `json:"url,omitempty"`
	By       string `json:"by"`
	Score    int    `json:"score"`
	Comments int    `json:"comments"`
	Time     int64  `json:"time"`
}

// firebaseItem is the subset of a Firebase item the list uses.
type firebaseItem struct {
	ID          int    `json:"id"`
	Type        string `json:"type"`
	Title       string `json:"title"`
	URL         string `json:"url"`
	By          string `json:"by"`
	Score       int    `json:"score"`
	Descendants int    `json:"descendants"`
	Time        int64  `json:"time"`
	Deleted     bool   `json:"deleted"`
	Dead        bool   `json:"dead"`
}

// cached is a value with the time it goes stale.
type cached[T any] struct {
	value   T
	expires time.Time
}

// client fetches from the HN APIs, caching briefly: every list page and every
// discussion pane asks again on each load, and the feeds change by the minute.
type client struct {
	http  *http.Client
	mu    sync.Mutex
	lists map[string]cached[[]int]
	items map[int]cached[*story]
	trees map[int]cached[json.RawMessage]
	// lasts holds each story's latest comment time (unix seconds; 0 for none).
	lasts map[int]cached[int64]
}

const (
	listTTL = time.Minute
	itemTTL = 5 * time.Minute
	treeTTL = time.Minute
	lastTTL = time.Minute
)

func newClient() *client {
	return &client{
		http:  &http.Client{Timeout: 15 * time.Second},
		lists: map[string]cached[[]int]{},
		items: map[int]cached[*story]{},
		trees: map[int]cached[json.RawMessage]{},
		lasts: map[int]cached[int64]{},
	}
}

// stories returns page `page` (from 1) of `feed`, and whether more follow.
// Deleted and dead stories are left out.
func (c *client) stories(ctx context.Context, feed string, page int) ([]story, bool, error) {
	list, ok := feedLists[feed]
	if !ok {
		return nil, false, fmt.Errorf("unknown feed %q", feed)
	}
	ids, err := c.list(ctx, list)
	if err != nil {
		return nil, false, err
	}
	total := len(ids)
	start := min((page-1)*pageSize, total)
	end := min(start+pageSize, total)
	ids = ids[start:end]

	// Fetched in parallel — a page is 30 requests — but bounded, to stay polite.
	results := make([]*story, len(ids))
	errs := make([]error, len(ids))
	sem := make(chan struct{}, 8)
	var wg sync.WaitGroup
	for i, id := range ids {
		wg.Add(1)
		go func() {
			defer wg.Done()
			sem <- struct{}{}
			defer func() { <-sem }()
			results[i], errs[i] = c.item(ctx, id)
		}()
	}
	wg.Wait()

	out := make([]story, 0, len(ids))
	for i, s := range results {
		if errs[i] != nil {
			return nil, false, errs[i]
		}
		if s != nil {
			out = append(out, *s)
		}
	}
	return out, end < total, nil
}

// discussion returns a story with its whole comment tree, as Algolia serves it.
func (c *client) discussion(ctx context.Context, id int) (json.RawMessage, error) {
	c.mu.Lock()
	if hit, ok := c.trees[id]; ok && time.Now().Before(hit.expires) {
		c.mu.Unlock()
		return hit.value, nil
	}
	c.mu.Unlock()

	var raw json.RawMessage
	if err := c.fetch(ctx, fmt.Sprintf("%sitems/%d", algoliaBase, id), &raw); err != nil {
		return nil, err
	}
	c.mu.Lock()
	c.trees[id] = cached[json.RawMessage]{raw, time.Now().Add(treeTTL)}
	c.mu.Unlock()
	return raw, nil
}

// lastComment returns when story `id` last got a comment, at any depth (unix seconds), or 0
// when it has none. Neither Firebase nor Algolia's story record carries it — Algolia's
// `updated_at` is its own refresh time — so it's the story's newest comment, from Algolia's
// by-date search.
func (c *client) lastComment(ctx context.Context, id int) (int64, error) {
	c.mu.Lock()
	if hit, ok := c.lasts[id]; ok && time.Now().Before(hit.expires) {
		c.mu.Unlock()
		return hit.value, nil
	}
	c.mu.Unlock()

	var res struct {
		Hits []struct {
			CreatedAt int64 `json:"created_at_i"`
		} `json:"hits"`
	}
	url := fmt.Sprintf("%ssearch_by_date?tags=comment,story_%d&hitsPerPage=1&attributesToRetrieve=created_at_i", algoliaBase, id)
	if err := c.fetch(ctx, url, &res); err != nil {
		return 0, err
	}
	var last int64
	if len(res.Hits) > 0 {
		last = res.Hits[0].CreatedAt
	}
	c.mu.Lock()
	c.lasts[id] = cached[int64]{last, time.Now().Add(lastTTL)}
	c.mu.Unlock()
	return last, nil
}

func (c *client) list(ctx context.Context, list string) ([]int, error) {
	c.mu.Lock()
	if hit, ok := c.lists[list]; ok && time.Now().Before(hit.expires) {
		c.mu.Unlock()
		return hit.value, nil
	}
	c.mu.Unlock()

	var ids []int
	if err := c.fetch(ctx, firebaseBase+list+".json", &ids); err != nil {
		return nil, err
	}
	c.mu.Lock()
	c.lists[list] = cached[[]int]{ids, time.Now().Add(listTTL)}
	c.mu.Unlock()
	return ids, nil
}

// item returns a story, or nil for an item the list doesn't show (deleted,
// dead, or not a story).
func (c *client) item(ctx context.Context, id int) (*story, error) {
	c.mu.Lock()
	if hit, ok := c.items[id]; ok && time.Now().Before(hit.expires) {
		c.mu.Unlock()
		return hit.value, nil
	}
	c.mu.Unlock()

	var it *firebaseItem
	if err := c.fetch(ctx, fmt.Sprintf("%sitem/%d.json", firebaseBase, id), &it); err != nil {
		return nil, err
	}
	var s *story
	if it != nil && !it.Deleted && !it.Dead && (it.Type == "story" || it.Type == "job" || it.Type == "poll") {
		s = &story{ID: it.ID, Title: it.Title, URL: it.URL, By: it.By, Score: it.Score,
			Comments: it.Descendants, Time: it.Time}
	}
	c.mu.Lock()
	c.items[id] = cached[*story]{s, time.Now().Add(itemTTL)}
	c.mu.Unlock()
	return s, nil
}

func (c *client) fetch(ctx context.Context, url string, v any) error {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, url, nil)
	if err != nil {
		return err
	}
	resp, err := c.http.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return fmt.Errorf("%s: %s", url, resp.Status)
	}
	return json.NewDecoder(resp.Body).Decode(v)
}
