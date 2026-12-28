// Deepscape's UI components: custom elements drawn in the theme's colors and fonts (the
// `--deepscape-*` variables of deepscape://theme.css). Deepscape's own pages and plugin apps'
// pages share them, loading this file as deepscape://ui/ui.js; deepscape://ui/settings.js
// builds a whole settings page out of them. An app's page runs against whatever copy the
// installed Deepscape ships, so elements, attributes and events are only ever added.
//
// A control takes its value through the `value` property (or its attribute) and reports an
// edit with a `change` CustomEvent whose `detail` is the new value; assigning `value` never
// fires one. Elements render into the light DOM, so a page's own CSS can restyle them. Each
// builds itself once: moving it in the document (reordering a list, say) keeps its state.
// See docs/webapi/ui-components.md.

// The superellipse of a macOS app icon in a unit box, as a CSS mask for ds-squircle.
const _squircleMask = `url("data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 1 1'%3E%3Cpath d='M1 .5.9997.4107.9986.3674.9969.333.9945.3035.9914.2772.9876.2534.9831.2315.9779.2112.972.1923.9654.1747.958.1581.95.1426.9411.1281.9316.1145.9213.1017.9102.0898.8983.0787.8855.0684.8719.0589.8574.05.8419.042.8253.0346.8077.028.7888.0221.7685.0169.7466.0124.7228.0086.6965.0055.667.0031.6326.0014.5893.0003.5 0 .4107.0003.3674.0014.333.0031.3035.0055.2772.0086.2534.0124.2315.0169.2112.0221.1923.028.1747.0346.1581.042.1426.05.1281.0589.1145.0684.1017.0787.0898.0898.0787.1017.0684.1145.0589.1281.05.1426.042.1581.0346.1747.028.1923.0221.2112.0169.2315.0124.2534.0086.2772.0055.3035.0031.333.0014.3674.0003.4107 0 .5.0003.5893.0014.6326.0031.667.0055.6965.0086.7228.0124.7466.0169.7685.0221.7888.028.8077.0346.8253.042.8419.05.8574.0589.8719.0684.8855.0787.8983.0898.9102.1017.9213.1145.9316.1281.9411.1426.95.1581.958.1747.9654.1923.972.2112.9779.2315.9831.2534.9876.2772.9914.3035.9945.333.9969.3674.9986.4107.9997.5 1 .5893.9997.6326.9986.667.9969.6965.9945.7228.9914.7466.9876.7685.9831.7888.9779.8077.972.8253.9654.8419.958.8574.95.8719.9411.8855.9316.8983.9213.9102.9102.9213.8983.9316.8855.9411.8719.95.8574.958.8419.9654.8253.972.8077.9779.7888.9831.7685.9876.7466.9914.7228.9945.6965.9969.667.9986.6326.9997.5893Z'/%3E%3C/svg%3E")`;

