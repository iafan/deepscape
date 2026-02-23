package widgets

import "fmt"

type spacerWidget struct {
	flex  bool
	width string
}

func init() {
	RegisterWidget("spacer", func(params map[string]string) Widget {
		w := &spacerWidget{
			width: ParamOr(params, "width", "8"),
		}
		if params["flex"] == "true" {
			w.flex = true
		}
		return w
	})
}

func (w *spacerWidget) Render(ctx RenderContext) string {
	if w.flex {
		return `<div style="flex:1 1 0"></div>`
	}
	return fmt.Sprintf(`<div style="width:%spx"></div>`, w.width)
}
