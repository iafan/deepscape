// The theme editor: the presets' settings on the left, a preview of them on the right.
//
// Theme and Typography each edit one preset at a time, held in an `Editor`: `saved` is the
// preset as its file has it, `draft` the values as edited. Only Save and Save As write a file,
// and only the Set as Current buttons change what the app uses. The preview is
// deepscape://theme-preview in a frame, restyled with a stylesheet native renders from the drafts.

import { showMenu, hideMenu } from './menu.js';
import { askUnsaved, askName } from './dialogs.js';

const bridge = window.deepscape;
const $ = (id) => document.getElementById(id);

const slots = {
  colors: [['theme.light', 'Set as Current Light Theme'], ['theme.dark', 'Set as Current Dark Theme']],
  typography: [['theme.typography', 'Set as Current Typography Preset']],
};
const metaLabels = { author: 'Author', url: 'URL', license: 'License', description: 'About' };

// Colors are compared ignoring case, and numbers with the strings pickers hold.
const same = (a, b) => String(a).toLowerCase() === String(b).toLowerCase();

class Editor {
  constructor(kind, schema) {
    this.kind = kind;
    this.preset = null; // { id, name, meta, editable, values }
    this.draft = {};
    this.form = dsRenderSettings($(kind), schema, {
      search: true,
      showKeys: true,
      baseline: { label: 'Saved', resetTitle: 'Reset to the saved value', none: 'No unsaved changes' },
      onChange: (key, value) => {
        this.draft[key] = value;
        draftChanged();
      },
    });
  }

  get saved() { return this.preset?.values ?? {}; }
  get dirty() { return Object.keys(this.saved).some((key) => !same(this.saved[key], this.draft[key])); }

  // Shows `preset`, with `draft` over its values when there are unsaved changes to keep.
  show(preset, draft = {}) {
    this.preset = preset;
    this.draft = { ...preset.values };
    for (const key of Object.keys(draft)) if (key in this.draft) this.draft[key] = draft[key];
    this.form.setDefaults(preset.values);
    for (const [key, value] of Object.entries(this.draft)) this.form.setValue(key, value);
  }

  // Loads a preset by id; false when it isn't available.
  async open(id, draft) {
    const preset = await bridge.loadThemePreset(this.kind, id);
    if (!preset) return false;
    this.show(preset, draft);
    return true;
  }
}

const editors = {};
let mode = 'colors';
let presets = null; // the bridge's getThemePresets result
const current = () => editors[mode];

// --- Drafts across reloads ---

// The page's history entry holds the drafts: it survives a reload, and a suspended tab gets it
// back along with its scroll position. WebKit limits how often it may change, so a color being
// dragged is stored once it settles.
let storeTimer = 0;
function storeState() {
  clearTimeout(storeTimer);
  storeTimer = 0;
  const state = { mode };
  for (const [kind, editor] of Object.entries(editors)) {
    state[kind] = { id: editor.preset.id, draft: editor.dirty ? editor.draft : null };
  }
  history.replaceState(state, '');
}
function storeStateSoon() {
  clearTimeout(storeTimer);
  storeTimer = setTimeout(storeState, 400);
}
window.addEventListener('pagehide', () => { if (storeTimer) storeState(); });

// --- Preview ---

const frame = $('preview').contentWindow;
let previewReady = false;
let rendering = false;
let renderAgain = false;

// Renders one stylesheet at a time and skips straight to the latest values, so a dragged color
// can't queue up stale ones.
async function renderPreview() {
  if (!previewReady) return;
  if (rendering) { renderAgain = true; return; }
  rendering = true;
  do {
    renderAgain = false;
    try {
      const { css, problems } = await bridge.renderThemeStylesheet(
        { ...editors.colors.draft, ...editors.typography.draft });
      frame.postMessage({ type: 'theme', css }, 'deepscape://theme-preview');
      if (problems.length) showState(problems.join('; '), true);
      else if ($('state').hasAttribute('error')) showState('');
    } catch (error) {
      showState(String(error), true);
    }
  } while (renderAgain);
  rendering = false;
}

