# UI Components

Deepscape ships the components its own Settings window is built from, so a plugin app's
pages can look and behave the same way. They are custom elements drawn in the current
theme's colors and fonts, and they follow theme changes live.

```html
<link rel="stylesheet" href="deepscape://theme.css">
<link rel="stylesheet" href="deepscape://default.css">
<script src="deepscape://ui/ui.js"></script>
<script src="deepscape://ui/settings.js"></script> <!-- optional: the settings renderer -->
```

Any page inside Deepscape can load them, an app's page included. They are served from the
installed Deepscape, so a page always gets the version that ships with it. Elements,
attributes and events are only ever added, never renamed or removed. A page that wants a
component newer than the installed Deepscape can check `customElements.get(name)`.

Open `deepscape://design-system` in a browser tab to see every component in the current
theme, with the events each one sends.

## Controls

Each control holds a value and works the same way:

- `el.value` reads or sets it. The value can also be given as an attribute in HTML.
  Setting `value` never reports a change.
- An edit dispatches a `change` CustomEvent with the new value in `event.detail`.

| Element | Value | Attributes |
|---|---|---|
| `<ds-toggle>` | boolean | `checked` |
| `<ds-number>` | number, clamped to its range | `min`, `max`, `unit`, `decimals` |
| `<ds-slider>` | number; reports while dragged | `min`, `max`, `step`, `unit` |
| `<ds-picker>` | the chosen option's `value` | `options` (JSON `[{ value, label }]`; `{ separator: true }` draws a line) |
| `<ds-text>` | string, reported on commit | `placeholder` |
| `<ds-textarea>` | string, reported on commit | `placeholder` |
| `<ds-color>` | `#rrggbb` | — |
| `<ds-color-pair>` | `{ light, dark }` | `light`, `dark` |
| `<ds-list>` | the items, in order | `item-label` |

With the `stepper` attribute, a `<ds-picker>` has ← and → buttons that move to the previous or
next choice. The arrow keys do the same while it has focus, and Space opens the list. Before each
move it sends a `step` event whose `detail` is `-1` or `1`; call `preventDefault()` to handle the
move yourself.

`<ds-list>` is a reorderable list. Set `renderItem(item)` to return each item's content.
Every item gets a drag handle (focus it and press ↑ ↓ to move with the keyboard) and a
remove button. A move or a removal reports the new order. Children you put inside the
element appear after the items, and a child with class `row` lines up with the items'
columns, which suits an "add" row.

The color picker that opens from a swatch is only available on Deepscape's own pages. On
an app's page, `<ds-color>` is edited as a hex field.

The fields inside a control fire their own native `change` events, and those bubble. When
you listen for `change` on a control that contains other fields, such as a `<ds-list>`
whose items hold inputs, check `event.target === control`.

## Navigable list

`<ds-nav-list>` is a list you move through and open items from, like a native app's
sidebar or a file list: a feed whose stories open in another pane, a folder whose files
open beside it. Its rows take the theme's selection colors.

```js
const list = document.querySelector('ds-nav-list');
list.renderItem = (story) => { /* return the row's content: an element or text */ };
list.itemKey = (story) => story.id;
list.value = stories;
list.addEventListener('open', (e) => {
  const { item, index, event } = e.detail;
  // show `item` elsewhere; `event` is the click or keydown that opened it
  list.current = item.id;
});
```

| Member | Meaning |
|---|---|
| `value` | The items. A new value keeps the selection on the item with the same key, and drops it when that item is gone. |
| `renderItem(item)` | Returns a row's content. |
| `itemKey(item)` | Names an item, so the selection and `current` follow it. Defaults to the item. |
| `select(index, { scroll })` | Selects a row (`-1` for none) and scrolls it into view unless `scroll` is `false`. |
| `selectedIndex`, `selectedItem` | The selected row and its item. |
| `open(index, event)` | Opens a row as a click or Enter does, for a key of the page's own. |
| `indexOfKey(key)` | The row of the item with that key, or `-1`. |
| `current` | The key of the item showing elsewhere. Its row keeps a bar at its left edge. |

A click selects a row and opens it. Enter or `o` opens the selected row. `j`/`k` or ↓/↑
move the selection, and `g`/`G` or Home/End jump to the ends. The keys work while the list
has focus. With the `page-keys` attribute, they work anywhere in the page except in a text
field, which suits a page that is mostly the list. Enter on a focused button or link keeps
its own meaning there. A key the page has already handled
(`preventDefault`) is left alone, so the page can bind keys of its own.

Each row is an `<li>` with class `selected` while selected and `current` while current. The
list's own styles never win over a page's, so a page can restyle the rows freely. Inside a
row, `var(--ds-nav-muted)` is the color for secondary text. It is toned to the selection's
text color while the row is selected.

## Building elements

`dsEl(tag, attrs, ...children)` creates an element, sets its attributes and appends its
children in one call:

```js
dsEl('div', { class: 'story' },
  dsEl('span', { class: 'title' }, story.title),
  story.url && dsEl('span', { class: 'domain', title: story.url }, host));
```

- An attribute whose value is `null`, `undefined` or `false` is left off, and `true` sets it
  empty (`{ hidden: true }`).
- A child is a string or a node. A `null` or `false` child is skipped, so either can be
  written conditionally.
