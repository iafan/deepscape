// Shared UI chrome components used across prototype HTML files.
// Import via: <script type="module" src="components/ui.js"></script>

// --- <ui-icon> ---
class LucideIcon extends HTMLElement {
  connectedCallback() {
    const name = this.getAttribute('name');
    const size = this.getAttribute('size') || '16';
    this.style.cssText = `display: inline-flex; width: ${size}px; height: ${size}px; flex-shrink: 0; color: inherit;`;
    const el = document.createElement('div');
    el.style.cssText = `width: 100%; height: 100%; background: currentColor; -webkit-mask-image: url(icons/${name}.svg); mask-image: url(icons/${name}.svg); -webkit-mask-size: 100% 100%; mask-size: 100% 100%;`;
    this.appendChild(el);
  }
}
customElements.define('ui-icon', LucideIcon);

// --- <ui-bg-grid> ---
class BackgroundGrid extends HTMLElement {
  static _dataURL = null;
  static _generateGrid() {
    if (BackgroundGrid._dataURL) return BackgroundGrid._dataURL;
    const size = 100;
    const canvas = document.createElement('canvas');
    canvas.width = size; canvas.height = size;
    const ctx = canvas.getContext('2d');

    // Minor lines every 20px
    ctx.strokeStyle = 'rgba(255, 255, 255, 0.02)';
    ctx.lineWidth = 1;
    for (let i = 20; i < size; i += 20) {
      ctx.beginPath();
      ctx.moveTo(i + 0.5, 0); ctx.lineTo(i + 0.5, size);
      ctx.moveTo(0, i + 0.5); ctx.lineTo(size, i + 0.5);
      ctx.stroke();
    }

    // Major lines at 0 (tile edge = every 100px when tiled)
    ctx.strokeStyle = 'rgba(255, 255, 255, 0.04)';
    ctx.beginPath();
    ctx.moveTo(0.5, 0); ctx.lineTo(0.5, size);
    ctx.moveTo(0, 0.5); ctx.lineTo(size, 0.5);
    ctx.stroke();

    BackgroundGrid._dataURL = canvas.toDataURL('image/png');
    return BackgroundGrid._dataURL;
  }

  connectedCallback() {
    this.style.cssText = `
      position: fixed; inset: 0;
      background: url(${BackgroundGrid._generateGrid()}) repeat;
      pointer-events: none;
      z-index: -2;
    `;
    requestAnimationFrame(() => this._align());
    window.addEventListener('resize', () => this._align());
  }

  _align() {
    const target = document.getElementById(this.getAttribute('for'));
    if (!target) return;
    const rect = target.getBoundingClientRect();
    this.style.backgroundPosition = `${Math.round(rect.left)}px ${Math.round(rect.top)}px`;
  }
}
customElements.define('ui-bg-grid', BackgroundGrid);

// --- <ui-bg-noise> ---
class BackgroundNoise extends HTMLElement {
  static _dataURL = null;
  static _generateNoise() {
    if (BackgroundNoise._dataURL) return BackgroundNoise._dataURL;
    const size = 128;
    const canvas = document.createElement('canvas');
    canvas.width = size; canvas.height = size;
    const ctx = canvas.getContext('2d');
    const img = ctx.createImageData(size, size);
    for (let i = 0; i < img.data.length; i += 4) {
      const v = Math.random() * 255;
      img.data[i] = v; img.data[i+1] = v; img.data[i+2] = v; img.data[i+3] = 255;
    }
    ctx.putImageData(img, 0, 0);
    BackgroundNoise._dataURL = canvas.toDataURL('image/png');
    return BackgroundNoise._dataURL;
  }

  connectedCallback() {
    this.style.cssText = `
      position: fixed; inset: 0;
      background: url(${BackgroundNoise._generateNoise()}) repeat;
      opacity: 0.06;
      mix-blend-mode: multiply;
      pointer-events: none;
      z-index: -1;
    `;
  }
}
customElements.define('ui-bg-noise', BackgroundNoise);

