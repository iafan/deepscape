// Builds a settings page out of the components in deepscape://ui/ui.js (load that first)
// from a schema: an array of sections, `{ name, description?, settings: [setting…] }`. A
// setting is `{ key, name?, description?, control, default?, … }`; besides the built-in
// controls below, `control` may name a custom element the page defines, which then edits
// that key. Deepscape's own Settings page and plugin apps' settings pages share this, so a
// schema field means the same everywhere. See docs/webapi/ui-components.md.
//
//   const form = dsRenderSettings(container, schema, {
//     values,                  // current values by key; a key missing takes its default
//     onChange(key, value) {}, // each edit, as it happens
//     search,                  // true adds a search field and a changed-only toggle
//     showKeys,                // true shows each setting's key under its name
//   });
//   form.values                // live values by key
//   form.control(key)          // the element editing `key`
//   form.setValue(key, value)  // updates a control without reporting a change
//   form.setOptions(key, options) // replaces a picker's choices, keeping its value
//   form.setDefaults(values)   // replaces the defaults rows are compared with and reset to
//   form.reveal(key)           // scrolls to a setting and highlights it
//
// `baseline: { label, resetTitle, none }` renames the defaults, for a page whose rows go back to
// something else, such as a saved file's values.

// The built-in controls, by schema `control`: each makes its element and applies the
// schema's options; the renderer assigns the value.
const _dsControls = {
  toggle: () => document.createElement('ds-toggle'),
  integer: (s) => _dsNumber(s, 0),
  number: (s) => _dsNumber(s, 2),
  picker: (s) => {
    const el = document.createElement('ds-picker');
    el.setAttribute('options', JSON.stringify(s.options || []));
    return el;
  },
  color: () => document.createElement('ds-color'),
  'color-pair': () => document.createElement('ds-color-pair'),
  text: (s) => _dsWithPlaceholder(document.createElement('ds-text'), s),
  textarea: (s) => _dsWithPlaceholder(document.createElement('ds-textarea'), s),
  slider: (s) => {
    const el = document.createElement('ds-slider');
    for (const name of ['min', 'max', 'step', 'unit']) {
      if (s[name] != null) el.setAttribute(name, s[name]);
    }
    return el;
  },
};

function _dsNumber(s, decimals) {
  const el = document.createElement('ds-number');
  if (decimals) el.setAttribute('decimals', decimals);
  for (const name of ['min', 'max', 'unit']) {
    if (s[name] != null) el.setAttribute(name, s[name]);
  }
  return el;
}

function _dsWithPlaceholder(el, s) {
  if (s.placeholder) el.setAttribute('placeholder', s.placeholder);
  return el;
}

// A row's "Default: …" label, read off the schema's `default` so it can't drift from the value
// a key actually falls back to. Shown in the control's own terms: a picker's option label, a
// toggle's On/Off, a number with its unit, a color as a swatch beside its hex. Returns null
// when there's nothing worth stating — no default, an empty one, or a custom control whose
// value only it knows how to present.
function _dsDefaultContent(s) {
  const d = s.default;
  if (d == null || d === '' || !_dsControls[s.control]) return null;
  switch (s.control) {
    case 'toggle':
      return document.createTextNode(d ? 'On' : 'Off');
    case 'picker': {
      const option = (s.options || []).find((o) => o.value === d);
      return document.createTextNode(option ? option.label : String(d));
    }
    case 'integer':
    case 'number':
    case 'slider':
      return document.createTextNode(_dsWithUnit(d, s.unit));
    case 'color':
      return _dsSwatch(d);
    case 'color-pair': {
      if (!Array.isArray(d)) return null;
      const [light, dark] = _dsSuffixes(s);
      const out = document.createDocumentFragment();
      out.append(_dsSwatch(d[0]), ` ${light}, `, _dsSwatch(d[1]), ` ${dark}`);
      return out;
    }
    default:
      return document.createTextNode(String(d));
  }
}

// A color pair stores its two colors under `<key>.<suffix>`, and is edited as one value.
function _dsSuffixes(s) {
  return s.suffixes || ['light', 'dark'];
}

// The value a setting takes when nothing is stored, in the shape its control edits.
function _dsDefaultValue(s) {
  if (s.control !== 'color-pair') return s.default;
  const d = s.default || [];
  return { light: d[0], dark: d[1] };
}

// Whether `value` is the schema's default, compared as the stored strings would be — a
// picker's "60" against a number 60 is the same choice, and a color's hex ignores case.
function _dsIsDefault(s, value) {
  const color = s.control === 'color' || s.control === 'color-pair';
  const norm = (x) => (color ? String(x ?? '').toLowerCase() : String(x ?? ''));
  const d = _dsDefaultValue(s);
  if (s.control === 'color-pair') {
    return norm(value?.light) === norm(d.light) && norm(value?.dark) === norm(d.dark);
  }
  return norm(value) === norm(d);
}

