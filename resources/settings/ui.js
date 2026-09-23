// Component styles — scoped by tag name
const _styles = document.createElement('style');
_styles.textContent = `
  /* ds-search */
  ds-search {
    display: block;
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

  /* ds-row */
  ds-row {
    display: flex;
    align-items: center;
    justify-content: space-between;
    min-height: 40px;
    gap: 24px;
  }
  ds-row[hidden] { display: none; }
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
  ds-row .key { font-family: var(--deepscape-font-mono); font-size: 10px; color: var(--deepscape-text-secondary); opacity: 0.6; }
  ds-row > .control { flex-shrink: 0; }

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

  /* ds-textarea — a full-width multi-line control, so its row stacks the label above it. */
  ds-row.stacked { flex-direction: column; align-items: stretch; gap: 8px; }
  ds-row.stacked > .control { width: 100%; }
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
  }
  ds-picker select:focus { border-color: color-mix(in srgb, var(--deepscape-bg) 50%, var(--deepscape-fg)); }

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

  /* ds-color-pair */
  ds-color-pair { display: flex; align-items: center; gap: 0; }
  ds-color-pair > .bg { background: var(--deepscape-bg); padding: 8px 14px; border-radius: 6px; }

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
`;
document.head.appendChild(_styles);

// --- dsSafeHTML ---

// Formatting a settings description or notice may use; any other element is unwrapped to
// its text. The allowlist is rebuilt into fresh nodes rather than filtered in place, so no
// attribute survives unless copied below (an `onclick` or `style` in a hand-edited schema).
const _SAFE_TAGS = new Set(['a', 'b', 'strong', 'i', 'em', 'u', 'code', 'kbd', 'br', 'p', 'ul', 'ol', 'li']);
// Elements whose text isn't prose, so unwrapping them would leak source code into the page.
const _DROP_TAGS = new Set(['script', 'style', 'template', 'iframe', 'object', 'embed', 'svg', 'math', 'noscript']);

// Parses `html` into a DocumentFragment holding only the safe subset above. DOMParser builds
// an inert document, so nothing in the input runs or loads while it's inspected. Links keep
// only http(s)/mailto hrefs and open in a new tab, so following one never replaces Settings.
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
        if (/^(https?|mailto):/i.test(href)) {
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
    this.innerHTML = `
      <div class="field">
        <svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round">
          <circle cx="6.5" cy="6.5" r="5"/>
          <line x1="10" y1="10" x2="14.5" y2="14.5"/>
        </svg>
        <input type="text" placeholder="Search" autocomplete="off">
      </div>
    `;
    this._input = this.querySelector('input');
    this._input.addEventListener('input', () => {
      this.dispatchEvent(new CustomEvent('search', { detail: this._input.value }));
    });
    // The input is built here, after parsing, where the native `autofocus` isn't reliably
    // honored, so the host's `autofocus` attribute is applied by hand. If the web view isn't
    // first responder yet, WebKit keeps the focused element and shows the caret once it is.
    if (this.hasAttribute('autofocus')) this._input.focus();
  }
}
customElements.define('ds-search', DsSearch);

// --- <ds-section> ---