// --- <ui-window> ---
class UiWindow extends HTMLElement {
  connectedCallback() {
    const w = this.getAttribute('width') || '680';
    const h = this.getAttribute('height') || '460';
    this.style.cssText = `
      position: relative;
      display: flex; flex-direction: column; width: ${w}px; height: ${h}px;
      border-radius: var(--radius);
      overflow: hidden;
      border: 1px solid var(--border);
      background: var(--surface);
      box-shadow: 0 30px 100px rgba(0, 0, 0, 0.25), 0 10px 40px rgba(0, 0, 0, 0.15);
    `;
  }
}
customElements.define('ui-window', UiWindow);

// --- <ui-titlebar> ---
class UiTitlebar extends HTMLElement {
  connectedCallback() {
    const caption = this.textContent;
    this.textContent = '';

    this.style.cssText = `
      display: flex; align-items: center;
      height: 32px; flex-shrink: 0;
      padding: 0 12px;
      background: color-mix(in srgb, var(--surface) 80%, var(--bg));
      border-bottom: 1px solid var(--border);
      position: relative;
    `;

    // Traffic lights
    const lights = document.createElement('div');
    lights.style.cssText = `display: flex; gap: 8px; align-items: center;`;
    const colors = ['#ff5f57', '#febc2e', '#28c840'];
    for (const color of colors) {
      const dot = document.createElement('div');
      dot.style.cssText = `
        width: 14px; height: 14px; border-radius: 50%;
        background: ${color};
      `;
      lights.appendChild(dot);
    }

    // Caption (centered)
    const title = document.createElement('div');
    title.textContent = caption;
    title.style.cssText = `
      position: absolute; left: 0; right: 0;
      text-align: center;
      font-size: 14px; font-weight: 600;
      color: var(--text-secondary);
      pointer-events: none;
    `;

    this.append(lights, title);
  }
}
customElements.define('ui-titlebar', UiTitlebar);

// --- <ui-modal-titlebar> ---
class UiModalTitlebar extends HTMLElement {
  connectedCallback() {
    this.style.cssText = `
      display: flex; align-items: center;
      height: 32px; flex-shrink: 0;
      padding: 0 12px;
    `;
    const lights = document.createElement('div');
    lights.style.cssText = `display: flex; gap: 8px; align-items: center;`;
    const colors = ['#ff5f57', '#5a5a5e', '#5a5a5e'];
    for (const color of colors) {
      const dot = document.createElement('div');
      dot.style.cssText = `width: 14px; height: 14px; border-radius: 50%; background: ${color};`;
      lights.appendChild(dot);
    }
    this.appendChild(lights);
  }
}
customElements.define('ui-modal-titlebar', UiModalTitlebar);

// --- <ui-panel> ---
class UiPanel extends HTMLElement {
  connectedCallback() {
    this.style.cssText = `
      display: flex; flex: 1; min-height: 0;
      background: var(--surface);
    `;
  }
}
customElements.define('ui-panel', UiPanel);

// --- <ui-select> ---
class UiSelect extends HTMLElement {
  connectedCallback() {
    const value = this.getAttribute('value');
    const stretch = this.hasAttribute('stretch');
    const width = this.getAttribute('width');
    const existing = this.getAttribute('style') || '';
    this.style.cssText = `
      display: flex; align-items: center; gap: 4px;
      padding: 4px 8px; border-radius: var(--radius-sm);
      background: var(--surface-hover); cursor: pointer;
      font-size: 12px; color: var(--text);
      ${stretch ? 'flex: 1; min-width: 0;' : 'flex-shrink: 0;'}
      ${width ? `width: ${width}px;` : ''}
      ${existing}
    `;
    const label = document.createElement('span');
    label.textContent = value;
    label.style.cssText = `flex: 1; min-width: 0;`;
    const chevron = document.createElement('ui-icon');
    chevron.setAttribute('name', 'chevron-down');
    chevron.setAttribute('size', '12');
    chevron.style.cssText = `opacity: 0.5; flex-shrink: 0;`;
    this.append(label, chevron);
  }
}
customElements.define('ui-select', UiSelect);

