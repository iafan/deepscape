# Theme and UI Framework

Deepscape serves the building blocks of its own interface to any page inside it, so an app can
look like part of Deepscape with a few lines of HTML — and keep looking like it when the user
changes their theme.

```html
<link rel="stylesheet" href="deepscape://theme.css">
<link rel="stylesheet" href="deepscape://default.css">
<script src="deepscape://ui/ui.js"></script>
<script src="deepscape://ui/settings.js"></script>  <!-- optional: settings pages -->
```

All of these come from the installed Deepscape, so a page always gets the version that matches
the app it runs in.

## `theme.css` — the theme as CSS variables

Every color and font in **Deepscape → Edit Theme** is a CSS variable:

- **Colors** — `--deepscape-bg`, `--deepscape-fg`, `--deepscape-heading`,
  `--deepscape-text-secondary`, `--deepscape-link`, inline code, search matches
  (`--deepscape-match-*`), selection (`--deepscape-selection-*`).
- **Syntax colors** — `--deepscape-syntax-keyword`, `-string`, `-comment`, `-function` and the
  rest of the theme’s **Syntax** colors.
- **Terminal colors** — `--deepscape-terminal-ansi-0` … `-15`, also by name
  (`--deepscape-terminal-red`, `-bright-blue`, …), plus the cursor colors.
- **Fonts** — `--deepscape-font-accent`, `--deepscape-font-regular`, `--deepscape-font-mono` and
  their base sizes, and the size, weight, line height and margins for headings, subheadings,
  paragraphs, code and the terminal.

Both the light and dark values are included. The page follows its tab’s light or dark style
through `prefers-color-scheme`, and a `data-theme="light"` or `"dark"` attribute on the root
element forces one.

The stylesheet stays current: when the user changes a color or font, Deepscape refreshes it in
place, in every frame that links it, without reloading the page. Read colors through the
variables rather than copying them once in a script, so they follow the change.

## `default.css` — themed HTML

Maps the variables onto plain HTML: body text, headings, links, code blocks, inline code,
tables and selection. A page that is mostly text needs nothing more.

## `ui.js` — components

The controls Deepscape’s Settings window is built from, as custom elements drawn in the theme:

- **Controls** — `<ds-toggle>`, `<ds-number>`, `<ds-slider>`, `<ds-picker>`, `<ds-text>`,
  `<ds-textarea>`, `<ds-color>`, `<ds-color-pair>` and the reorderable `<ds-list>`. Each has a
  `value` and fires `change` when edited.
- **`<ds-nav-list>`** — a keyboard-driven list for sidebars and feeds: ↑ ↓ or `j` `k` to move,
  Enter or `o` to open, with a marker on the item currently shown elsewhere.
- **Layout** — `<ds-settings>`, `<ds-section>`, `<ds-row>`, `<ds-button>`, `<ds-search>`,
  `<ds-empty>`, `<ds-save-state>` and `<ds-sticky-header>`.
- **`dsEl(tag, attrs, …children)`** — builds elements in one call, adding strings as text so
  content from the network can’t inject markup.

Elements, attributes and events are only ever added, never renamed or removed, so an app keeps
working across Deepscape updates.

## `settings.js` — settings pages from a schema

`dsRenderSettings(container, schema, options)` builds a complete settings page — sections, rows,
search — from a JSON description, the way Deepscape’s own Settings window is built. Apps can add
their own control types.

## Fonts in app settings

An app setting of type `font` lets the user pick one of the theme’s fonts — accent, regular or
mono — and the page reads it as `var(--deepscape-font-<value>)`, so it follows
**Settings → Theme → Typography**.

The full component reference, with every attribute and event, is in [UI
Components](../../webapi/ui-components.md).

Next: [Deepscape-specific Browser Extensions](browser-extensions.md)
