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
      descEl.textContent = desc;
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