// --- <ui-hstack> ---
class UiHstack extends HTMLElement {
  connectedCallback() {
    const gap = this.getAttribute('gap') || '0';
    this.style.display = 'flex';
    this.style.alignItems = 'center';
    this.style.gap = `${gap}px`;
    this.style.flexShrink = '0';
  }
}
customElements.define('ui-hstack', UiHstack);

// --- <ui-vstack> ---
class UiVstack extends HTMLElement {
  connectedCallback() {
    const gap = this.getAttribute('gap') || '0';
    this.style.display = 'flex';
    this.style.flexDirection = 'column';
    this.style.gap = `${gap}px`;
    this.style.flexShrink = '0';
  }
}
customElements.define('ui-vstack', UiVstack);

// --- <ui-number-input> ---
class UiNumberInput extends HTMLElement {
  connectedCallback() {
    const value = this.getAttribute('value') || '';
    const suffix = this.getAttribute('suffix') || '';
    this.style.cssText = `
      display: flex; align-items: center; justify-content: flex-end;
      padding: 3px 8px; border-radius: var(--radius-sm);
      background: var(--surface-hover); font-size: 12px; color: var(--text);
      width: 64px; gap: 2px;
    `;
    const num = document.createElement('span');
    num.textContent = value;
    const suf = document.createElement('span');
    suf.textContent = suffix;
    suf.style.cssText = `color: var(--text-secondary); font-size: 10px;`;
    this.append(num, suf);
  }
}
customElements.define('ui-number-input', UiNumberInput);

// --- <ui-swatch> ---
class ColorSwatch extends HTMLElement {
  connectedCallback() {
    const color = this.getAttribute('color');
    this.style.cssText = `
      width: 50px; height: 18px; border-radius: 4px; flex-shrink: 0;
      background: ${color};
      border: 1px solid rgba(128,128,128,0.25);
    `;
  }
}
customElements.define('ui-swatch', ColorSwatch);

// --- <ui-button> ---
class UiButton extends HTMLElement {
  connectedCallback() {
    const destructive = this.hasAttribute('destructive');
    const primary = this.hasAttribute('primary');
    const label = this.textContent; this.textContent = '';
    const btn = document.createElement('button');
    btn.textContent = label;
    const bg = primary ? 'var(--accent)' : 'var(--surface-hover)';
    const bgHover = primary ? 'var(--accent-hover)' : 'var(--border)';
    const color = primary ? '#fff' : destructive ? 'var(--destructive)' : 'var(--text)';
    btn.style.cssText = `
      border: none; background: ${bg}; border-radius: var(--radius-sm);
      padding: 4px 12px; font-size: 12px; cursor: pointer; color: ${color};
    `;
    btn.onmouseenter = () => btn.style.background = bgHover;
    btn.onmouseleave = () => btn.style.background = bg;
    this.appendChild(btn);
  }
}
customElements.define('ui-button', UiButton);

// --- <ui-scroll-area> ---
class UiScrollArea extends HTMLElement {
  connectedCallback() {
    const existing = this.getAttribute('style') || '';
    this.style.cssText = `
      display: flex; flex-direction: column;
      flex: 1; overflow-y: auto;
      ${existing}
    `;
  }
}
customElements.define('ui-scroll-area', UiScrollArea);

// --- <ui-spacer> ---
class UiSpacer extends HTMLElement {
  connectedCallback() {
    const size = this.getAttribute('size');
    this.style.cssText = size
      ? `flex-shrink: 0; height: ${size}px; width: ${size}px;`
      : `flex: 1;`;
  }
}
customElements.define('ui-spacer', UiSpacer);

// --- <ui-hdivider> ---
class UiHdivider extends HTMLElement {
  connectedCallback() {
    const gap = this.getAttribute('gap') || '0';
    this.style.cssText = `
      display: block; flex-shrink: 0;
      border: none; border-top: 1px solid var(--border);
      margin: ${gap}px 0;
    `;
  }
}
customElements.define('ui-hdivider', UiHdivider);