// Component styles — scoped by tag name
const _styles = document.createElement('style');
_styles.textContent = `
  /* ds-settings — a settings page's centered column */
  ds-settings {
    display: flex;
    flex-direction: column;
    gap: 28px;
    box-sizing: border-box;
    max-width: 720px;
    margin: 0 auto;
    padding: 24px 32px;
  }

  /* ds-search */
  ds-search {
    display: flex;
    align-items: center;
    gap: 12px;
    position: sticky;
    top: 0;
    z-index: 10;
    padding: 16px 0 12px;
    background: var(--deepscape-bg);
  }
  ds-search::after {
    content: '';
    display: block;
    position: absolute;
    left: 0;
    right: 0;
    top: 100%;
    height: 16px;
    background: linear-gradient(var(--deepscape-bg), transparent);
    pointer-events: none;
  }
  ds-search .field {
    flex: 1;
    display: flex;
    align-items: center;
    gap: 6px;
    padding: 5px 10px;
    border-radius: 999px;
    background: color-mix(in srgb, var(--deepscape-bg) 88%, var(--deepscape-fg));
    border: 1px solid transparent;
    transition: border-color 0.15s;
  }
  ds-search .field:focus-within {
    border-color: color-mix(in srgb, var(--deepscape-bg) 50%, var(--deepscape-fg));
  }
  ds-search svg {
    flex-shrink: 0;
    width: 14px;
    height: 14px;
    color: var(--deepscape-text-secondary);
  }
  ds-search input {
    flex: 1;
    border: none;
    background: none;
    color: var(--deepscape-fg);
    font-family: var(--deepscape-font-regular);
    font-size: 12px;
    outline: none;
  }
  ds-search input::placeholder { color: var(--deepscape-text-secondary); }
  ds-search .filter {
    display: flex;
    align-items: center;
    gap: 8px;
    flex-shrink: 0;
    font-size: 12px;
    color: var(--deepscape-text-secondary);
    white-space: nowrap;
    cursor: pointer;
    user-select: none;
  }
  /* An inline toggle sits on the text baseline with descender space below it, which lifts it
     above the field's center line. */
  ds-search .filter ds-toggle { display: flex; }
  /* Flex centers a text's line box, whose leading and whole-pixel ascent/descent put the
     letters a fraction of a pixel off its middle. Trimmed to cap height above and the
     baseline below, the box is the capitals themselves, so they center on the toggle. */
  ds-search .filter span { display: block; text-box: trim-both cap alphabetic; }

  /* ds-section */
  ds-section { display: flex; flex-direction: column; gap: 10px; }
  ds-section[hidden] { display: none; }
  ds-section > .title {
    font-size: 11px;
    font-weight: 600;
    text-transform: uppercase;
    letter-spacing: 0.05em;
    color: var(--deepscape-selection-bg);
  }
  ds-section > .desc {
    font-size: 11px;
    line-height: 1.4;
    color: var(--deepscape-text-secondary);
  }

  /* ds-row */
  ds-row {
    display: flex;
    align-items: center;
    justify-content: space-between;
    min-height: 40px;
    gap: 24px;
  }
  ds-row[hidden] { display: none; }
  /* A dependent setting whose prerequisite is off: dimmed to show it's not currently in
     effect, but still interactive (the user may change it ahead of enabling the parent). */
  ds-row[dimmed] { opacity: 0.45; }
  ds-row > .info { display: flex; flex-direction: column; gap: 2px; min-width: 0; flex: 1; }
  ds-row .name { font-size: 13px; color: var(--deepscape-fg); }
  ds-row .desc { font-size: 11px; color: var(--deepscape-text-secondary); line-height: 1.4; white-space: pre-line; }
  /* Rich text from dsSafeHTML. The newlines between list tags would otherwise render as
     blank lines under pre-line, and default.css's paragraph and strong rules are sized
     for documents, not an 11px caption. */
  ds-row :is(.desc, .notice) :is(ul, ol) { white-space: normal; margin: 2px 0; padding-left: 16px; }
  ds-row :is(.desc, .notice) p { font: inherit; color: inherit; margin: 0 0 4px; }
  ds-row :is(.desc, .notice) p:last-child { margin-bottom: 0; }
  /* Bold matches the setting name's color, so it stands out against the secondary text. */
  ds-row :is(.desc, .notice) :is(strong, b) { color: var(--deepscape-fg); font-weight: 600; }
  ds-row :is(.desc, .notice) :is(code, kbd) { font-family: var(--deepscape-font-mono); font-size: 10px; padding: 0 3px; }
  /* The notice spans the full row beneath both the label and the control, so the row
     wraps and the notice takes a line of its own. */
  ds-row { flex-wrap: wrap; row-gap: 0; }
  ds-row > .notice {
    flex-basis: 100%;
    box-sizing: border-box;
    margin: 6px 0 4px;
    padding: 6px 10px;
    border: 1px solid color-mix(in srgb, var(--deepscape-bg) 80%, var(--deepscape-fg));
    border-radius: 4px;
    background: color-mix(in srgb, var(--deepscape-bg) 95%, var(--deepscape-fg));
    font-size: 11px;
    line-height: 1.4;
    color: var(--deepscape-text-secondary);
    white-space: pre-line;
  }
  ds-row > .notice[hidden] { display: none; }
  ds-row .meta { display: flex; flex-wrap: wrap; align-items: center; gap: 2px 8px; }
  ds-row .default {
    font-size: 10px;
    line-height: 1.4;
    color: var(--deepscape-text-secondary);
    padding: 0 5px;
    border: 1px solid color-mix(in srgb, var(--deepscape-bg) 80%, var(--deepscape-fg));
    border-radius: 4px;
    background: none;
    font-family: inherit;
    white-space: nowrap;
    cursor: pointer;
  }
  ds-row .default:hover {
    color: var(--deepscape-fg);
    border-color: color-mix(in srgb, var(--deepscape-bg) 55%, var(--deepscape-fg));
  }
  ds-row:not([modified]) .default, ds-row .default[hidden] { display: none; }
  /* A meta line holding only the hidden default would still take the info column's gap. */
  ds-row:not([modified]) .meta:not(:has(.key)) { display: none; }
  ds-row .default .swatch {
    display: inline-block;
    width: 9px;
    height: 9px;
    margin-right: 3px;
    border-radius: 50%;
    outline: 1px solid color-mix(in srgb, var(--deepscape-bg) 70%, var(--deepscape-fg));
    vertical-align: -1px;
  }
  ds-row .key { font-family: var(--deepscape-font-mono); font-size: 10px; color: var(--deepscape-text-secondary); opacity: 0.6; }
  ds-row > .control { flex-shrink: 0; }
  /* Points out the row a page scrolled to. The shadow reaches past the row's edges without
     moving its content. */
  ds-row.flash { border-radius: 4px; animation: ds-row-flash 1.6s ease-out; }
  @keyframes ds-row-flash {
    from, 40% {
      background: color-mix(in srgb, var(--deepscape-selection-bg) 25%, transparent);
      box-shadow: 0 0 0 6px color-mix(in srgb, var(--deepscape-selection-bg) 25%, transparent);
    }
  }

  /* ds-toggle */
  ds-toggle input {
    position: relative;
    width: 36px;
    height: 20px;
    appearance: none;
    -webkit-appearance: none;
    background: color-mix(in srgb, var(--deepscape-bg) 70%, var(--deepscape-fg));
    border-radius: 10px;
    cursor: pointer;
    transition: background 0.2s;
    border: none;
  }
  ds-toggle input::after {
    content: '';
    position: absolute;
    top: 2px;
    left: 2px;
    width: 16px;
    height: 16px;
    background: #fff;
    border-radius: 50%;
    transition: transform 0.2s;
  }
  ds-toggle input:checked { background: var(--deepscape-selection-bg); }
  ds-toggle input:checked::after { transform: translateX(16px); }
  ds-toggle input:focus-visible { outline: 1px solid color-mix(in srgb, var(--deepscape-bg) 50%, var(--deepscape-fg)); outline-offset: 1px; }

  /* ds-number */
  ds-number { display: inline-flex; font-size: 12px; }
  ds-number .wrap {
    display: flex;
    align-items: center;
    box-sizing: border-box;
    border: 1px solid color-mix(in srgb, var(--deepscape-bg) 80%, var(--deepscape-fg));
    border-radius: 4px;
    background: color-mix(in srgb, var(--deepscape-bg) 95%, var(--deepscape-fg));
    width: 72px;
  }
  ds-number .wrap:focus-within { border-color: color-mix(in srgb, var(--deepscape-bg) 50%, var(--deepscape-fg)); }
  ds-number input {
    box-sizing: border-box;
    flex: 1;
    min-width: 0;
    padding: 4px 8px;
    border: none;
    background: transparent;
    color: var(--deepscape-fg);
    font-family: var(--deepscape-font-mono);
    font-size: 12px;
    text-align: right;
    outline: none;
  }
  ds-number input::-webkit-inner-spin-button,
  ds-number input::-webkit-outer-spin-button { -webkit-appearance: none; margin: 0; }
  ds-number .unit { color: var(--deepscape-text-secondary); font-family: var(--deepscape-font-mono); font-size: 12px; padding-right: 8px; }

  /* A full-width control (a multi-line text, a list) stacks its row's label above it. */
  ds-row.stacked { flex-direction: column; align-items: stretch; gap: 8px; }
  ds-row.stacked > .control { width: 100%; }

  /* ds-textarea */
  ds-textarea textarea {
    box-sizing: border-box;
    width: 100%;
    min-height: 76px;
    resize: vertical;
    padding: 6px 8px;
    border: 1px solid color-mix(in srgb, var(--deepscape-bg) 80%, var(--deepscape-fg));
    border-radius: 4px;
    background: color-mix(in srgb, var(--deepscape-bg) 95%, var(--deepscape-fg));
    color: var(--deepscape-fg);
    font-family: var(--deepscape-font-mono);
    font-size: 12px;
    line-height: 1.5;
    outline: none;
  }
  ds-textarea textarea:focus { border-color: color-mix(in srgb, var(--deepscape-bg) 50%, var(--deepscape-fg)); }

  /* ds-picker */
  ds-picker select {
    box-sizing: border-box;
    /* Reset the native control so the custom styling below applies consistently
       across WebKit versions (older WebKit otherwise renders the native aqua
       pop-up and ignores the author background/border). */
    appearance: none;
    -webkit-appearance: none;
    padding: 4px 24px 4px 8px;
    height: 26px;
    border: 1px solid color-mix(in srgb, var(--deepscape-bg) 80%, var(--deepscape-fg));
    border-radius: 4px;
    /* Custom chevron (appearance:none removes the native one), plus the fill. */
    background:
      url("data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' width='8' height='5' viewBox='0 0 10 6'%3E%3Cpath d='M1 1l4 4 4-4' fill='none' stroke='%23888888' stroke-width='1.5' stroke-linecap='round' stroke-linejoin='round'/%3E%3C/svg%3E") no-repeat right 8px center,
      color-mix(in srgb, var(--deepscape-bg) 95%, var(--deepscape-fg));
    color: var(--deepscape-fg);
    font-family: var(--deepscape-font-regular);
    font-size: 12px;
    outline: none;
    cursor: pointer;
    max-width: 280px;
    text-overflow: ellipsis;
  }
  ds-picker select:focus { border-color: color-mix(in srgb, var(--deepscape-bg) 50%, var(--deepscape-fg)); }

  /* With the stepper attribute, the ← and → buttons continue the select's frame. */
  ds-picker[stepper] { display: inline-flex; }
  ds-picker[stepper] select { flex: 1; min-width: 0; border-radius: 4px 0 0 4px; }
  ds-picker .step {
    box-sizing: border-box;
    width: 28px;
    height: 26px;
    margin-left: -1px;
    padding: 0;
    border: 1px solid color-mix(in srgb, var(--deepscape-bg) 80%, var(--deepscape-fg));
    background: color-mix(in srgb, var(--deepscape-bg) 95%, var(--deepscape-fg));
    color: var(--deepscape-fg);
    font-family: var(--deepscape-font-regular);
    font-size: 12px;
  }
  ds-picker .step:last-child { border-radius: 0 4px 4px 0; }
  ds-picker .step:not([aria-disabled="true"]):hover { background: color-mix(in srgb, var(--deepscape-bg) 88%, var(--deepscape-fg)); }
  ds-picker .step[aria-disabled="true"] { color: color-mix(in srgb, var(--deepscape-bg) 65%, var(--deepscape-fg)); }
  ds-picker[stepper]:focus-within :is(select, .step) { border-color: color-mix(in srgb, var(--deepscape-bg) 50%, var(--deepscape-fg)); }

  /* ds-color */
  ds-color { display: flex; align-items: center; gap: 6px; }
  ds-color .wrap { display: flex; align-items: center; gap: 6px; }
  ds-color .swatch {
    box-sizing: border-box;
    width: 30px;
    height: 30px;
    border-radius: 50%;
    outline: 1px solid color-mix(in srgb, var(--deepscape-bg) 70%, var(--deepscape-fg));
    outline-offset: 1px;
    flex-shrink: 0;
    cursor: pointer;
  }
  ds-color input {
    box-sizing: border-box;
    width: 72px;
    padding: 4px 8px;
    border: 1px solid color-mix(in srgb, var(--deepscape-bg) 80%, var(--deepscape-fg));
    border-radius: 4px;
    background: color-mix(in srgb, var(--deepscape-bg) 95%, var(--deepscape-fg));
    color: var(--deepscape-fg);
    font-family: var(--deepscape-font-mono);
    font-size: 12px;
    outline: none;
  }
  ds-color input:focus { border-color: color-mix(in srgb, var(--deepscape-bg) 50%, var(--deepscape-fg)); }

  /* ds-text */
  ds-text input {
    box-sizing: border-box;
    width: 240px;
    padding: 4px 8px;
    border: 1px solid color-mix(in srgb, var(--deepscape-bg) 80%, var(--deepscape-fg));
    border-radius: 4px;
    background: color-mix(in srgb, var(--deepscape-bg) 95%, var(--deepscape-fg));
    color: var(--deepscape-fg);
    font-family: var(--deepscape-font-regular);
    font-size: 12px;
    outline: none;
  }
  ds-text input:focus { border-color: color-mix(in srgb, var(--deepscape-bg) 50%, var(--deepscape-fg)); }
  ds-text input::placeholder { color: var(--deepscape-text-secondary); }

  /* ds-color-pair */
  ds-color-pair { display: flex; align-items: center; gap: 0; }
  ds-color-pair > .bg { background: var(--deepscape-bg); padding: 8px 14px; border-radius: 6px; }

  /* ds-slider */
  ds-slider { display: flex; align-items: center; gap: 8px; }
  /* Drawn in ds-toggle's materials: the track in its off color, filled up to the thumb in
     its on color, and its white round knob. --fill (0–100%) is the value's position, which
     DsSlider keeps current. */
  ds-slider input {
    width: 160px;
    height: 16px;
    margin: 0;
    appearance: none;
    -webkit-appearance: none;
    background: transparent;
    cursor: pointer;
  }
  ds-slider input::-webkit-slider-runnable-track {
    height: 4px;
    border-radius: 2px;
    background: linear-gradient(to right,
      var(--deepscape-selection-bg) var(--fill, 0%),
      color-mix(in srgb, var(--deepscape-bg) 70%, var(--deepscape-fg)) var(--fill, 0%));
  }
  ds-slider input::-webkit-slider-thumb {
    -webkit-appearance: none;
    width: 16px;
    height: 16px;
    /* Centers the knob on the 4px track. */
    margin-top: -6px;
    border-radius: 50%;
    background: #fff;
    box-shadow: 0 0 0 0.5px rgb(0 0 0 / 0.15), 0 1px 3px rgb(0 0 0 / 0.3);
    transition: transform 0.15s;
  }
  ds-slider input:active::-webkit-slider-thumb { transform: scale(1.1); }
  ds-slider input:focus { outline: none; }
  ds-slider input:focus-visible::-webkit-slider-thumb {
    outline: 1px solid color-mix(in srgb, var(--deepscape-bg) 50%, var(--deepscape-fg));
    outline-offset: 1px;
  }
  ds-slider .value {
    min-width: 36px;
    font-family: var(--deepscape-font-mono);
    font-size: 12px;
    text-align: right;
    color: var(--deepscape-text-secondary);
  }

  /* ds-button */
  ds-button { display: inline-flex; }
  ds-button button {
    padding: 4px 12px;
    border: 1px solid color-mix(in srgb, var(--deepscape-bg) 80%, var(--deepscape-fg));
    border-radius: 4px;
    background: color-mix(in srgb, var(--deepscape-bg) 95%, var(--deepscape-fg));
    color: var(--deepscape-fg);
    font-family: var(--deepscape-font-regular);
    font-size: 12px;
  }
  ds-button button:hover { background: color-mix(in srgb, var(--deepscape-bg) 88%, var(--deepscape-fg)); }
  /* On the element as well as its button, so a click can't reach the element's listeners. */
  ds-button[disabled] { pointer-events: none; }
  ds-button button:disabled { opacity: 0.45; }
  ds-button button:focus-visible { outline: 1px solid color-mix(in srgb, var(--deepscape-bg) 50%, var(--deepscape-fg)); outline-offset: 1px; }
  ds-button[variant="quiet"] button { border-color: transparent; background: none; color: var(--deepscape-text-secondary); }
  ds-button[variant="quiet"] button:hover { color: var(--deepscape-fg); }

  /* ds-list — items, and any .row the page adds after them, share the columns: drag
     handle, the item's content, remove button. */
  ds-list { display: flex; flex-direction: column; gap: 6px; }
  ds-list > ol { display: flex; flex-direction: column; gap: 6px; margin: 0; padding: 0; list-style: none; }
  ds-list > ol:empty { display: none; }
  ds-list > ol > li,
  ds-list > .row {
    display: grid;
    grid-template-columns: 20px minmax(0, 1fr) 24px;
    align-items: center;
    gap: 8px;
    min-height: 32px;
    border-radius: 6px;
  }
  /* The item being dragged lifts off the list. */
  ds-list li.dragging {
    background: color-mix(in srgb, var(--deepscape-bg) 90%, var(--deepscape-fg));
    box-shadow: 0 4px 16px rgb(0 0 0 / 0.25);
  }
  ds-list :is(.handle, .remove) {
    display: flex;
    align-items: center;
    justify-content: center;
    width: 20px;
    height: 24px;
    padding: 0;
    border: 0;
    border-radius: 4px;
    background: none;
    color: var(--deepscape-text-secondary);
    font: inherit;
  }
  ds-list .handle { cursor: grab; touch-action: none; }
  ds-list li.dragging .handle { cursor: grabbing; }
  ds-list .remove { width: 24px; font-size: 16px; }
  ds-list :is(.handle, .remove):is(:hover, :focus-visible) {
    color: var(--deepscape-fg);
    outline: none;
    background: color-mix(in srgb, var(--deepscape-bg) 88%, var(--deepscape-fg));
  }
  ds-list .handle svg { width: 10px; height: 14px; }

  /* ds-nav-list — rows in the theme's selection colors, as a native list's. Every rule is
     wrapped in :where(), so a page's own row styles win whatever their specificity. A row's
     muted text uses --ds-nav-muted, which the selection tones to its own text color. The
     current row (the one showing elsewhere) keeps a bar at its left edge, drawn in the
     selection's text color while selected so it stays visible against the selection. */
  :where(ds-nav-list) { display: block; }
  :where(ds-nav-list:focus) { outline: none; }
  :where(ds-nav-list > ol) { margin: 0; padding: 0; list-style: none; }
  :where(ds-nav-list > ol > li) {
    --ds-nav-muted: var(--deepscape-text-secondary);
    padding: 0.4rem 1rem 0.4rem 0.65rem;
    border-left: 3px solid transparent;
    cursor: default;
    user-select: none;
    -webkit-user-select: none;
  }
  :where(ds-nav-list > ol > li:hover) {
    background: color-mix(in srgb, var(--deepscape-fg) 4%, transparent);
  }
  :where(ds-nav-list > ol > li.selected) {
    --ds-nav-muted: color-mix(in srgb, var(--deepscape-selection-fg) 70%, transparent);
    background: var(--deepscape-selection-bg);
    color: var(--deepscape-selection-fg);
  }
  :where(ds-nav-list > ol > li.current) { border-left-color: var(--deepscape-selection-bg); }
  :where(ds-nav-list > ol > li.current.selected) { border-left-color: var(--deepscape-selection-fg); }

  /* ds-sticky-header — a bar that stays over the top of the page while it scrolls. Wrapped in
     :where() like ds-nav-list, so a page's own bar styles win. */
  :where(ds-sticky-header) {
    display: block;
    position: sticky;
    top: 0;
    z-index: 1;
    background: var(--deepscape-bg);
  }

  /* ds-save-state */
  ds-save-state { font-size: 11px; color: var(--deepscape-text-secondary); }
  ds-save-state[error] { color: var(--deepscape-terminal-red); }

  /* ds-section-list */
  ds-section-list { display: flex; flex-direction: column; gap: 28px; }

  /* ds-empty */
  ds-empty {
    display: none;
    text-align: center;
    padding: 40px 0;
    color: var(--deepscape-text-secondary);
    font-size: 13px;
  }
  ds-empty[visible] { display: block; }

  /* ds-squircle */
  ds-squircle {
    display: block;
    flex-shrink: 0;
    width: 80px;
    height: 80px;
    -webkit-mask: ${_squircleMask} center / 100% 100% no-repeat;
    mask: ${_squircleMask} center / 100% 100% no-repeat;
  }
  ds-squircle > img { display: block; width: 100%; height: 100%; object-fit: cover; }

  /* ds-bg-grid — major lines every 100px over minor ones every 20px; background-position
     (set by the element) moves both, since 100 is a multiple of 20. */
  ds-bg-grid {
    --minor: color-mix(in srgb, var(--deepscape-fg) 3%, transparent);
    --major: color-mix(in srgb, var(--deepscape-fg) 6%, transparent);
    position: fixed;
    inset: 0;
    z-index: -1;
    pointer-events: none;
    background-image:
      linear-gradient(to right, var(--major) 1px, transparent 1px),
      linear-gradient(to bottom, var(--major) 1px, transparent 1px),
      linear-gradient(to right, var(--minor) 1px, transparent 1px),
      linear-gradient(to bottom, var(--minor) 1px, transparent 1px);
    background-size: 100px 100px, 100px 100px, 20px 20px, 20px 20px;
  }

  /* ds-window */
  ds-window {
    --ds-window-border: color-mix(in srgb, var(--deepscape-fg) 14%, var(--deepscape-bg));
    display: flex;
    flex-direction: column;
    box-sizing: border-box;
    overflow: hidden;
    border: 1px solid var(--ds-window-border);
    border-radius: 10px;
    background: var(--deepscape-bg);
    color: var(--deepscape-fg);
    font-family: var(--deepscape-font-regular);
    box-shadow: 0 30px 100px rgba(0, 0, 0, 0.25), 0 10px 40px rgba(0, 0, 0, 0.15);
  }
  ds-window > .titlebar {
    position: relative;
    display: flex;
    align-items: center;
    flex-shrink: 0;
    height: 32px;
    padding: 0 12px;
    background: color-mix(in srgb, var(--deepscape-fg) 4%, var(--deepscape-bg));
    border-bottom: 1px solid var(--ds-window-border);
  }
  ds-window[modal] > .titlebar { background: none; border-bottom: none; }
  ds-window > .titlebar > .lights { display: flex; gap: 8px; }
  ds-window > .titlebar > .lights > span { width: 14px; height: 14px; border-radius: 50%; }
  ds-window > .titlebar > .lights > .close { background: #ff5f57; }
  ds-window > .titlebar > .lights > .minimize { background: #febc2e; }
  ds-window > .titlebar > .lights > .zoom { background: #28c840; }
  ds-window[modal] > .titlebar > .lights > :not(.close) {
    background: color-mix(in srgb, var(--deepscape-fg) 25%, var(--deepscape-bg));
  }
  ds-window > .titlebar > .caption {
    position: absolute;
    left: 0;
    right: 0;
    text-align: center;
    font-size: 14px;
    font-weight: 600;
    color: var(--deepscape-text-secondary);
    pointer-events: none;
  }
  ds-window > .body { display: flex; flex-direction: column; flex: 1; min-height: 0; }
`;
document.head.appendChild(_styles);

