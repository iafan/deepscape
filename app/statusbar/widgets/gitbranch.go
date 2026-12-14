package widgets

import (
	"fmt"
	"html"
	"sync"
	"time"
)

// Lucide git-branch icon (see THIRD_PARTY_NOTICES.md).
const branchIcon = `<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" style="margin-right:5px;vertical-align:middle;position:relative;top:-1px"><path d="M15 6a9 9 0 0 0-9 9V3"/><circle cx="18" cy="6" r="3"/><circle cx="6" cy="18" r="3"/></svg>`

type gitBranchWidget struct {
	color  string
	mu     sync.Mutex
	cache  string
	cacheT time.Time
}

func init() {
	RegisterWidget("git-branch", func(params map[string]string) Widget {
		return &gitBranchWidget{
			color: ParamColor(params, "color", "fg"),
		}
	})
}

func (w *gitBranchWidget) Render(ctx RenderContext) string {
	w.mu.Lock()
	defer w.mu.Unlock()

	if time.Since(w.cacheT) < 500*time.Millisecond && w.cache != "" {
		return w.cache
	}

	branch, err := RunGit(ctx.ProjectDir, "rev-parse", "--abbrev-ref", "HEAD")
	if err != nil {
		w.cache = ""
		w.cacheT = time.Now()
		return ""
	}
	if branch == "HEAD" {
		branch, err = RunGit(ctx.ProjectDir, "rev-parse", "--short", "HEAD")
		if err != nil {
			w.cache = ""
			w.cacheT = time.Now()
			return ""
		}
	}

	w.cache = fmt.Sprintf(`<div class="w" style="color:%s;padding:0 8px;white-space:nowrap">%s%s</div>`,
		w.color, branchIcon, html.EscapeString(branch))
	w.cacheT = time.Now()
	return w.cache
}