window.addEventListener('message', (e) => {
  if (e.source !== frame) return;
  switch (e.data?.type) {
    case 'ready':
      previewReady = true;
      renderPreview();
      break;
    case 'inspect': {
      const box = $('preview').getBoundingClientRect();
      showMenu(menuItems(e.data.items), box.left + e.data.x, box.top + e.data.y, reveal);
      break;
    }
    case 'dismiss':
      hideMenu();
      break;
  }
});

const families = { accent: 'fontAccent', regular: 'fontRegular', mono: 'fontMono' };

function menuItems(items) {
  const values = { ...editors.colors.draft, ...editors.typography.draft };
  return items.map((item) => {
    if (item.separator) return item;
    const key = item.familyFrom ? `typography.${families[values[item.familyFrom]]}` : item.key;
    return { label: item.label, key, value: String(values[key]), swatch: key.startsWith('colors.') };
  });
}

function reveal(key) {
  setMode(key.startsWith('colors.') ? 'colors' : 'typography');
  current().form.reveal(key);
}

// --- Header ---

function showState(text, error = false) { $('state').show(text, { error }); }

function setMode(kind) {
  if (mode !== kind) {
    mode = kind;
    showState('');
    storeStateSoon();
  }
  refreshHeader();
}

function refreshHeader() {
  const editor = current();
  for (const kind of Object.keys(editors)) $(kind).hidden = kind !== mode;
  for (const tab of $('modes').children) {
    const on = tab.dataset.kind === mode;
    tab.setAttribute('aria-selected', on);
    tab.tabIndex = on ? 0 : -1;
  }

  const { id, editable } = editor.preset;
  const options = presetOptions(presets[mode], id);
  if (editor.dirty) options.find((o) => o.value === id).label += ' • Unsaved';
  $('preset').value = id;
  $('preset').setAttribute('options', JSON.stringify(options));

  $('save').disabled = !editor.dirty || !editable;
  $('save').title = editable ? '' : 'This preset is read-only. Use Save As… to make a copy.';

  $('select').replaceChildren(...slots[mode].map(([key, label]) => {
    const button = dsEl('ds-button', {}, label);
    const selected = presets.selected[key] === id;
    button.disabled = selected || editor.dirty;
    button.title = selected ? 'Already in use' : editor.dirty ? 'Save your changes first' : '';
    button.addEventListener('click', () => bridge.setSettingValue(key, id));
    return button;
  }));
}

// Text only: preset files may come from anyone. The URL is a link only if it's a web address.
function refreshMeta() {
  const { meta } = current().preset;
  const rows = Object.entries(metaLabels).filter(([field]) => meta[field]).flatMap(([field, label]) => {
    const text = meta[field];
    const isLink = field === 'url' && /^https?:\/\//i.test(text);
    return [
      dsEl('dt', {}, label),
      dsEl('dd', {}, isLink
        ? dsEl('a', { href: text, target: '_blank', rel: 'noopener noreferrer' }, text)
        : text),
    ];
  });
  $('meta').replaceChildren(...rows);
  $('meta').hidden = rows.length === 0;
}

function refresh() {
  refreshHeader();
  refreshMeta();
}

function draftChanged() {
  showState('');
  refreshHeader();
  renderPreview();
  storeStateSoon();
}

// --- Actions ---

// Each returns whether it saved.
async function save() {
  const editor = current();
  if (!editor.preset.editable) return saveAs();
  try {
    await bridge.saveThemePreset(editor.kind, editor.preset.id, editor.draft);
    return await reopen(editor, editor.preset.id);
  } catch (error) {
    showState(String(error.message ?? error), true);
    return false;
  }
}

async function saveAs() {
  const editor = current();
  const { id, name, editable } = editor.preset;
  const saved = await askName(editable ? name : `My ${name}`, (newName, replacing) =>
    bridge.saveThemePresetAs(editor.kind, { name: newName, values: editor.draft, sourceID: id, replacing }));
  return saved ? reopen(editor, saved.id) : false;
}

async function reopen(editor, id) {
  presets = await bridge.getThemePresets();
  if (!await editor.open(id)) {
    showState('The saved preset can’t be read. See the session log.', true);
    return false;
  }
  refresh();
  storeState();
  renderPreview();
  showState('Saved');
  return true;
}