// A symbol unit hugs its number (95%, 1.5×); a word unit is spaced off it (3 s, 5 GB).
function _dsWithUnit(value, unit) {
  if (!unit) return String(value);
  return /^[%×°]$/.test(unit) ? `${value}${unit}` : `${value} ${unit}`;
}

function _dsSwatch(color) {
  const out = document.createDocumentFragment();
  const chip = document.createElement('span');
  chip.className = 'swatch';
  chip.style.background = color;
  out.append(chip, color);
  return out;
}

// A custom control is a custom element: the renderer sets its `setting` (the schema entry)
// and `value`, and takes each `change` CustomEvent it dispatches as the key's new value. It
// must be defined first, so those properties reach the element's class rather than shadowing
// accessors an upgrade would add later.
function _dsCustomControl(setting) {
  const tag = setting.control;
  if (!customElements.get(tag)) {
    throw new Error(`dsRenderSettings: "${setting.key}" uses <${tag}>, which isn't defined`);
  }
  const el = document.createElement(tag);
  el.setting = setting;
  return el;
}

function dsRenderSettings(container, schema, options = {}) {
  const { values = {}, onChange = () => {}, search = false, showKeys = false } = options;
  const baseline = {
    label: 'Default',
    resetTitle: 'Reset to default',
    none: 'No settings differ from their defaults',
    ...options.baseline,
  };
  // The values as edited, so dimming and default labels follow each edit as it happens.
  const live = {};
  const controls = new Map();
  const rows = [];
  const sections = [];

  function valueOf(s) {
    const d = _dsDefaultValue(s);
    if (s.control !== 'color-pair') return values[s.key] ?? d;
    const [light, dark] = _dsSuffixes(s);
    return {
      light: values[`${s.key}.${light}`] ?? d.light,
      dark: values[`${s.key}.${dark}`] ?? d.dark,
    };
  }
  function report(s, value) {
    live[s.key] = value;
    if (s.control === 'color-pair') {
      const [light, dark] = _dsSuffixes(s);
      onChange(`${s.key}.${light}`, value.light);
      onChange(`${s.key}.${dark}`, value.dark);
    } else {
      onChange(s.key, value);
    }
  }

  // Dim any row whose `dependsOn` prerequisite is currently falsy, and mark a row
  // `modified` while its value differs from the default, which shows its default label.
  function refreshRows() {
    for (const row of rows) {
      const dep = row.setting.dependsOn;
      if (dep) row.el.toggleAttribute('dimmed', !live[dep]);
      if (row.el.defaultContent) {
        row.el.toggleAttribute('modified', !_dsIsDefault(row.setting, live[row.setting.key]));
      }
    }
  }

  const list = document.createElement('ds-section-list');
  for (const group of schema) {
    const section = document.createElement('ds-section');
    section.setAttribute('label', group.name || '');
    if (group.description) section.setAttribute('description', group.description);
    const sectionRows = [];

    for (const setting of group.settings) {
      const make = _dsControls[setting.control];
      const control = make ? make(setting) : _dsCustomControl(setting);
      const value = valueOf(setting);
      control.value = value;
      live[setting.key] = value;
      controls.set(setting.key, control);

      const row = document.createElement('ds-row');
      if (setting.name) row.setAttribute('label', setting.name);
      if (setting.description) row.setAttribute('description', setting.description);
      row.setAttribute('default-label', baseline.label);
      row.setAttribute('default-title', baseline.resetTitle);
      row.defaultContent = _dsDefaultContent(setting);
      if (showKeys) row.setAttribute('key', setting.key);
      // A full-width control stacks its row's label above it.
      const stacked = setting.layout === 'stacked' || setting.control === 'textarea';
      if (stacked) row.classList.add('stacked');
      row.appendChild(control);
      section.appendChild(row);

      // A control's inner inputs may let their own `change` bubble; only the control's
      // carries the value.
      control.addEventListener('change', (e) => {
        if (e.target !== control) return;
        report(setting, e.detail);
        refreshRows();
      });

      // Clicking the row's default label restores the default. It goes through the
      // control's own `change`, so it's saved and refreshes the row (dimming, label,
      // notice) exactly as an edit would.
      row.addEventListener('reset', () => {
        const value = _dsDefaultValue(setting);
        control.value = value;
        control.dispatchEvent(new CustomEvent('change', { detail: value }));
      });

      // A picker option may carry a `notice` (safe HTML) shown under the row while that
      // option is selected — a caveat that applies to one choice, not the whole setting.
      if (setting.options && setting.options.some((o) => o.notice)) {
        const showNotice = (v) => {
          const notice = setting.options.find((o) => o.value === v)?.notice;
          if (notice) row.setAttribute('notice', notice);
          else row.removeAttribute('notice');
        };
        showNotice(value);
        control.addEventListener('change', (e) => showNotice(e.detail));
      }

      // Search the description's rendered text, so its markup doesn't produce matches.
      const descText = setting.description ? dsSafeHTML(setting.description).textContent : '';
      const searchText = [group.name, setting.name, setting.key, descText].join(' ').toLowerCase();
      const entry = { el: row, setting, searchText };
      sectionRows.push(entry);
      rows.push(entry);
    }

    sections.push({ el: section, rows: sectionRows });
    list.appendChild(section);
  }

  let clearFilter = () => {};
  if (search) {
    const field = document.createElement('ds-search');
    field.setAttribute('autofocus', '');
    const empty = document.createElement('ds-empty');

    // "Show changed only" lists the rows that differ from their defaults at the moment it's
    // switched on, and keeps that list while it stays on, so a row reset to its default stays
    // in place instead of vanishing mid-review. Switching it off and on again takes a fresh
    // snapshot.
    const changedToggle = document.createElement('ds-toggle');
    const changedFilter = document.createElement('label');
    changedFilter.className = 'filter';
    const changedLabel = document.createElement('span');
    changedLabel.textContent = 'Show changed only';
    changedFilter.append(changedToggle, changedLabel);
    field.appendChild(changedFilter);

    let query = '';
    let changedKeys = null; // the snapshot while the filter is on
    const applyFilter = () => {
      const include = changedKeys ? (row) => changedKeys.has(row.setting.key) : undefined;
      const visible = _dsFilter(query, rows, sections, include);
      empty.textContent = changedKeys && changedKeys.size === 0
        ? baseline.none
        : 'No matching settings';
      empty.toggleAttribute('visible', !visible);
    };
    field.addEventListener('search', (e) => {
      query = e.detail;
      applyFilter();
    });
    changedToggle.addEventListener('change', (e) => {
      changedKeys = e.detail
        ? new Set(rows.filter((r) => r.el.hasAttribute('modified')).map((r) => r.setting.key))
        : null;
      applyFilter();
    });
    clearFilter = () => {
      field.clear();
      changedToggle.value = false;
      query = '';
      changedKeys = null;
      applyFilter();
    };
    container.append(field, list, empty);
  } else {
    container.append(list);
  }
  refreshRows();

  return {
    values: live,
    control: (key) => controls.get(key),
    setValue(key, value) {
      const control = controls.get(key);
      if (!control) return;
      control.value = value;
      live[key] = value;
      refreshRows();
    },
    setOptions(key, choices) {
      const row = rows.find((r) => r.setting.key === key);
      if (!row) return;
      row.setting.options = choices;
      controls.get(key).setAttribute('options', JSON.stringify(choices));
      row.el.defaultContent = _dsDefaultContent(row.setting);
    },
    setDefaults(defaults) {
      for (const { el, setting } of rows) {
        if (!(setting.key in defaults)) continue;
        setting.default = defaults[setting.key];
        el.defaultContent = _dsDefaultContent(setting);
      }
      refreshRows();
    },
    reveal(key) {
      const row = rows.find((r) => r.setting.key === key);
      if (!row) return;
      // A search or the changed-only filter may be hiding it.
      if (row.el.hasAttribute('hidden')) clearFilter();
      row.el.scrollIntoView({ block: 'center' });
      row.el.flash();
    },
  };
}

// Shows the rows whose text holds every word of `query` in order and that `include` accepts,
// and the sections with any such row. Returns whether any row is shown.
function _dsFilter(query, rows, sections, include = () => true) {
  const raw = query.toLowerCase().trim();
  const tokens = raw ? raw.split(/\s+/) : [];
  let anyVisible = false;
  for (const row of rows) {
    const match = include(row) && (tokens.length === 0 || _dsMatchesTokens(row.searchText, tokens));
    row.el.toggleAttribute('hidden', !match);
    if (match) anyVisible = true;
  }
  for (const section of sections) {
    section.el.toggleAttribute('hidden', !section.rows.some((r) => !r.el.hasAttribute('hidden')));
  }
  return anyVisible;
}

function _dsMatchesTokens(text, tokens) {
  let start = 0;
  for (const token of tokens) {
    const pos = text.indexOf(token, start);
    if (pos === -1) return false;
    start = pos + token.length;
  }
  return true;
}
