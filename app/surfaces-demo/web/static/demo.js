const $ = (id) => document.getElementById(id);

const log = (...parts) => {
  const line = parts.map((p) => (typeof p === 'string' ? p : JSON.stringify(p))).join(' ');
  $('log').textContent = `${new Date().toLocaleTimeString()} ${line}\n` + $('log').textContent;
};

// The panes this page listens to, by key.
const watched = new Set();

function watch(pane) {
  if (watched.has(pane.key)) return;
  watched.add(pane.key);
  pane.on('load', (e) => { log(`[${pane.key}] load`, e.url); refresh(); });
  pane.on('message', (m) => log(`[${pane.key}] message`, m));
  pane.on('shown', () => { log(`[${pane.key}] shown`); refresh(); });
  pane.on('hidden', () => { log(`[${pane.key}] hidden`); refresh(); });
  pane.on('closed', () => { log(`[${pane.key}] closed`); watched.delete(pane.key); refresh(); });
}

const key = () => $('key').value.trim();

// The pane the Key field names, or null; greys out the controls that need it.
async function refresh() {
  const pane = key() ? await deepscape.surfaces.get(key()) : null;
  if (pane) watch(pane);
  const state = !pane ? 'none' : pane.shown ? 'shown' : 'hidden';
  for (const el of document.querySelectorAll('[data-needs]')) {
    const needs = el.dataset.needs;
    el.disabled = needs === 'pane' ? state === 'none' : needs !== state;
  }
  $('open').disabled = state !== 'none';
  $('status').textContent = state === 'none' ? 'not open' : `${state} — ${pane.url || ''}`;
  $('status').classList.toggle('live', state === 'shown');
  return pane;
}

async function run(label, fn) {
  try {
    const result = await fn();
    log(label, '→', result === undefined ? 'ok' : result);
  } catch (e) {
    log(label, '✗', String(e.message || e));
  }
  refresh();
}

// Every button below but Open is enabled only while the pane exists.
const withPane = (label, fn) => () => run(`${label} ${key()}`, async () => fn(await deepscape.surfaces.get(key())));

$('open').onclick = () => run(`open ${key()}`, async () => {
  const pane = await deepscape.surfaces.open({ key: key(), url: $('open-url').value || undefined });
  watch(pane);
  return pane.url;
});
$('close').onclick = withPane('close', (pane) => pane.close());
for (const button of document.querySelectorAll('[data-show]')) {
  const where = button.dataset.show;
  const options = where === 'right' ? { split: 'right' } : where === 'window' ? { window: true } : {};
  button.onclick = withPane(`show ${where}`, (pane) => pane.show(options));
}
$('focus').onclick = withPane('focus', (pane) => pane.focus());
$('hide').onclick = withPane('hide', (pane) => pane.hide());
$('call').onclick = withPane('call', (pane) => pane.call($('call-name').value, JSON.parse($('call-args').value || 'null')));
$('navigate').onclick = withPane('navigate', (pane) => pane.navigate($('nav-url').value));
$('reload').onclick = withPane('reload', (pane) => pane.reload());
$('key').addEventListener('input', refresh);

// Reclaim the panes a previous load of this page opened.
deepscape.surfaces.list().then((panes) => {
  log(panes.length ? `reclaimed ${panes.map((p) => `${p.key} (${p.shown ? 'shown' : 'hidden'})`).join(', ')}` : 'page loaded — no open panes');
  panes.forEach(watch);
  refresh();
});
