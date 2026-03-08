package widgets

import (
	"fmt"
	"html"
)

const folderIcon = `<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" style="margin-right:5px;vertical-align:middle;position:relative;top:-1px"><path d="M20 20a2 2 0 0 0 2-2V8a2 2 0 0 0-2-2h-7.9a2 2 0 0 1-1.69-.9L9.6 3.9A2 2 0 0 0 7.93 3H4a2 2 0 0 0-2 2v13a2 2 0 0 0 2 2Z"/></svg>`

type projectWidget struct {
	color string
}

func init() {
	RegisterWidget("project", func(params map[string]string) Widget {
		return &projectWidget{
			color: ParamColor(params, "color", "var(--deepscape-text-secondary)"),
		}
	})
}

func (w *projectWidget) Render(ctx RenderContext) string {
	if ctx.ProjectDir == "" {
		return `<div class="w" style="color:var(--deepscape-syntax-keyword);padding:0 8px;white-space:nowrap">Project path must be defined via DS_PATH</div>`
	}
	return fmt.Sprintf(`<div class="w" style="color:%s;padding:0 8px;white-space:nowrap">%s<span class="selectable">%s</span></div>`,
		w.color, folderIcon, html.EscapeString(ctx.ProjectDir))
}
