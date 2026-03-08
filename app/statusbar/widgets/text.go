package widgets

import (
	"fmt"
	"html"
)

type textWidget struct {
	value string
	color string
	bg    string
	bold  bool
	px    string
}

func init() {
	RegisterWidget("text", func(params map[string]string) Widget {
		w := &textWidget{
			value: params["value"],
			color: ParamColor(params, "color", "var(--deepscape-text)"),
			bg:    ParamColor(params, "bg", ""),
			px:    ParamOr(params, "px", "8"),
		}
		if params["bold"] == "true" {
			w.bold = true
		}
		return w
	})
}

func (w *textWidget) Render(ctx RenderContext) string {
	style := fmt.Sprintf("color:%s;padding:0 %spx", w.color, w.px)
	if w.bg != "" {
		style += fmt.Sprintf(";background:%s", w.bg)
	}
	if w.bold {
		style += ";font-weight:bold"
	}
	return fmt.Sprintf(`<div class="w selectable" style="%s">%s</div>`, style, html.EscapeString(w.value))
}