class DsSection extends HTMLElement {
  connectedCallback() {
    const title = document.createElement('div');
    title.className = 'title';
    title.textContent = this.getAttribute('label') || '';
    this.insertBefore(title, this.firstChild);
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

  connectedCallback() {
    const children = [...this.childNodes];

    const info = document.createElement('div');
    info.className = 'info';

    const name = document.createElement('div');
    name.className = 'name';
    name.textContent = this.getAttribute('label') || '';
    info.appendChild(name);

    const desc = this.getAttribute('description');
    if (desc) {
      const descEl = document.createElement('div');
      descEl.className = 'desc';
      descEl.appendChild(dsSafeHTML(desc));
      info.appendChild(descEl);
    }

    const key = document.createElement('div');
    key.className = 'key';
    key.textContent = this.getAttribute('key') || '';
    info.appendChild(key);

    const control = document.createElement('div');
    control.className = 'control';
    for (const child of children) control.appendChild(child);

    this.appendChild(info);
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
    this.innerHTML = `<input type="checkbox" tabindex="0">`;
    this._input = this.querySelector('input');
    this._input.checked = this.hasAttribute('checked');
    this._input.addEventListener('change', (e) => {
      e.stopPropagation();
      this.toggleAttribute('checked', this._input.checked);
      this.dispatchEvent(new CustomEvent('change', { detail: this._input.checked }));
    });
  }
}
customElements.define('ds-toggle', DsToggle);

// --- <ds-number> ---

class DsNumber extends HTMLElement {
  connectedCallback() {
    const unit = this.getAttribute('unit') || '';
    this.innerHTML = `
      <div class="wrap">
        <input type="number">${unit ? `<span class="unit">${unit}</span>` : ''}
      </div>
    `;
    this._input = this.querySelector('input');
    this._decimals = parseInt(this.getAttribute('decimals'), 10) || 0;
    if (this._decimals > 0) this._input.step = Math.pow(10, -this._decimals);
    this._input.value = this.getAttribute('value') || '';
    if (this.hasAttribute('min')) this._input.min = this.getAttribute('min');
    if (this.hasAttribute('max')) this._input.max = this.getAttribute('max');
    this._input.addEventListener('change', (e) => {
      e.stopPropagation();
      const parse = this._decimals > 0 ? parseFloat : (s) => parseInt(s, 10);
      let v = parse(this._input.value);
      const def = parse(this.getAttribute('value')) || 0;
      const min = this.hasAttribute('min') ? parse(this.getAttribute('min')) : null;
      const max = this.hasAttribute('max') ? parse(this.getAttribute('max')) : null;
      if (isNaN(v)) v = def;
      if (min != null && v < min) v = min;
      if (max != null && v > max) v = max;
      if (this._decimals > 0) v = parseFloat(v.toFixed(this._decimals));
      this._input.value = v;
      this.dispatchEvent(new CustomEvent('change', { detail: v }));
    });
  }
}
customElements.define('ds-number', DsNumber);

// --- <ds-picker> ---

class DsPicker extends HTMLElement {
  connectedCallback() {
    this.innerHTML = `<select></select>`;
    this._select = this.querySelector('select');
    const options = JSON.parse(this.getAttribute('options') || '[]');
    const current = this.getAttribute('value') || '';
    for (const opt of options) {
      const el = document.createElement('option');
      el.value = opt.value;
      el.textContent = opt.label;
      if (opt.value === current) el.selected = true;
      this._select.appendChild(el);
    }
    this._select.addEventListener('change', (e) => {
      e.stopPropagation();
      this.dispatchEvent(new CustomEvent('change', { detail: this._select.value }));
    });
  }
}
customElements.define('ds-picker', DsPicker);

// --- <ds-color> ---

class DsColor extends HTMLElement {
  connectedCallback() {
    const theme = this.getAttribute('theme');
    this.innerHTML = `
      <div class="wrap"${theme ? ` data-theme="${theme}"` : ''}>
        <div class="swatch"></div>
        <input type="text">
      </div>
    `;
    this._swatch = this.querySelector('.swatch');
    this._input = this.querySelector('input');
    const initial = this.getAttribute('value') || '#000000';
    this._lastValid = initial;
    this._swatch.style.background = initial;
    this._input.value = initial;
    this._input.addEventListener('change', (e) => {
      e.stopPropagation();
      const v = this._input.value.trim().toLowerCase();
      if (/^#[0-9a-f]{6}$/.test(v)) {
        this._lastValid = v;
        this._swatch.style.background = v;
        this._input.value = v;
        this.dispatchEvent(new CustomEvent('change', { detail: v }));
      } else {
        this._input.value = this._lastValid;
      }
    });
    this._swatch.addEventListener('click', () => {
      if (!window.deepscape?.showColorPicker) return;
      window.deepscape.showColorPicker(this._input.value, (liveColor) => {
        this._lastValid = liveColor;
        this._swatch.style.background = liveColor;
        this._input.value = liveColor;
        this.dispatchEvent(new CustomEvent('change', { detail: liveColor }));
      }).then((finalColor) => {
        if (finalColor) {
          this._lastValid = finalColor;
          this._swatch.style.background = finalColor;
          this._input.value = finalColor;
          this.dispatchEvent(new CustomEvent('change', { detail: finalColor }));
        }
      });
    });
  }
}
customElements.define('ds-color', DsColor);

// --- <ds-text> ---

class DsText extends HTMLElement {
  connectedCallback() {
    this.innerHTML = `<input type="text">`;
    this._input = this.querySelector('input');
    this._input.value = this.getAttribute('value') || '';
    this._input.addEventListener('change', (e) => {
      e.stopPropagation();
      this.dispatchEvent(new CustomEvent('change', { detail: this._input.value }));
    });
  }
}
customElements.define('ds-text', DsText);

// --- <ds-textarea> ---

class DsTextarea extends HTMLElement {
  connectedCallback() {
    this.innerHTML = `<textarea spellcheck="false" autocomplete="off"></textarea>`;
    this._input = this.querySelector('textarea');
    this._input.value = this.getAttribute('value') || '';
    const ph = this.getAttribute('placeholder');
    if (ph) this._input.placeholder = ph;
    // Commit on blur (the native `change` event), not on every keystroke, so a
    // multi-line list is saved once the user finishes editing it.
    this._input.addEventListener('change', (e) => {
      e.stopPropagation();
      this.dispatchEvent(new CustomEvent('change', { detail: this._input.value }));
    });
  }
}
customElements.define('ds-textarea', DsTextarea);

// --- <ds-color-pair> ---

class DsColorPair extends HTMLElement {
  connectedCallback() {
    const lightVal = this.getAttribute('light') || '#000000';
    const darkVal = this.getAttribute('dark') || '#000000';
    this.innerHTML = `
      <div class="bg" data-theme="light"><ds-color class="light" theme="light" value="${lightVal}"></ds-color></div>
      <div class="bg" data-theme="dark"><ds-color class="dark" theme="dark" value="${darkVal}"></ds-color></div>
    `;
    this._light = this.querySelector('ds-color.light');
    this._dark = this.querySelector('ds-color.dark');
    this._light.addEventListener('change', () => this._emit());
    this._dark.addEventListener('change', () => this._emit());
  }
  _emit() {
    this.dispatchEvent(new CustomEvent('change', {
      detail: {
        light: this._light._input.value,
        dark: this._dark._input.value,
      }
    }));
  }
}
customElements.define('ds-color-pair', DsColorPair);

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
