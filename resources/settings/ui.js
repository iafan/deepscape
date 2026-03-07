// --- <ds-search> ---

class DsSearch extends HTMLElement {
  connectedCallback() {
    this.attachShadow({ mode: 'open' });
    this.shadowRoot.innerHTML = `
      <style>
        :host {
          display: block;
          position: sticky;
          top: 0;
          z-index: 10;
          padding: 16px 0 12px;
          background: var(--deepscape-bg);
        }
        :host::after {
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
        .field {
          display: flex;
          align-items: center;
          gap: 6px;
          padding: 5px 10px;
          border-radius: 999px;
          background: color-mix(in srgb, var(--deepscape-bg) 88%, var(--deepscape-text));
          border: 1px solid transparent;
          transition: border-color 0.15s;
        }
        .field:focus-within {
          border-color: color-mix(in srgb, var(--deepscape-bg) 50%, var(--deepscape-text));
        }
        svg {
          flex-shrink: 0;
          width: 14px;
          height: 14px;
          color: var(--deepscape-text-secondary);
        }
        input {
          flex: 1;
          border: none;
          background: none;
          color: var(--deepscape-text);
          font-family: var(--deepscape-font-regular);
          font-size: 12px;
          outline: none;
        }
        input::placeholder { color: var(--deepscape-text-secondary); }
      </style>
      <div class="field">
        <svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round">
          <circle cx="6.5" cy="6.5" r="5"/>
          <line x1="10" y1="10" x2="14.5" y2="14.5"/>
        </svg>
        <input type="text" placeholder="Search" autocomplete="off">
      </div>
    `;
    this._input = this.shadowRoot.querySelector('input');
    this._input.addEventListener('input', () => {
      this.dispatchEvent(new CustomEvent('search', { detail: this._input.value }));
    });
  }
}
customElements.define('ds-search', DsSearch);

// --- <ds-section> ---

class DsSection extends HTMLElement {
  connectedCallback() {
    this.attachShadow({ mode: 'open' });
    this.shadowRoot.innerHTML = `
      <style>
        :host { display: flex; flex-direction: column; gap: 10px; }
        :host([hidden]) { display: none; }
        .title {
          font-size: 11px;
          font-weight: 600;
          text-transform: uppercase;
          letter-spacing: 0.05em;
          color: color-mix(in srgb, #007AFF 80%, transparent);
        }
      </style>
      <div class="title"></div>
      <slot></slot>
    `;
    this.shadowRoot.querySelector('.title').innerHTML = this.getAttribute('label') || '';
  }
}
customElements.define('ds-section', DsSection);

// --- <ds-row> ---

class DsRow extends HTMLElement {
  connectedCallback() {
    this.attachShadow({ mode: 'open' });
    this.shadowRoot.innerHTML = `
      <style>
        :host {
          display: flex;
          align-items: center;
          justify-content: space-between;
          min-height: 40px;
          gap: 24px;
        }
        :host([hidden]) { display: none; }
        .info { display: flex; flex-direction: column; gap: 2px; min-width: 0; flex: 1; }
        .name { font-size: 13px; color: var(--deepscape-text); }
        .desc { font-size: 11px; color: var(--deepscape-text-secondary); line-height: 1.4; white-space: pre-line; }
        .key { font-family: var(--deepscape-font-mono); font-size: 10px; color: var(--deepscape-text-secondary); opacity: 0.6; }
        .control { flex-shrink: 0; }
      </style>
      <div class="info">
        <div class="name"></div>
        <div class="desc"></div>
        <div class="key"></div>
      </div>
      <div class="control"><slot></slot></div>
    `;
    this.shadowRoot.querySelector('.name').textContent = this.getAttribute('label') || '';
    const descEl = this.shadowRoot.querySelector('.desc');
    const desc = this.getAttribute('description');
    if (desc) { descEl.textContent = desc; } else { descEl.remove(); }
    this.shadowRoot.querySelector('.key').textContent = this.getAttribute('key') || '';
  }
}
customElements.define('ds-row', DsRow);

// --- <ds-toggle> ---