// --- <ui-label> ---
// Attributes: size="xs|s|m|l|xl" (default "s"), color, uppercase, center, width
class UiLabel extends HTMLElement {
  connectedCallback() {
    const size = this.getAttribute('size') || 's';
    const color = this.getAttribute('color');
    const uppercase = this.hasAttribute('uppercase');
    const center = this.hasAttribute('center');
    const width = this.getAttribute('width');
    const existing = this.getAttribute('style') || '';
    const sizes = { xs: '9px', s: '10px', m: '12px', l: '14px', xl: '16px' };
    const weights = { xs: '400', s: '600', m: '400', l: '400', xl: '500' };
    this.style.cssText = `
      font-size: ${sizes[size] || sizes.s};
      font-weight: ${weights[size] || weights.s};
      color: ${color || 'var(--text-secondary)'};
      white-space: nowrap; line-height: 1.4; flex-shrink: 0;
      ${uppercase ? 'text-transform: uppercase; letter-spacing: 0.06em;' : ''}
      ${center ? 'text-align: center;' : ''}
      ${width ? `width: ${width};` : ''}
      ${existing}
    `;
  }
}
customElements.define('ui-label', UiLabel);

// --- <ui-toggle> ---
class UiToggle extends HTMLElement {
  connectedCallback() {
    const on = this.hasAttribute('checked');
    this.style.cssText = `
      display: block; width: 36px; height: 20px; border-radius: 10px;
      background: ${on ? 'var(--accent)' : 'var(--border)'};
      position: relative; cursor: pointer; flex-shrink: 0;
      transition: background 0.2s;
    `;
    const knob = document.createElement('div');
    knob.style.cssText = `
      width: 16px; height: 16px; border-radius: 50%; background: #fff;
      position: absolute; top: 2px; transition: left 0.2s;
      left: ${on ? '18px' : '2px'};
    `;
    this.appendChild(knob);

    let checked = on;
    this.addEventListener('click', () => {
      checked = !checked;
      this.style.background = checked ? 'var(--accent)' : 'var(--border)';
      knob.style.left = checked ? '18px' : '2px';
    });
  }
}
customElements.define('ui-toggle', UiToggle);

// --- <ui-app-icon> ---
class UiAppIcon extends HTMLElement {
  static _mask = `url("data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 1 1'%3E%3Cpath d='M0.5961 0L0.6176 0 0.6392 0 0.6608 0.0001 0.6823 0.0004 0.7039 0.001 0.7254 0.0021 0.7469 0.0038 0.7683 0.0064 0.7896 0.01 0.8106 0.0148 0.8312 0.0211 0.8513 0.0289 0.8707 0.0383 0.8892 0.0495 0.9065 0.0623 0.9225 0.0767 0.937 0.0927 0.9499 0.1099 0.9612 0.1283 0.9707 0.1477 0.9786 0.1677 0.9849 0.1883 0.9898 0.2093 0.9935 0.2306 0.9961 0.252 0.9978 0.2735 0.9989 0.295 0.9996 0.3166 0.9999 0.3381 1 0.3597 1 0.3812 1 0.4028 1 0.4039 1 0.6176 1 0.6392 0.9999 0.6608 0.9996 0.6823 0.999 0.7039 0.9979 0.7254 0.9962 0.7469 0.9936 0.7683 0.99 0.7896 0.9852 0.8106 0.9789 0.8312 0.9711 0.8513 0.9617 0.8707 0.9505 0.8892 0.9377 0.9065 0.9233 0.9225 0.9073 0.937 0.8901 0.9499 0.8717 0.9612 0.8523 0.9707 0.8323 0.9786 0.8117 0.9849 0.7907 0.9898 0.7694 0.9935 0.748 0.9961 0.7265 0.9978 0.705 0.9989 0.6834 0.9996 0.6619 0.9999 0.6403 1 0.6188 1 0.5972 1 0.5961 1 0.3824 1 0.3608 1 0.3392 0.9999 0.3177 0.9996 0.2961 0.999 0.2746 0.9979 0.2531 0.9962 0.2317 0.9936 0.2104 0.99 0.1894 0.9852 0.1688 0.9789 0.1487 0.9711 0.1293 0.9617 0.1108 0.9505 0.0935 0.9377 0.0775 0.9233 0.063 0.9073 0.0501 0.8901 0.0388 0.8717 0.0293 0.8523 0.0214 0.8323 0.0151 0.8117 0.0102 0.7907 0.0065 0.7694 0.0039 0.748 0.0022 0.7265 0.0011 0.705 0.0004 0.6834 0.0001 0.6619 0 0.6403 0 0.6188 0 0.5972 0 0.5961 0 0.3824 0 0.3608 0.0001 0.3392 0.0004 0.3177 0.001 0.2961 0.0021 0.2746 0.0038 0.2531 0.0064 0.2317 0.01 0.2104 0.0148 0.1894 0.0211 0.1688 0.0289 0.1487 0.0383 0.1293 0.0495 0.1108 0.0623 0.0935 0.0767 0.0775 0.0927 0.063 0.1099 0.0501 0.1283 0.0388 0.1477 0.0293 0.1677 0.0214 0.1883 0.0151 0.2093 0.0102 0.2306 0.0065 0.252 0.0039 0.2735 0.0022 0.295 0.0011 0.3166 0.0004 0.3381 0.0001 0.3597 0 0.3812 0 0.4028 0 0.4039 0Z'/%3E%3C/svg%3E")`;