// --- dsEl ---

// Builds an element: `dsEl('a', { class: 'title', href }, 'text', child…)`. An attribute
// whose value is null, undefined or false is left off, and true sets it empty; a null or
// false child is skipped, so either can be written conditionally. Text is set as text, never
// parsed as HTML, so content from the network can't inject markup.
function dsEl(tag, attrs, ...children) {
  const node = document.createElement(tag);
  for (const [key, value] of Object.entries(attrs || {})) {
    if (value != null && value !== false) node.setAttribute(key, value === true ? '' : value);
  }
  for (const child of children) {
    if (child != null && child !== false) node.append(child);
  }
  return node;
}

// --- dsSafeHTML ---

// Formatting a settings description or notice may use; any other element is unwrapped to
// its text. The allowlist is rebuilt into fresh nodes rather than filtered in place, so no
// attribute survives unless copied below (an `onclick` or `style` in a hand-edited schema).
const _SAFE_TAGS = new Set(['a', 'b', 'strong', 'i', 'em', 'u', 'code', 'kbd', 'br', 'p', 'ul', 'ol', 'li']);
// Elements whose text isn't prose, so unwrapping them would leak source code into the page.
const _DROP_TAGS = new Set(['script', 'style', 'template', 'iframe', 'object', 'embed', 'svg', 'math', 'noscript']);