// Opens the first of `ids` that can be read. Runs one at a time, so a second choice can't overtake
// one still asking about unsaved changes.
let choosing = false;
async function choosePreset(...ids) {
  const editor = current();
  if (choosing || ids.length === 0 || ids[0] === editor.preset.id) return refreshHeader();
  choosing = true;
  try {
    if (editor.dirty) {
      const answer = await askUnsaved(editor.preset.name);
      if (answer === 'cancel' || (answer === 'save' && !await save())) return;
    }
    for (const id of ids) {
      if (!await editor.open(id)) continue;
      showState('');
      storeStateSoon();
      renderPreview();
      return;
    }
    showState('This preset can’t be read. See the session log.', true);
  } finally {
    choosing = false;
    refresh();
  }
}

// The presets before (-1) or after (1) the open one, nearest first. Stepping tries them in turn,
// so one that can't be read is passed over instead of blocking the way.
function neighbors(direction) {
  const id = current().preset.id;
  const ids = presetOptions(presets[mode], id).filter((o) => !o.separator).map((o) => o.value);
  const index = ids.indexOf(id);
  return direction < 0 ? ids.slice(0, index).reverse() : ids.slice(index + 1);
}

$('preset').addEventListener('step', (e) => {
  e.preventDefault();
  choosePreset(...neighbors(e.detail));
});
$('preset').addEventListener('change', (e) => { if (e.target === $('preset')) choosePreset(e.detail); });
$('save').addEventListener('click', save);
$('save-as').addEventListener('click', saveAs);
$('modes').addEventListener('click', (e) => {
  const kind = e.target.closest('[data-kind]')?.dataset.kind;
  if (kind) { setMode(kind); refreshMeta(); }
});
$('modes').addEventListener('keydown', (e) => {
  if (e.key !== 'ArrowLeft' && e.key !== 'ArrowRight') return;
  setMode(mode === 'colors' ? 'typography' : 'colors');
  refreshMeta();
  $('modes').querySelector('[aria-selected="true"]').focus();
});

// Another page saved or selected a preset, or a file changed on disk. Unsaved changes here are
// kept, now measured against the file's new values.
async function presetsChanged() {
  presets = await bridge.getThemePresets();
  for (const editor of Object.values(editors)) {
    const { id } = editor.preset;
    const edits = Object.fromEntries(Object.entries(editor.draft)
      .filter(([key, value]) => !same(editor.saved[key], value)));
    const preset = await bridge.loadThemePreset(editor.kind, id);
    // Gone or broken: what's on screen stays, for Save As. A save or a choice made meanwhile
    // already shows something newer.
    if (!preset || editor.preset.id !== id) continue;
    if (Object.keys(preset.values).every((key) => same(preset.values[key], editor.saved[key]))) {
      editor.preset = preset;
    } else {
      editor.show(preset, edits);
    }
  }
  refresh();
  renderPreview();
}

// --- Start ---

async function start() {
  const [colors, typography, style] = await Promise.all([
    fetch('theme.json').then((r) => r.json()),
    fetch('typography.json').then((r) => r.json()),
    bridge.getSettingValue('style'),
  ]);
  presets = await bridge.getThemePresets();
  editors.colors = new Editor('colors', colors);
  editors.typography = new Editor('typography', typography);

  const stored = history.state ?? {};
  const variant = style === 'light' ? 'light' : 'dark';
  const inUse = { colors: `theme.${variant}`, typography: 'theme.typography' };
  const builtin = { colors: `builtin:default-${variant}`, typography: 'builtin:default' };
  for (const [kind, editor] of Object.entries(editors)) {
    const { id, draft } = stored[kind] ?? {};
    if (id && await editor.open(id, draft ?? {})) continue;
    if (await editor.open(presets.selected[inUse[kind]])) continue;
    await editor.open(builtin[kind]);
  }
  setMode(stored.mode === 'typography' ? 'typography' : 'colors');
  refresh();
  renderPreview();
  window.addEventListener('deepscape-themes-changed', () => presetsChanged().catch(() => {}));
}

start().catch((error) => showState(`The editor couldn’t load: ${error.message ?? error}`, true));
