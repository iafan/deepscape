package widgets

import (
	"context"
	"os/exec"
	"strings"
	"time"
)

// RenderContext provides project info to widgets.
type RenderContext struct {
	ProjectDir string
}

// Widget renders an HTML snippet for the status bar.
type Widget interface {
	Render(ctx RenderContext) string
}

// WidgetFactory creates a Widget from params.
type WidgetFactory func(params map[string]string) Widget

var registry = map[string]WidgetFactory{}

// RegisterWidget adds a widget type to the registry.
func RegisterWidget(name string, factory WidgetFactory) {
	registry[name] = factory
}

// ParseWidgetConfig parses a comma-separated widget config string.
// Format: "type:key=val:key2=val2, type2, type3:flag"
// A bare key (no =) is treated as key=true.
func ParseWidgetConfig(raw string) []Widget {
	if raw == "" {
		raw = "project, spacer:flex, git-branch, git-stats"
	}

	var out []Widget
	tokens := strings.Split(raw, ",")
	for _, tok := range tokens {
		tok = strings.TrimSpace(tok)
		if tok == "" {
			continue
		}

		parts := strings.Split(tok, ":")
		typeName := strings.TrimSpace(parts[0])

		params := map[string]string{}
		for _, p := range parts[1:] {
			p = strings.TrimSpace(p)
			if p == "" {
				continue
			}
			if idx := strings.Index(p, "="); idx >= 0 {
				params[p[:idx]] = p[idx+1:]
			} else {
				params[p] = "true"
			}
		}

		factory, ok := registry[typeName]
		if !ok {
			continue
		}
		out = append(out, factory(params))
	}
	return out
}

// RunGit executes a git command in the given directory with a 2-second timeout.
func RunGit(dir string, args ...string) (string, error) {
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, "git", args...)
	cmd.Dir = dir
	out, err := cmd.Output()
	return strings.TrimSpace(string(out)), err
}

// ParamOr returns the value for key in params, or a default.
func ParamOr(params map[string]string, key, def string) string {
	if v, ok := params[key]; ok && v != "" {
		return v
	}
	return def
}

// ParamColor returns a CSS color value for key in params, or a default.
// Accepts bare hex values (e.g. "fff") and prepends "#" if needed.
// This avoids issues with "#" being stripped as a URL fragment.
func ParamColor(params map[string]string, key, def string) string {
	v, ok := params[key]
	if !ok || v == "" {
		v = def
	}
	if v == "" {
		return v
	}
	if isHexColor(v) {
		return "#" + v
	}
	// Allow referencing theme CSS variables by short name, e.g. "heading" → "var(--deepscape-heading)"
	if !strings.Contains(v, "(") && !strings.Contains(v, " ") {
		return "var(--deepscape-" + v + ")"
	}
	return v
}

func isHexColor(s string) bool {
	if len(s) != 3 && len(s) != 4 && len(s) != 6 && len(s) != 8 {
		return false
	}
	for _, c := range s {
		if !((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F')) {
			return false
		}
	}
	return true
}