// Parses `html` into a DocumentFragment holding only the safe subset above. DOMParser builds
// an inert document, so nothing in the input runs or loads while it's inspected. Links keep
// only http(s)/mailto hrefs and open in a new tab, so following one never replaces Settings;
// the theme editor is the one built-in page that can be linked.
function dsSafeHTML(html) {
  const source = new DOMParser().parseFromString(String(html), 'text/html').body;
  const out = document.createDocumentFragment();
  (function copy(from, to) {
    for (const node of from.childNodes) {
      if (node.nodeType === Node.TEXT_NODE) {
        to.appendChild(document.createTextNode(node.data));
        continue;
      }
      if (node.nodeType !== Node.ELEMENT_NODE) continue;
      const tag = node.localName;
      if (_DROP_TAGS.has(tag)) continue;
      if (!_SAFE_TAGS.has(tag)) { copy(node, to); continue; }
      const el = document.createElement(tag);
      if (tag === 'a') {
        const href = (node.getAttribute('href') || '').trim();
        if (href === 'deepscape://theme-editor') {
          // The page shows it through the bridge, which brings an open copy forward.
          el.setAttribute('href', href);
        } else if (/^(https?|mailto):/i.test(href)) {
          el.setAttribute('href', href);
          el.setAttribute('target', '_blank');
          el.setAttribute('rel', 'noopener noreferrer');
        }
      }
      copy(node, el);
      to.appendChild(el);
    }
  })(source, out);
  return out;
}

// --- <ds-search> ---

class DsSearch extends HTMLElement {
  connectedCallback() {
    if (this._input) return;
    // Content placed inside the element (e.g. a filter toggle) sits beside the field, in the
    // same sticky bar, so it stays reachable while the list scrolls.
    const extras = [...this.childNodes];
    this.innerHTML = `
      <div class="field">
        <svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round">
          <circle cx="6.5" cy="6.5" r="5"/>
          <line x1="10" y1="10" x2="14.5" y2="14.5"/>
        </svg>
        <input type="text" placeholder="Search" autocomplete="off">
      </div>
    `;
    this.append(...extras);
    this._input = this.querySelector('input');
    this._input.addEventListener('input', () => {
      this.dispatchEvent(new CustomEvent('search', { detail: this._input.value }));
    });
    // The input is built here, after parsing, where the native `autofocus` isn't reliably
    // honored, so the host's `autofocus` attribute is applied by hand. If the web view isn't
    // first responder yet, WebKit keeps the focused element and shows the caret once it is.
    if (this.hasAttribute('autofocus')) this._input.focus();
  }

