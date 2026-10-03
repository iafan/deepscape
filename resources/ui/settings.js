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
//     search,                  // true adds a search field filtering the rows
//     showKeys,                // true shows each setting's key under its name
//   });
//   form.values                // live values by key
//   form.control(key)          // the element editing `key`
//   form.setValue(key, value)  // updates a control without reporting a change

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
  // The values as edited, so a setting dims its dependents the moment its toggle changes.
  const live = {};
  const controls = new Map();
  const rows = [];
  const sections = [];

  // A color pair stores its two colors under `<key>.<suffix>`, and is edited as one value.
  const suffixesOf = (s) => s.suffixes || ['light', 'dark'];
  function valueOf(s) {
    if (s.control !== 'color-pair') return values[s.key] ?? s.default;
    const [light, dark] = suffixesOf(s);
    const defaults = s.default || [];
    return {
      light: values[`${s.key}.${light}`] ?? defaults[0],
      dark: values[`${s.key}.${dark}`] ?? defaults[1],
    };
  }
  function report(s, value) {
    live[s.key] = value;
    if (s.control === 'color-pair') {
      const [light, dark] = suffixesOf(s);
      onChange(`${s.key}.${light}`, value.light);
      onChange(`${s.key}.${dark}`, value.dark);
    } else {
      onChange(s.key, value);
    }
  }

  // Dim any row whose `dependsOn` prerequisite is currently falsy.
  function refreshDimming() {
    for (const row of rows) {
      const dep = row.setting.dependsOn;
      if (dep) row.el.toggleAttribute('dimmed', !live[dep]);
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
        refreshDimming();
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

  if (search) {
    const field = document.createElement('ds-search');
    field.setAttribute('autofocus', '');
    const empty = document.createElement('ds-empty');
    field.addEventListener('search', (e) => {
      const visible = _dsFilter(e.detail, rows, sections);
      empty.toggleAttribute('visible', !visible);
    });
    container.append(field, list, empty);
  } else {
    container.append(list);
  }
  refreshDimming();

  return {
    values: live,
    control: (key) => controls.get(key),
    setValue(key, value) {
      const control = controls.get(key);
      if (!control) return;
      control.value = value;
      live[key] = value;
      refreshDimming();
    },
  };
}

// Shows the rows whose text holds every word of `query` in order, and the sections with any
// such row. Returns whether any row is shown.
function _dsFilter(query, rows, sections) {
  const raw = query.toLowerCase().trim();
  const tokens = raw ? raw.split(/\s+/) : [];
  let anyVisible = false;
  for (const row of rows) {
    const match = tokens.length === 0 || _dsMatchesTokens(row.searchText, tokens);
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