- Strings are added as text and never parsed as HTML, so content from the network can't
  inject markup.

## Layout

- `<ds-settings>` — a settings page's centered column.
- `<ds-section label description>` — a titled group.
- `<ds-row label description>` — a setting: name and description on the left, the control
  you put inside it on the right. Add class `stacked` for a full-width control.
- `<ds-button variant="quiet">` — a button labeled by its content. `disabled` turns it off.
- `<ds-save-state>` — a status line. Call `show(text)`, or
  `show(text, { error: true })` to show it in red.
- `<ds-search>`, `<ds-empty>` — a search field and the "nothing matches" message. Content
  placed inside `<ds-search>` sits beside the field, in the same sticky bar.
- `<ds-sticky-header>` — a bar that stays over the top of the page while it scrolls. The
  page's scroll padding follows the bar's height, so anything scrolled into view stops below
  the bar instead of under it: a `<ds-nav-list>`'s selected row, a focused field, a
  `#fragment` link, a Find match. Style its padding, border and layout as you like.

## Mockups

These elements draw macOS chrome in the page, for designing a window or showing one off:

```html
<ds-bg-grid for="about"></ds-bg-grid>

<ds-window id="about" width="320" height="420" modal>
  <ds-squircle size="96" src="icon.png"></ds-squircle>
  …
</ds-window>
```

- `<ds-window caption width height modal>` — a window: a title bar with traffic lights and
  an optional centered `caption`, over a body that holds the element's content as a
  column. `modal` leaves only the close light lit, as on a dialog. `width` and `height`
  are in px; without them the window fits its content.
- `<ds-squircle size color src>` — the rounded-square shape of a macOS app icon, `size` px
  wide (80 by default), filled with `color` or clipping the image at `src`.
- `<ds-bg-grid for>` — a drafting grid fixed behind the page, with lines every 20px and
  stronger ones every 100px, drawn in the theme's text color. `for` names an element whose
  edges the lines run along, so it sits square on the grid.

## Settings pages from a schema

`dsRenderSettings(container, schema, options)` builds a whole settings page into
`container`. Deepscape's own Settings window is built this way.

```js
const form = dsRenderSettings(document.querySelector('ds-settings'), [
  { name: 'Playback', settings: [
    { key: 'volume', name: 'Volume', control: 'slider', min: 0, max: 100, unit: '%', default: 100 },
    { key: 'autoplay', name: 'Autoplay', control: 'toggle', default: false },
  ] },
], {
  values: savedSettings,
  onChange: (key, value) => save(key, value),
});
```

**Schema.** The schema is an array of sections, each `{ name, description?, settings }`.
Each setting has these fields:

- `key` and `control` are required. Built-in controls: `toggle`, `integer`, `number`,
  `slider`, `picker`, `text`, `textarea`, `color`, `color-pair`.
- `name`, `description` and `default` are optional. A description may use simple HTML:
  links, emphasis, code, lists. While a built-in control's value differs from its `default`,
  its row shows a “Default: On” label (a picker's option label, a number with its unit) beside
  the key; clicking it restores the default. A description doesn't repeat the default, and
  ends with a period.
- `options` lists a picker's choices. An option's `notice` is shown under the row while
  that option is selected.
- `min`, `max`, `step`, `unit` and `placeholder` apply to the matching controls.
- `dependsOn` names a setting; while that one is off, this row is dimmed.
- `layout: "stacked"` puts the control on its own line under the label.

**Options.**

- `values` — the current values by key. A missing key takes its `default`.
- `onChange(key, value)` — called on every edit.
- `search: true` — adds a search field that filters the rows, with a **Show changed only**
  toggle beside it.
- `showKeys: true` — shows each setting's key under its name.
- `baseline: { label, resetTitle, none }` — replaces the wording around defaults, for a page whose
  rows go back to something else: the label before the value (“Default”), its tooltip, and the
  message when **Show changed only** finds nothing.

**Return value.** The call returns:

- `form.values` — the values as edited.
- `form.control(key)` — the element that edits `key`.
- `form.setValue(key, value)` — updates a control without reporting a change.
- `form.setOptions(key, options)` — replaces a picker's choices.
- `form.setDefaults(values)` — replaces the defaults that rows are compared with and reset to.
- `form.reveal(key)` — scrolls to a setting and highlights it, clearing a filter that hides it.

### Custom controls

A setting whose `control` names a custom element is edited by that element. This works
for any value the built-in controls can't edit, such as a list of records. Define the
element before calling `dsRenderSettings`. The renderer then:

1. creates the element,
2. sets its `setting` property (the schema entry) and its `value`,
3. treats each `change` CustomEvent the element dispatches on itself as the key's new
   value.

The element can send other events too, for actions such as "restore defaults". The page
listens for them through `form.control(key)`.

```js
customElements.define('my-item-list', class extends HTMLElement {
  set value(items) { /* render the items */ }
  get value() { /* the items as edited */ }
  // on each edit:
  //   this.dispatchEvent(new CustomEvent('change', { detail: this.value }));
});

dsRenderSettings(container, [
  { name: 'Items', settings: [{ key: 'items', control: 'my-item-list', layout: 'stacked' }] },
], { values, onChange });
```

Next: [Printing](printing.md)