  // Empties the field without reporting a search.
  clear() { this._input.value = ''; }
}
customElements.define('ds-search', DsSearch);

// --- <ds-section> ---

class DsSection extends HTMLElement {
  connectedCallback() {
    if (this._built) return;
    this._built = true;
    const title = document.createElement('div');
    title.className = 'title';
    title.textContent = this.getAttribute('label') || '';
    const desc = this.getAttribute('description');
    if (desc) {
      const descEl = document.createElement('div');
      descEl.className = 'desc';
      descEl.appendChild(dsSafeHTML(desc));
      this.prepend(descEl);
    }
    this.prepend(title);
  }
}
customElements.define('ds-section', DsSection);

// --- <ds-row> ---

class DsRow extends HTMLElement {
  static get observedAttributes() { return ['notice']; }

  // The notice follows the control's value (e.g. a picker option's `notice`), so it
  // re-renders on every attribute change rather than only at connect.
  attributeChangedCallback(name) {
    if (name === 'notice') this._renderNotice();
  }

  _renderNotice() {
    if (!this._notice) return;
    const html = this.getAttribute('notice');
    this._notice.replaceChildren(html ? dsSafeHTML(html) : '');
    this._notice.hidden = !html;
  }

  // The value the row resets to, as a node (or null for none), replaceable at any time.
  get defaultContent() { return this._defaultContent ?? null; }
  set defaultContent(node) {
    this._defaultContent = node;
    this._renderDefault();
  }

  _renderDefault() {
    if (!this._default) return;
    this._default.replaceChildren(
      `${this.getAttribute('default-label') || 'Default'}: `, this._defaultContent ?? '');
    this._default.hidden = !this._defaultContent;
  }

  // Highlights the row briefly.
  flash() {
    this.classList.remove('flash');
    void this.offsetWidth; // restarts the animation when it's already running
    this.classList.add('flash');
    this.addEventListener('animationend', () => this.classList.remove('flash'), { once: true });
  }

  connectedCallback() {
    if (this._notice) return;
    const children = [...this.childNodes];
    const label = this.getAttribute('label');
    const desc = this.getAttribute('description');
    const keyText = this.getAttribute('key');

    // A row of a control alone (a list under its section's title) has no info column.
    if (label || desc || keyText) {
      const info = document.createElement('div');
      info.className = 'info';

      const name = document.createElement('div');
      name.className = 'name';
      name.textContent = label || '';
      info.appendChild(name);

      if (desc) {
        const descEl = document.createElement('div');
        descEl.className = 'desc';
        descEl.appendChild(dsSafeHTML(desc));
        info.appendChild(descEl);
      }

      // The key and the default share a line under the description. The default label shows
      // only while the row is `modified` (its value differs from the default), so an
      // untouched setting stays uncluttered. `defaultContent` is a node, not an attribute,
      // since a color default carries a styled swatch that dsSafeHTML would strip (see
      // `_dsDefaultContent` in settings.js).
      const meta = document.createElement('div');
      meta.className = 'meta';
      if (keyText) {
        const key = document.createElement('span');
        key.className = 'key';
        key.textContent = keyText;
        meta.appendChild(key);
      }
      // A click asks the owner to restore the default (`dsRenderSettings` handles it).
      this._default = document.createElement('button');
      this._default.type = 'button';
      this._default.className = 'default';
      this._default.title = this.getAttribute('default-title') || 'Reset to default';
      this._default.addEventListener('click', () => this.dispatchEvent(new CustomEvent('reset')));
      this._renderDefault();
      meta.appendChild(this._default);
      info.appendChild(meta);
      this.appendChild(info);
    }

    const control = document.createElement('div');
    control.className = 'control';
    for (const child of children) control.appendChild(child);
    this.appendChild(control);

    this._notice = document.createElement('div');
    this._notice.className = 'notice';
    this.appendChild(this._notice);
    this._renderNotice();
  }
}
customElements.define('ds-row', DsRow);

// --- <ds-toggle> ---

class DsToggle extends HTMLElement {
  connectedCallback() {
    if (this._input) return;
    this.innerHTML = `<input type="checkbox" tabindex="0">`;
    this._input = this.querySelector('input');
    this._input.checked = this.value;
    this._input.addEventListener('change', (e) => {
      e.stopPropagation();
      this.value = this._input.checked;
      this.dispatchEvent(new CustomEvent('change', { detail: this.value }));
    });
  }

  get value() { return this.hasAttribute('checked'); }
  set value(on) {
    this.toggleAttribute('checked', !!on);
    if (this._input) this._input.checked = !!on;
  }
}
customElements.define('ds-toggle', DsToggle);

// --- <ds-number> ---

class DsNumber extends HTMLElement {
  connectedCallback() {
    if (this._input) return;
    const unit = this.getAttribute('unit') || '';
    this.innerHTML = `
      <div class="wrap">
        <input type="number">${unit ? `<span class="unit">${unit}</span>` : ''}
      </div>
    `;
    this._input = this.querySelector('input');
    const decimals = this._decimals();
    if (decimals > 0) this._input.step = Math.pow(10, -decimals);
    this._input.value = this.getAttribute('value') ?? '';
    if (this.hasAttribute('min')) this._input.min = this.getAttribute('min');
    if (this.hasAttribute('max')) this._input.max = this.getAttribute('max');
    this._input.addEventListener('change', (e) => {
      e.stopPropagation();
      // An entry that isn't a number reverts to the last value; one out of range is clamped.
      let v = this._parse(this._input.value);
      const min = this.hasAttribute('min') ? this._parse(this.getAttribute('min')) : null;
      const max = this.hasAttribute('max') ? this._parse(this.getAttribute('max')) : null;
      if (isNaN(v)) v = this._parse(this.getAttribute('value')) || 0;
      if (min != null && v < min) v = min;
      if (max != null && v > max) v = max;
      if (decimals > 0) v = parseFloat(v.toFixed(decimals));
      this.value = v;
      this.dispatchEvent(new CustomEvent('change', { detail: v }));
    });
  }

  _decimals() { return parseInt(this.getAttribute('decimals'), 10) || 0; }
  _parse(s) { return this._decimals() > 0 ? parseFloat(s) : parseInt(s, 10); }

  get value() { return this._parse(this.getAttribute('value')); }
  set value(v) {
    this.setAttribute('value', v);
    if (this._input) this._input.value = v;
  }
}
customElements.define('ds-number', DsNumber);

// --- <ds-picker> ---

// An option `{ separator: true }` draws a dividing line between groups of choices.
//
// With `stepper`, ← and → buttons and the arrow keys move to the previous or next choice, in
// place of the native ↑ and ↓, which open the list (Space still does). Each move first dispatches a
// cancelable `step` with `detail` -1 or 1, for a page that decides itself what comes next.
class DsPicker extends HTMLElement {
  static observedAttributes = ['options'];

  attributeChangedCallback(name, old, value) {
    if (this._select && value !== old) this._renderOptions();
  }

  _renderOptions() {
    const options = JSON.parse(this.getAttribute('options') || '[]');
    this._select.replaceChildren(...options.map((opt) => {
      if (opt.separator) return document.createElement('hr');
      const el = document.createElement('option');
      el.value = opt.value;
      el.textContent = opt.label;
      return el;
    }));
    this._show();
  }

  _show() {
    this._select.value = this.value;
    this._steps?.forEach((button) => {
      button.setAttribute('aria-disabled', !this._neighbor(Number(button.dataset.step)));
    });
  }

  _neighbor(direction) { return this._select.options[this._select.selectedIndex + direction]; }