class DsToggle extends HTMLElement {
  connectedCallback() {
    this.attachShadow({ mode: 'open' });
    this.shadowRoot.innerHTML = `
      <style>
        input {
          position: relative;
          width: 36px;
          height: 20px;
          appearance: none;
          -webkit-appearance: none;
          background: color-mix(in srgb, var(--deepscape-bg) 70%, var(--deepscape-text));
          border-radius: 10px;
          cursor: pointer;
          transition: background 0.2s;
          border: none;
        }
        input::after {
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
        input:checked { background: #007AFF; }
        input:checked::after { transform: translateX(16px); }
        input:focus-visible { outline: 1px solid color-mix(in srgb, var(--deepscape-bg) 50%, var(--deepscape-text)); outline-offset: 1px; }
      </style>
      <input type="checkbox" tabindex="0">
    `;
    this._input = this.shadowRoot.querySelector('input');
    this._input.checked = this.hasAttribute('checked');
    this._input.addEventListener('change', () => {
      this.toggleAttribute('checked', this._input.checked);
      this.dispatchEvent(new CustomEvent('change', { detail: this._input.checked }));
    });
  }
}
customElements.define('ds-toggle', DsToggle);

// --- <ds-number> ---

class DsNumber extends HTMLElement {
  connectedCallback() {
    this.attachShadow({ mode: 'open' });
    const unit = this.getAttribute('unit') || '';
    this.shadowRoot.innerHTML = `
      <style>
        :host { display: flex; align-items: center; gap: 4px; font-size: 12px; color: var(--deepscape-text-secondary); }
        input {
          box-sizing: border-box;
          width: 72px;
          padding: 4px 8px;
          border: 1px solid color-mix(in srgb, var(--deepscape-bg) 80%, var(--deepscape-text));
          border-radius: 4px;
          background: color-mix(in srgb, var(--deepscape-bg) 95%, var(--deepscape-text));
          color: var(--deepscape-text);
          font-family: var(--deepscape-font-mono);
          font-size: 12px;
          text-align: right;
          outline: none;
        }
        input::-webkit-inner-spin-button,
        input::-webkit-outer-spin-button { -webkit-appearance: none; margin: 0; }
        input:focus { border-color: color-mix(in srgb, var(--deepscape-bg) 50%, var(--deepscape-text)); }
      </style>
      <input type="number">${unit ? `<span>${unit}</span>` : ''}
    `;
    this._input = this.shadowRoot.querySelector('input');
    this._input.value = this.getAttribute('value') || '';
    if (this.hasAttribute('min')) this._input.min = this.getAttribute('min');
    if (this.hasAttribute('max')) this._input.max = this.getAttribute('max');
    this._input.addEventListener('change', () => {
      let v = parseInt(this._input.value, 10);
      const def = parseInt(this.getAttribute('value'), 10) || 0;
      const min = this.hasAttribute('min') ? parseInt(this.getAttribute('min'), 10) : null;
      const max = this.hasAttribute('max') ? parseInt(this.getAttribute('max'), 10) : null;
      if (isNaN(v)) v = def;
      if (min != null && v < min) v = min;
      if (max != null && v > max) v = max;
      this._input.value = v;
      this.dispatchEvent(new CustomEvent('change', { detail: v }));
    });
  }
}
customElements.define('ds-number', DsNumber);

// --- <ds-picker> ---

class DsPicker extends HTMLElement {
  connectedCallback() {
    this.attachShadow({ mode: 'open' });
    this.shadowRoot.innerHTML = `
      <style>
        select {
          box-sizing: border-box;
          padding: 4px 8px;
          height: 26px;
          border: 1px solid color-mix(in srgb, var(--deepscape-bg) 80%, var(--deepscape-text));
          border-radius: 4px;
          background: color-mix(in srgb, var(--deepscape-bg) 95%, var(--deepscape-text));
          color: var(--deepscape-text);
          font-family: var(--deepscape-font-regular);
          font-size: 12px;
          outline: none;
          cursor: pointer;
        }
        select:focus { border-color: color-mix(in srgb, var(--deepscape-bg) 50%, var(--deepscape-text)); }
      </style>
      <select></select>
    `;
    this._select = this.shadowRoot.querySelector('select');
    const options = JSON.parse(this.getAttribute('options') || '[]');
    const current = this.getAttribute('value') || '';
    for (const opt of options) {
      const el = document.createElement('option');
      el.value = opt.value;
      el.textContent = opt.label;
      if (opt.value === current) el.selected = true;
      this._select.appendChild(el);
    }
    this._select.addEventListener('change', () => {
      this.dispatchEvent(new CustomEvent('change', { detail: this._select.value }));
    });
  }
}
customElements.define('ds-picker', DsPicker);

// --- <ds-color> ---