  connectedCallback() {
    const src = this.getAttribute('src');
    const size = this.getAttribute('size') || '80';
    const mask = UiAppIcon._mask;

    this.style.cssText = `display: block; width: ${size}px; height: ${size}px; flex-shrink: 0;`;

    const img = document.createElement('img');
    img.src = src;
    img.style.cssText = `width: 100%; height: 100%; -webkit-mask-image: ${mask}; mask-image: ${mask}; -webkit-mask-size: 100% 100%; mask-size: 100% 100%;`;
    this.appendChild(img);
  }
}
customElements.define('ui-app-icon', UiAppIcon);

// --- <ui-sidebar> ---
// Attributes: for (optional, ID of linked tabstack), width (default 180)
class UiSidebar extends HTMLElement {
  connectedCallback() {
    const width = this.getAttribute('width') || '180';
    this.style.cssText = `
      display: flex; flex-direction: column; gap: 2px;
      width: ${width}px; flex-shrink: 0; padding: 12px 8px;
      background: color-mix(in srgb, var(--surface) 60%, var(--bg));
      border-right: 1px solid var(--border);
    `;
    this.addEventListener('click', (e) => {
      const btn = e.target.closest('ui-sidebar-button');
      if (!btn || !this.contains(btn)) return;
      for (const child of this.querySelectorAll('ui-sidebar-button')) {
        child.setSelected(child === btn);
      }
      const tabstackId = this.getAttribute('for');
      if (tabstackId) {
        const tabstack = document.getElementById(tabstackId);
        if (tabstack && tabstack.show) tabstack.show(btn.getAttribute('value'));
      }
    });
  }
}
customElements.define('ui-sidebar', UiSidebar);

// --- <ui-sidebar-button> ---
// Attributes: value, icon (optional), selected (boolean, initial state only)
class UiSidebarButton extends HTMLElement {
  connectedCallback() {
    const selected = this.hasAttribute('selected');
    const icon = this.getAttribute('icon') || '';
    const label = this.textContent;
    this.textContent = '';

    this._wrapper = document.createElement('div');
    this._selected = selected;

    this._wrapper.style.cssText = `
      display: flex; align-items: center; gap: 8px;
      padding: 6px 10px; border-radius: var(--radius-sm);
      cursor: pointer; font-size: 13px; user-select: none;
    `;
    this._applyStyles();

    this._wrapper.onmouseenter = () => { if (!this._selected) this._wrapper.style.background = 'var(--surface-hover)'; };
    this._wrapper.onmouseleave = () => { if (!this._selected) this._wrapper.style.background = 'transparent'; };

    if (icon) {
      const iconEl = document.createElement('ui-icon');
      iconEl.setAttribute('name', icon);
      iconEl.setAttribute('size', '16');
      iconEl.style.cssText = `opacity: 0.9; color: currentColor;`;
      this._wrapper.appendChild(iconEl);
    }

    const text = document.createElement('span');
    text.textContent = label;
    this._wrapper.appendChild(text);

    this.appendChild(this._wrapper);
  }