  _step(direction) {
    const event = new CustomEvent('step', { detail: direction, cancelable: true });
    if (!this._neighbor(direction) || !this.dispatchEvent(event)) return;
    this.value = this._neighbor(direction).value;
    this.dispatchEvent(new CustomEvent('change', { detail: this.value }));
  }

  _addStepper() {
    this._steps = [[-1, '←', 'Previous'], [1, '→', 'Next']].map(([direction, label, title]) => {
      // Out of the tab order, since the focused list takes the arrow keys. At an end it's marked
      // disabled rather than being so: a disabled button swallows the press that keeps focus.
      const button = dsEl('button', { type: 'button', class: 'step', title, 'aria-label': title, tabindex: -1, 'data-step': direction }, label);
      button.addEventListener('mousedown', (e) => {
        e.preventDefault();
        this._select.focus();
      });
      button.addEventListener('click', () => this._step(direction));
      return button;
    });
    this.append(...this._steps);
    this._select.addEventListener('keydown', (e) => {
      if (e.metaKey || e.ctrlKey || e.altKey || e.shiftKey) return;
      const direction = { ArrowLeft: -1, ArrowUp: -1, ArrowRight: 1, ArrowDown: 1 }[e.key];
      if (!direction) return;
      e.preventDefault();
      this._step(direction);
    });
  }

  connectedCallback() {
    if (this._select) return;
    this.innerHTML = `<select></select>`;
    this._select = this.querySelector('select');
    if (this.hasAttribute('stepper')) this._addStepper();
    this._renderOptions();
    this._select.addEventListener('change', (e) => {
      e.stopPropagation();
      this.value = this._select.value;
      this.dispatchEvent(new CustomEvent('change', { detail: this.value }));
    });
  }

  get value() { return this.getAttribute('value') || ''; }
  set value(v) {
    this.setAttribute('value', v ?? '');
    if (this._select) this._show();
  }
}
customElements.define('ds-picker', DsPicker);

// --- <ds-color> ---

class DsColor extends HTMLElement {
  connectedCallback() {
    if (this._input) return;
    const theme = this.getAttribute('theme');
    this.innerHTML = `
      <div class="wrap"${theme ? ` data-theme="${theme}"` : ''}>
        <div class="swatch"></div>
        <input type="text">
      </div>
    `;
    this._swatch = this.querySelector('.swatch');
    this._input = this.querySelector('input');
    this._show(this.value);
    // A typed color commits once it's a full #rrggbb; anything else reverts to the last one.
    this._input.addEventListener('change', (e) => {
      e.stopPropagation();
      const v = this._input.value.trim().toLowerCase();
      if (/^#[0-9a-f]{6}$/.test(v)) this._commit(v);
      else this._show(this.value);
    });
    // The native picker exists only where Deepscape's bridge does (deepscape:// pages);
    // elsewhere the swatch only shows the color.
    this._swatch.addEventListener('click', () => {
      if (!window.deepscape?.showColorPicker) return;
      window.deepscape.showColorPicker(this._input.value, (liveColor) => this._commit(liveColor))
        .then((finalColor) => { if (finalColor) this._commit(finalColor); });
    });
  }

  _show(v) {
    if (!this._input) return;
    this._swatch.style.background = v;
    this._input.value = v;
  }

  _commit(v) {
    this.value = v;
    this.dispatchEvent(new CustomEvent('change', { detail: v }));
  }

  get value() { return this.getAttribute('value') || '#000000'; }
  set value(v) {
    this.setAttribute('value', v);
    this._show(v);
  }
}
customElements.define('ds-color', DsColor);

// --- <ds-text> ---

class DsText extends HTMLElement {
  connectedCallback() {
    if (this._input) return;
    this.innerHTML = `<input type="text">`;
    this._input = this.querySelector('input');
    this._input.value = this.value;
    const ph = this.getAttribute('placeholder');
    if (ph) this._input.placeholder = ph;
    this._input.addEventListener('change', (e) => {
      e.stopPropagation();
      this.value = this._input.value;
      this.dispatchEvent(new CustomEvent('change', { detail: this.value }));
    });
  }

  get value() { return this.getAttribute('value') || ''; }
  set value(v) {
    this.setAttribute('value', v ?? '');
    if (this._input) this._input.value = v ?? '';
  }
}
customElements.define('ds-text', DsText);

// --- <ds-textarea> ---

class DsTextarea extends HTMLElement {
  connectedCallback() {
    if (this._input) return;
    this.innerHTML = `<textarea spellcheck="false" autocomplete="off"></textarea>`;
    this._input = this.querySelector('textarea');
    this._input.value = this.value;
    const ph = this.getAttribute('placeholder');
    if (ph) this._input.placeholder = ph;
    // Commit on blur (the native `change` event), not on every keystroke, so a
    // multi-line list is saved once the user finishes editing it.
    this._input.addEventListener('change', (e) => {
      e.stopPropagation();
      this.value = this._input.value;
      this.dispatchEvent(new CustomEvent('change', { detail: this.value }));
    });
  }

  get value() { return this.getAttribute('value') || ''; }
  set value(v) {
    this.setAttribute('value', v ?? '');
    if (this._input) this._input.value = v ?? '';
  }
}
customElements.define('ds-textarea', DsTextarea);

// --- <ds-color-pair> ---

// A color for the light theme and one for the dark, each shown on its theme's background.
// Its value is `{ light, dark }`.
class DsColorPair extends HTMLElement {
  connectedCallback() {
    if (this._light) return;
    this.innerHTML = `
      <div class="bg" data-theme="light"><ds-color class="light" theme="light"></ds-color></div>
      <div class="bg" data-theme="dark"><ds-color class="dark" theme="dark"></ds-color></div>
    `;
    this._light = this.querySelector('ds-color.light');
    this._dark = this.querySelector('ds-color.dark');
    this._light.value = this.getAttribute('light') || '#000000';
    this._dark.value = this.getAttribute('dark') || '#000000';
    this._light.addEventListener('change', () => this._emit());
    this._dark.addEventListener('change', () => this._emit());
  }

  _emit() {
    this.setAttribute('light', this._light.value);
    this.setAttribute('dark', this._dark.value);
    this.dispatchEvent(new CustomEvent('change', { detail: this.value }));
  }

  get value() {
    return { light: this.getAttribute('light') || '#000000', dark: this.getAttribute('dark') || '#000000' };
  }
  set value(v) {
    this.setAttribute('light', v?.light || '#000000');
    this.setAttribute('dark', v?.dark || '#000000');
    if (this._light) {
      this._light.value = this.getAttribute('light');
      this._dark.value = this.getAttribute('dark');
    }
  }
}
customElements.define('ds-color-pair', DsColorPair);

// --- <ds-slider> ---

// A range with its value shown beside it, followed by `unit`. It reports `change` while it
// moves, so whatever it controls follows the drag; a page saving each change debounces.
class DsSlider extends HTMLElement {
  connectedCallback() {
    if (this._input) return;
    this.innerHTML = `<input type="range"><span class="value"></span>`;
    this._input = this.querySelector('input');
    this._label = this.querySelector('.value');
    for (const name of ['min', 'max', 'step']) {
      if (this.hasAttribute(name)) this._input[name] = this.getAttribute(name);
    }
    this._show(this.value);
    this._input.addEventListener('input', () => {
      this.value = Number(this._input.value);
      this.dispatchEvent(new CustomEvent('change', { detail: this.value }));
    });
    // The range's own change (on release) would reach the page as a second, detail-less one.
    this._input.addEventListener('change', (e) => e.stopPropagation());
  }