class DsColor extends HTMLElement {
  connectedCallback() {
    this.attachShadow({ mode: 'open' });
    this.shadowRoot.innerHTML = `
      <style>
        :host { display: flex; align-items: center; gap: 6px; }
        .swatch {
          box-sizing: border-box;
          width: 30px;
          height: 30px;
          border-radius: 50%;
          outline: 1px solid color-mix(in srgb, var(--deepscape-bg) 70%, var(--deepscape-text));
          outline-offset: 1px;
          flex-shrink: 0;
          cursor: pointer;
        }
        input {
          box-sizing: border-box;
          width: 72px;
          padding: 4px 8px;
          border: 1px solid color-mix(in srgb, var(--deepscape-bg) 80%, var(--deepscape-text));
          border-radius: 4px;
          background: color-mix(in srgb, var(--deepscape-bg) 95%, var(--deepscape-text));
          color: var(--deepscape-text);
          font-family: var(--deepscape-font-mono);
          font-size: 12px;
          outline: none;
        }
        input:focus { border-color: color-mix(in srgb, var(--deepscape-bg) 50%, var(--deepscape-text)); }
      </style>
      <div class="swatch"></div>
      <input type="text">
    `;
    this._swatch = this.shadowRoot.querySelector('.swatch');
    this._input = this.shadowRoot.querySelector('input');
    const initial = this.getAttribute('value') || '#000000';
    this._swatch.style.background = initial;
    this._input.value = initial;
    this._input.addEventListener('change', () => {
      const v = this._input.value.trim();
      if (/^#[0-9a-fA-F]{6}$/.test(v)) {
        this._swatch.style.background = v;
        this.dispatchEvent(new CustomEvent('change', { detail: v }));
      } else {
        this._input.value = this._swatch.style.background;
      }
    });
    this._swatch.addEventListener('click', () => {
      if (!window.deepscape?.showColorPicker) return;
      window.deepscape.showColorPicker(this._input.value, (liveColor) => {
        this._swatch.style.background = liveColor;
        this._input.value = liveColor;
        this.dispatchEvent(new CustomEvent('change', { detail: liveColor }));
      }).then((finalColor) => {
        if (finalColor) {
          this._swatch.style.background = finalColor;
          this._input.value = finalColor;
          this.dispatchEvent(new CustomEvent('change', { detail: finalColor }));
        }
      });
    });
  }
}
customElements.define('ds-color', DsColor);

// --- <ds-leader-key> ---

class DsLeaderKey extends HTMLElement {
  connectedCallback() {
    this.attachShadow({ mode: 'open' });
    this.shadowRoot.innerHTML = `
      <style>
        :host { display: inline-block; width: 1em; height: 1em; vertical-align: -0.2em; }
        svg { width: 100%; height: 100%; }
      </style>
      <svg viewBox="0 0 20.2832 19.9316" fill="currentColor" fill-opacity="0.85">
        <path d="M1.02539 9.96094L18.8965 9.96094C18.8965 4.88281 15.0391 1.02539 9.96094 1.02539C4.88281 1.02539 1.02539 4.88281 1.02539 9.96094ZM9.96094 19.9219C15.459 19.9219 19.9219 15.459 19.9219 9.96094C19.9219 4.46289 15.459 0 9.96094 0C4.46289 0 0 4.46289 0 9.96094C0 15.459 4.46289 19.9219 9.96094 19.9219ZM9.96094 18.2617C5.37109 18.2617 1.66016 14.5508 1.66016 9.96094C1.66016 5.37109 5.37109 1.66016 9.96094 1.66016C14.5508 1.66016 18.2617 5.37109 18.2617 9.96094C18.2617 14.5508 14.5508 18.2617 9.96094 18.2617Z"/>
      </svg>
    `;
  }
}
customElements.define('ds-leader-key', DsLeaderKey);

// --- <ds-section-list> ---

class DsSectionList extends HTMLElement {
  connectedCallback() {
    this.attachShadow({ mode: 'open' });
    this.shadowRoot.innerHTML = `
      <style>
        :host { display: flex; flex-direction: column; gap: 28px; }
      </style>
      <slot></slot>
    `;
  }
}
customElements.define('ds-section-list', DsSectionList);

// --- <ds-empty> ---

class DsEmpty extends HTMLElement {
  connectedCallback() {
    this.attachShadow({ mode: 'open' });
    this.shadowRoot.innerHTML = `
      <style>
        :host {
          display: none;
          text-align: center;
          padding: 40px 0;
          color: var(--deepscape-text-secondary);
          font-size: 13px;
        }
        :host([visible]) { display: block; }
      </style>
      <slot>No matching settings</slot>
    `;
  }
}
customElements.define('ds-empty', DsEmpty);
