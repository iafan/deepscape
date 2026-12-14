package widgets

import (
	"fmt"
	"html"
	"os"
	"strings"
)

// Lucide folder icon (see THIRD_PARTY_NOTICES.md).
const folderIcon = `<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" style="margin-right:5px;vertical-align:middle;position:relative;top:-1px"><path d="M20 20a2 2 0 0 0 2-2V8a2 2 0 0 0-2-2h-7.9a2 2 0 0 1-1.69-.9L9.6 3.9A2 2 0 0 0 7.93 3H4a2 2 0 0 0-2 2v13a2 2 0 0 0 2 2Z"/></svg>`

type projectWidget struct {
	color string
}

func init() {
	RegisterWidget("project", func(params map[string]string) Widget {
		return &projectWidget{
			color: ParamColor(params, "color", "text-secondary"),
		}
	})
}

func (w *projectWidget) Render(ctx RenderContext) string {
	if ctx.ProjectDir == "" {
		return `<div class="w" style="color:var(--deepscape-syntax-keyword);padding:0 8px;white-space:nowrap">Set the project folder in this tab&rsquo;s Edit dialog</div>`
	}
	return fmt.Sprintf(`<div class="w" style="color:%s;padding:0 8px;white-space:nowrap">%s<span class="selectable">%s</span></div>`,
		w.color, folderIcon, html.EscapeString(abbreviateHome(ctx.ProjectDir)))
}

// abbreviateHome writes a path inside the home folder with a leading ~, as shells and
// Finder do. Deepscape hands the app absolute paths (a config's "~/..." arrives expanded),
// so this is display only; the git widgets use the path as given.
func abbreviateHome(path string) string {
	home, err := os.UserHomeDir()
	if err != nil || home == "" {
		return path
	}
	if path == home {
		return "~"
	}
	if rest, ok := strings.CutPrefix(path, home+"/"); ok {
		return "~/" + rest
	}
	return path
}