  _show(v) {
    if (!this._input) return;
    this._input.value = v;
    // The input clamps and steps the value, so the fill follows the position it shows.
    const min = Number(this._input.min || 0);
    const max = Number(this._input.max || 100);
    const fill = max > min ? (Number(this._input.value) - min) / (max - min) * 100 : 0;
    this._input.style.setProperty('--fill', `${fill}%`);
    this._label.textContent = `${v}${this.getAttribute('unit') || ''}`;
  }

  get value() { return Number(this.getAttribute('value') ?? 0); }
  set value(v) {
    this.setAttribute('value', v);
    this._show(this.value);
  }
}
customElements.define('ds-slider', DsSlider);

// --- <ds-button> ---

// A button labeled by its content; `variant="quiet"` drops the fill and border. A click on
// it reaches listeners on the element, except while it's `disabled`.
class DsButton extends HTMLElement {
  static observedAttributes = ['disabled'];

  attributeChangedCallback() {
    if (this._button) this._button.disabled = this.disabled;
  }

  get disabled() { return this.hasAttribute('disabled'); }
  set disabled(on) { this.toggleAttribute('disabled', !!on); }

  connectedCallback() {
    if (this._button) return;
    this._button = document.createElement('button');
    this._button.type = 'button';
    this._button.disabled = this.disabled;
    this._button.append(...this.childNodes);
    this.appendChild(this._button);
    // Written in a page's HTML after this script has loaded, the element connects at its opening
    // tag, before its label is parsed. The label then lands beside the button, so it's moved in.
    if (document.readyState === 'loading') {
      document.addEventListener('DOMContentLoaded', () => {
        this._button.append(...[...this.childNodes].filter((node) => node !== this._button));
      }, { once: true });
    }
  }
}
customElements.define('ds-button', DsButton);

// --- <ds-list> ---

// A reorderable list: each item gets a drag handle (also moved with ↑ ↓ while focused) and a
// remove button around the content `renderItem(item)` returns. Its value is the items, in
// order; a move or a removal reports `change` with the new order. `item-label` names an item
// for the buttons' labels ("Move station"). Children the page puts in the element follow the
// items; one with class `row` lines up with the items' columns.
class DsList extends HTMLElement {
  constructor() {
    super();
    this._items = [];
    this._itemOf = new WeakMap();
    this.renderItem = (item) => document.createTextNode(String(item));
  }

  connectedCallback() {
    if (this._list) return;
    this._list = document.createElement('ol');
    this.prepend(this._list);
    this._render();
  }

  get value() { return [...this._items]; }
  set value(items) {
    this._items = [...(items || [])];
    this._render();
  }

  _render() {
    if (!this._list) return;
    this._list.replaceChildren(...this._items.map((item) => this._row(item)));
  }

  _row(item) {
    const label = this.getAttribute('item-label') || 'item';
    const li = document.createElement('li');
    this._itemOf.set(li, item);

    const handle = document.createElement('button');
    handle.type = 'button';
    handle.className = 'handle';
    handle.title = 'Drag to move, or press ↑ ↓';
    handle.setAttribute('aria-label', `Move ${label}`);
    handle.innerHTML = _HANDLE_ICON;
    handle.addEventListener('pointerdown', (e) => this._startDrag(e, li));
    handle.addEventListener('keydown', (e) => {
      const step = e.key === 'ArrowUp' ? -1 : e.key === 'ArrowDown' ? 1 : 0;
      if (!step) return;
      e.preventDefault();
      const sibling = step < 0 ? li.previousElementSibling : li.nextElementSibling;
      if (!sibling) return;
      this._list.insertBefore(li, step < 0 ? sibling : sibling.nextElementSibling);
      // Moving the row takes the focus off its handle.
      handle.focus();
      this._commitOrder();
    });

    const content = document.createElement('div');
    content.className = 'content';
    content.append(this.renderItem(item));

    const remove = document.createElement('button');
    remove.type = 'button';
    remove.className = 'remove';
    remove.title = `Remove ${label}`;
    remove.setAttribute('aria-label', `Remove ${label}`);
    remove.textContent = '×';
    remove.addEventListener('click', () => {
      li.remove();
      this._commitOrder();
    });

    li.append(handle, content, remove);
    return li;
  }

  // Reads the order back from the rows, which moves and removals rearrange in place, so the
  // content renderItem built (and anything typed into it) carries over.
  _commitOrder() {
    this._items = [...this._list.children].map((li) => this._itemOf.get(li));
    this.dispatchEvent(new CustomEvent('change', { detail: this.value }));
  }

  // The handle drags its row: the row follows the pointer, and the rows it passes make way.
  // The new order is reported on release.
  _startDrag(e, li) {
    if (e.button !== 0) return;
    e.preventDefault();
    const before = li.nextElementSibling;
    const startY = e.clientY;
    li.classList.add('dragging');

    // How far reflows have moved the row from where the drag started, so the transform
    // keeps it under the pointer.
    let reflow = 0;
    const onMove = (event) => {
      li.style.transform = `translateY(${event.clientY - startY - reflow}px)`;
      // The row goes before the first other row whose middle is below the pointer.
      const anchor = [...this._list.children].find((other) => {
        if (other === li) return false;
        const box = other.getBoundingClientRect();
        return event.clientY < box.top + box.height / 2;
      }) || null;
      if (li.nextElementSibling === anchor) return;
      const top = li.getBoundingClientRect().top;
      this._list.insertBefore(li, anchor);
      reflow += li.getBoundingClientRect().top - top;
      li.style.transform = `translateY(${event.clientY - startY - reflow}px)`;
    };

    const onUp = () => {
      removeEventListener('pointermove', onMove);
      removeEventListener('pointerup', onUp);
      removeEventListener('pointercancel', onUp);
      li.classList.remove('dragging');
      li.style.transform = '';
      if (li.nextElementSibling !== before) this._commitOrder();
    };

    // Followed on the window: moving the row out and back into the list releases any
    // pointer capture its handle held, after which the pointer's events target whatever
    // lies under it.
    addEventListener('pointermove', onMove);
    addEventListener('pointerup', onUp);
    addEventListener('pointercancel', onUp);
  }
}
const _HANDLE_ICON = '<svg viewBox="0 0 10 14" fill="currentColor" aria-hidden="true">'
  + [2, 7, 12].map((y) => `<circle cx="2.5" cy="${y}" r="1.3"/><circle cx="7.5" cy="${y}" r="1.3"/>`).join('')
  + '</svg>';
customElements.define('ds-list', DsList);

// --- <ds-nav-list> ---

// A list driven like a native one: a click or the keys select a row, and opening it — a
// click, Enter or `o` — dispatches `open` with `{ item, index, event }` in its detail, for
// the page to act on (show the item in another pane, enter a folder). `event` is the click
// or keydown, so the page can tell a modified click apart. Each row holds what
// `renderItem(item)` returns; `itemKey(item)` names an item (its id, its path) for the
// selection and `current` to follow across a new value.
//
// Keys: j/k or ↓/↑ move the selection, g/G or Home/End jump to the ends. They reach the list
// while it has focus, or anywhere in the page with the `page-keys` attribute — for a page
// that is the list — except in a text field, and Enter on a focused button or link, which
// keeps its own meaning. A key already handled (preventDefault) before it reaches the list is
// left alone.
class DsNavList extends HTMLElement {
  constructor() {
    super();
    this._items = [];
    this._selected = -1;
    this._current = null;
    this.renderItem = (item) => document.createTextNode(String(item));
    this.itemKey = (item) => item;
    this._onKey = (e) => this._key(e);
  }

  connectedCallback() {
    if (!this._list) {
      this._list = document.createElement('ol');
      this.prepend(this._list);
      this._list.addEventListener('click', (e) => {
        const li = e.target.closest('li');
        if (!li || li.parentElement !== this._list || e.button !== 0) return;
        const index = this._indexOf(li);
        this.select(index, { scroll: false });
        this.open(index, e);
      });
      this._render();
    }
    if (!this.hasAttribute('page-keys') && !this.hasAttribute('tabindex')) this.tabIndex = 0;
    (this.hasAttribute('page-keys') ? document : this).addEventListener('keydown', this._onKey);
  }