  _applyStyles() {
    this._wrapper.style.background = this._selected ? 'var(--accent)' : 'transparent';
    this._wrapper.style.color = this._selected ? '#fff' : 'var(--text-secondary)';
  }

  setSelected(bool) {
    this._selected = bool;
    this._applyStyles();
  }
}
customElements.define('ui-sidebar-button', UiSidebarButton);

// --- <ui-tabstack> ---
// Attributes: value (name of the active tab)
class UiTabstack extends HTMLElement {
  connectedCallback() {
    this.style.cssText = `display: flex; flex-direction: column; flex: 1; min-height: 0; min-width: 0;`;
    requestAnimationFrame(() => {
      const active = this.getAttribute('value');
      if (active) this.show(active);
    });
  }

  show(name) {
    this.setAttribute('value', name);
    for (const child of this.children) {
      if (child.tagName === 'UI-TABSHEET') {
        child.style.display = child.getAttribute('name') === name ? 'flex' : 'none';
      }
    }
  }
}
customElements.define('ui-tabstack', UiTabstack);

// --- <ui-tabsheet> ---
// Attributes: name
class UiTabsheet extends HTMLElement {
  connectedCallback() {
    this.style.cssText = `display: none; flex-direction: column; flex: 1; min-height: 0; min-width: 0; padding: 12px 8px;`;
  }
}
customElements.define('ui-tabsheet', UiTabsheet);

// --- <ui-squircle> ---
class UiSquircle extends HTMLElement {
  static _mask = `url("data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 1 1'%3E%3Cpath d='M1 .5.9997.4107.9986.3674.9969.333.9945.3035.9914.2772.9876.2534.9831.2315.9779.2112.972.1923.9654.1747.958.1581.95.1426.9411.1281.9316.1145.9213.1017.9102.0898.8983.0787.8855.0684.8719.0589.8574.05.8419.042.8253.0346.8077.028.7888.0221.7685.0169.7466.0124.7228.0086.6965.0055.667.0031.6326.0014.5893.0003.5 0 .4107.0003.3674.0014.333.0031.3035.0055.2772.0086.2534.0124.2315.0169.2112.0221.1923.028.1747.0346.1581.042.1426.05.1281.0589.1145.0684.1017.0787.0898.0898.0787.1017.0684.1145.0589.1281.05.1426.042.1581.0346.1747.028.1923.0221.2112.0169.2315.0124.2534.0086.2772.0055.3035.0031.333.0014.3674.0003.4107 0 .5.0003.5893.0014.6326.0031.667.0055.6965.0086.7228.0124.7466.0169.7685.0221.7888.028.8077.0346.8253.042.8419.05.8574.0589.8719.0684.8855.0787.8983.0898.9102.1017.9213.1145.9316.1281.9411.1426.95.1581.958.1747.9654.1923.972.2112.9779.2315.9831.2534.9876.2772.9914.3035.9945.333.9969.3674.9986.4107.9997.5 1 .5893.9997.6326.9986.667.9969.6965.9945.7228.9914.7466.9876.7685.9831.7888.9779.8077.972.8253.9654.8419.958.8574.95.8719.9411.8855.9316.8983.9213.9102.9102.9213.8983.9316.8855.9411.8719.95.8574.958.8419.9654.8253.972.8077.9779.7888.9831.7685.9876.7466.9914.7228.9945.6965.9969.667.9986.6326.9997.5893Z'/%3E%3C/svg%3E")`;

  connectedCallback() {
    const src = this.getAttribute('src');
    const size = this.getAttribute('size') || '80';
    const color = this.getAttribute('color');
    const mask = UiSquircle._mask;

    this.style.cssText = `display: block; width: ${size}px; height: ${size}px; flex-shrink: 0; ${color ? `background: ${color};` : ''} -webkit-mask-image: ${mask}; mask-image: ${mask}; -webkit-mask-size: 100% 100%; mask-size: 100% 100%;`;

    if (src) {
      const img = document.createElement('img');
      img.src = src;
      img.style.cssText = `width: 100%; height: 100%;`;
      this.appendChild(img);
    }
  }
}
customElements.define('ui-squircle', UiSquircle);
