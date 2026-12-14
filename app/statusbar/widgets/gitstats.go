package widgets

import (
	"fmt"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"
)

var shortstatRe = regexp.MustCompile(`(\d+) files? changed(?:, (\d+) insertions?\(\+\))?(?:, (\d+) deletions?\(-\))?`)

type gitStatsWidget struct {
	addColor  string
	delColor  string
	fileColor string
	mu        sync.Mutex
	cache     string
	cacheT    time.Time
}

func init() {
	RegisterWidget("git-stats", func(params map[string]string) Widget {
		return &gitStatsWidget{
			addColor:  ParamColor(params, "addColor", "terminal-green"),
			delColor:  ParamColor(params, "delColor", "terminal-red"),
			fileColor: ParamColor(params, "fileColor", "terminal-yellow"),
		}
	})
}

func (w *gitStatsWidget) Render(ctx RenderContext) string {
	w.mu.Lock()
	defer w.mu.Unlock()

	if time.Since(w.cacheT) < 500*time.Millisecond {
		return w.cache
	}

	w.cache = w.render(ctx)
	w.cacheT = time.Now()
	return w.cache
}

func (w *gitStatsWidget) render(ctx RenderContext) string {
	// Status first: it fails when the folder isn't a git work tree (or doesn't exist), which
	// must not read as a clean one. Muted like the project widget's path.
	status, err := RunGit(ctx.ProjectDir, "status", "--porcelain", "-uall")
	if err != nil {
		return `<div class="w" style="color:var(--deepscape-text-secondary);padding:0 8px;white-space:nowrap">No git repository</div>`
	}

	var totalFiles, totalIns, totalDel int

	if out, err := RunGit(ctx.ProjectDir, "diff", "--shortstat"); err == nil {
		f, i, d := parseShortstat(out)
		totalFiles += f
		totalIns += i
		totalDel += d
	}

	if out, err := RunGit(ctx.ProjectDir, "diff", "--cached", "--shortstat"); err == nil {
		f, i, d := parseShortstat(out)
		totalFiles += f
		totalIns += i
		totalDel += d
	}

	var untracked int
	for _, line := range strings.Split(status, "\n") {
		if strings.HasPrefix(line, "?? ") {
			untracked++
		}
	}

	totalFiles += untracked

	if totalFiles == 0 && totalIns == 0 && totalDel == 0 {
		return fmt.Sprintf(`<div class="w" style="color:%s;padding:0 8px">`, w.addColor) +
			// Lucide check icon (see THIRD_PARTY_NOTICES.md).
			`clean <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" style="vertical-align:middle;position:relative;top:-1px"><path d="M20 6 9 17l-5-5"/></svg>` +
			`</div>`
	}

	// Lucide file icon (see THIRD_PARTY_NOTICES.md).
	const fileIcon = `<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" style="margin-right:2px;vertical-align:middle;position:relative;top:-1px"><path d="M6 22a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2h8a2.4 2.4 0 0 1 1.704.706l3.588 3.588A2.4 2.4 0 0 1 20 8v12a2 2 0 0 1-2 2z"/><path d="M14 2v5a1 1 0 0 0 1 1h5"/></svg>`

	var parts []string
	if totalFiles > 0 {
		parts = append(parts, fmt.Sprintf(`<span style="color:%s">%s%d</span>`, w.fileColor, fileIcon, totalFiles))
	}
	if totalIns > 0 {
		parts = append(parts, fmt.Sprintf(`<span style="color:%s;margin-left:4px">+%d</span>`, w.addColor, totalIns))
	}
	if totalDel > 0 {
		parts = append(parts, fmt.Sprintf(`<span style="color:%s;margin-left:4px">-%d</span>`, w.delColor, totalDel))
	}

	return fmt.Sprintf(`<div class="w" style="padding:0 8px;white-space:nowrap">%s</div>`,
		strings.Join(parts, " "))
}

func parseShortstat(s string) (files, ins, del int) {
	m := shortstatRe.FindStringSubmatch(s)
	if m == nil {
		return
	}
	files, _ = strconv.Atoi(m[1])
	ins, _ = strconv.Atoi(m[2])
	del, _ = strconv.Atoi(m[3])
	return
}