  disconnectedCallback() {
    document.removeEventListener('keydown', this._onKey);
    this.removeEventListener('keydown', this._onKey);
  }

  get value() { return [...this._items]; }
  // A new value keeps the selection on the item with the same key, wherever it moved, and
  // drops it when that item is gone.
  set value(items) {
    const key = this.selectedItem === undefined ? undefined : this.itemKey(this.selectedItem);
    this._items = [...(items || [])];
    this._selected = key === undefined ? -1 : this.indexOfKey(key);
    this._render();
  }

  get selectedIndex() { return this._selected; }
  get selectedItem() { return this._items[this._selected]; }

  indexOfKey(key) {
    return this._items.findIndex((item) => this.itemKey(item) === key);
  }

  // Selects row `index` (-1 for none), scrolling it into view unless `scroll` is false.
  select(index, { scroll = true } = {}) {
    if (index < -1 || index >= this._items.length) return;
    this._rowAt(this._selected)?.classList.remove('selected');
    this._selected = index;
    const li = this._rowAt(index);
    if (!li) return;
    li.classList.add('selected');
    if (scroll) li.scrollIntoView({ block: 'nearest' });
  }

  // The key of the item showing elsewhere, marked by the bar at its row's edge; null for none.
  get current() { return this._current; }
  set current(key) {
    this._current = key;
    if (!this._list) return;
    for (const li of this._list.children) {
      li.classList.toggle('current', key != null && this.itemKey(this._items[this._indexOf(li)]) === key);
    }
  }

  _render() {
    if (!this._list) return;
    this._list.replaceChildren(...this._items.map((item, i) => this._row(item, i)));
  }

  _row(item, index) {
    const li = document.createElement('li');
    if (index === this._selected) li.classList.add('selected');
    if (this._current != null && this.itemKey(item) === this._current) li.classList.add('current');
    li.append(this.renderItem(item));
    return li;
  }

  _rowAt(index) { return index >= 0 && this._list ? this._list.children[index] : undefined; }
  _indexOf(li) { return Array.prototype.indexOf.call(this._list.children, li); }

  // Opens row `index` as a click or Enter does: dispatches `open` for it. `event` is what
  // opened it, passed on in the detail.
  open(index, event) {
    const item = this._items[index];
    if (item === undefined) return;
    this.dispatchEvent(new CustomEvent('open', { detail: { item, index, event } }));
  }

  _key(e) {
    if (e.defaultPrevented || e.metaKey || e.ctrlKey || e.altKey) return;
    if (e.target.closest?.('input, textarea, select, [contenteditable]')) return;
    if (e.key === 'Enter' && e.target.closest?.('button, a[href], summary')) return;
    const last = this._items.length - 1;
    switch (e.key) {
      case 'j': case 'ArrowDown': this.select(Math.min(last, this._selected + 1)); break;
      case 'k': case 'ArrowUp': this.select(Math.max(0, this._selected - 1)); break;
      case 'g': case 'Home': this.select(Math.min(0, last)); break;
      case 'G': case 'End': this.select(last); break;
      case 'Enter': case 'o': this.open(this._selected, e); break;
      default: return;
    }
    e.preventDefault();
  }
}
customElements.define('ds-nav-list', DsNavList);

// --- <ds-sticky-header> ---

// A bar stuck to the top of the page, and the page told so: the scrolling element's
// scroll-padding-top follows the bar's height, so whatever the page scrolls into view — a
// list's selected row, a focused field, a #fragment, a Find match — stops below the bar
// rather than under it. The height is watched, since the theme's font size and wrapping set it.
class DsStickyHeader extends HTMLElement {
  connectedCallback() {
    if (!this.hasAttribute('role')) this.setAttribute('role', 'banner');
    this._observer = new ResizeObserver(() => {
      document.scrollingElement.style.scrollPaddingTop = `${this.offsetHeight}px`;
    });
    this._observer.observe(this);
  }

  disconnectedCallback() {
    this._observer.disconnect();
    document.scrollingElement.style.scrollPaddingTop = '';
  }
}
customElements.define('ds-sticky-header', DsStickyHeader);

// --- <ds-save-state> ---

// A line telling how the last save went: `show('Saved')`, or `show(message, { error: true })`
// in the theme's red.
class DsSaveState extends HTMLElement {
  show(text, { error = false } = {}) {
    this.textContent = text;
    this.toggleAttribute('error', error);
  }
}
customElements.define('ds-save-state', DsSaveState);

// --- <ds-section-list> ---

class DsSectionList extends HTMLElement {
  connectedCallback() {}
}
customElements.define('ds-section-list', DsSectionList);

// --- <ds-empty> ---

class DsEmpty extends HTMLElement {
  connectedCallback() {
    if (!this.textContent.trim()) {
      this.textContent = 'No matching settings';
    }
  }
}
customElements.define('ds-empty', DsEmpty);

// --- <ds-squircle> ---

// The rounded-square shape of a macOS app icon, `size` px wide (80 by default), filled with
// `color` or clipping the image at `src`.
class DsSquircle extends HTMLElement {
  static observedAttributes = ['size', 'color', 'src'];

  attributeChangedCallback(name, old, value) {
    if (name === 'size') {
      this.style.width = this.style.height = value ? `${value}px` : '';
    } else if (name === 'color') {
      this.style.background = value ?? '';
    } else if (value) {
      if (!this._img) this._img = this.appendChild(document.createElement('img'));
      this._img.src = value;
    } else {
      this._img?.remove();
      this._img = null;
    }
  }
}
customElements.define('ds-squircle', DsSquircle);

// --- <ds-bg-grid> ---

// A drafting grid fixed behind the page. With `for`, its lines run along the edges of the
// element with that id, so a mockup sits square on the grid wherever the layout puts it.
class DsBgGrid extends HTMLElement {
  connectedCallback() {
    this._align = () => {
      const target = document.getElementById(this.getAttribute('for'));
      if (!target) return;
      const rect = target.getBoundingClientRect();
      this.style.backgroundPosition = `${Math.round(rect.left)}px ${Math.round(rect.top)}px`;
    };
    // The target moves when the window or anything laid out around it changes size.
    this._observer = new ResizeObserver(this._align);
    this._observer.observe(document.documentElement);
    window.addEventListener('resize', this._align);
    requestAnimationFrame(this._align);
  }

  disconnectedCallback() {
    this._observer.disconnect();
    window.removeEventListener('resize', this._align);
  }
}
customElements.define('ds-bg-grid', DsBgGrid);

// --- <ds-window> ---

// A macOS window drawn in the page, for mockups: a title bar with traffic lights and an
// optional centered `caption`, over a body holding the element's content. `modal` leaves
// only the close light lit, as on a dialog. `width` and `height` are in px; without them
// the window fits its content.
class DsWindow extends HTMLElement {
  static observedAttributes = ['width', 'height', 'caption'];

  connectedCallback() {
    if (this._body) return;
    this._caption = dsEl('span', { class: 'caption' });
    this._body = dsEl('div', { class: 'body' }, ...this.childNodes);
    this.append(
      dsEl('div', { class: 'titlebar' },
        dsEl('span', { class: 'lights' },
          dsEl('span', { class: 'close' }),
          dsEl('span', { class: 'minimize' }),
          dsEl('span', { class: 'zoom' })),
        this._caption),
      this._body);
    this._caption.textContent = this.getAttribute('caption') ?? '';
  }

  attributeChangedCallback(name, old, value) {
    if (name === 'caption') {
      if (this._caption) this._caption.textContent = value ?? '';
    } else {
      this.style[name] = value ? `${value}px` : '';
    }
  }
}
customElements.define('ds-window', DsWindow);
