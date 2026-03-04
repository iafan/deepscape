# UI Component Prototypes

HTML files in this directory are prototypes for Deepscape UI windows. They use a shared component library and CSS.

## Structure

- `styles.css` — shared CSS variables (theme colors, radii) and base styles
- `components/ui.js` — shared UI web components (imported as ES module)
- `*.html` — individual window prototypes; each may define page-specific components inline via `<script>`

## Rules

- **Use components, not raw markup.** HTML files must stay clean and semantic. Do not use ad-hoc `<div>` soup or inline styles to build UI — use the provided `ui-*` components instead.
- **Always ask before creating new components.** When suggesting one, propose what it will do, which attributes it will have, and show example usage at a calling site. Once approved, add to `components/ui.js` (if reusable across pages) or inline in the HTML file (if page-specific). Name shared components with the `ui-` prefix.
- **Components are web components** registered via `customElements.define()`. They set up their own styles and children in `connectedCallback()`. Attributes are the public API.
- **Avoid inline styles.** For flex layouts, use `<ui-hstack>` and `<ui-vstack>` with `gap` attributes. Use `<ui-spacer size="N">` for fixed spacing or `<ui-spacer>` (no size) to fill remaining space. If you find yourself adding inline styles, that's a sign a component is missing or an existing component is not customizable enough.

## Icons

Lucide icons are available in `designs/.lucide/icons/`. To use an icon in a prototype, copy the needed SVG into `designs/icons/` (e.g. `cp .lucide/icons/type.svg icons/type.svg`), then reference it via `<ui-icon name="type">`.

## Preview

These files are served by the Deepscape preview app with live reload. Changes to `components/*.js` and `*.css` are watched and trigger automatic reload across all open UI tabs.
