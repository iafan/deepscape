// The changed files of the tab's repository, kept current as the work tree changes, in a
// <ds-nav-list>. Clicking a file's row (or Enter on the selected one) opens its diff in the pane
// beside the list; j/k or the arrow keys move the selection; r, or a click on the totals,
// reloads.
(() => {
  const { cfg } = gd;
  const el = dsEl;
  const app = document.getElementById('app');

  const repo = el('span', { class: 'repo' });
  const branch = el('span', { class: 'branch' });
  const totals = el('span', { class: 'totals', role: 'button', title: 'Reload (R)' });
  const bar = el('ds-sticky-header', { class: 'bar' }, el('div', { class: 'where' }, repo, branch), totals);
  const list = el('ds-nav-list', { class: 'files', 'page-keys': true });
  app.append(bar, list);

  // The most lines any listed file changed, which sizes the bubbles (bubble).
  let topLines = 0;

  async function load() {
    try {
      const data = await gd.fetchJSON('changes');
      render(data);
    } catch (e) {
      list.value = [];
      totals.replaceChildren();
      gd.status(e.message);
    } finally {
      list.classList.remove('stale');
    }
  }

  function render(data) {
    const files = data.files;
    document.title = `${data.name} changes`;
    repo.textContent = data.name;
    branch.textContent = data.branch;
    const added = files.reduce((sum, f) => sum + f.added, 0);
    const deleted = files.reduce((sum, f) => sum + f.deleted, 0);
    totals.replaceChildren(...(files.length ? [
      el('span', { class: 'count' }, `${files.length} ${files.length === 1 ? 'file' : 'files'}`),
      el('span', { class: 'add' }, gd.plus(added)),
      el('span', { class: 'del' }, gd.minus(deleted)),
    ] : []));
    topLines = Math.max(0, ...files.map(f => f.added + f.deleted));
    // Rows are rebuilt on every change; the list keeps the selection and the file showing in
    // the diff pane by path, so both survive a refresh while their file is still listed.
    list.value = files;
    gd.status(files.length ? '' : 'No changes.');
  }

  const statusLabels = {
    modified: 'Modified', added: 'Added', deleted: 'Deleted', renamed: 'Renamed', copied: 'Copied',
    untracked: 'Untracked', conflicted: 'Conflicted',
  };

  // A row is one control, like a list in a native app: the whole row takes the click, and
  // nothing in it can be selected on its own. Its bubble shows the lines the file adds and
  // deletes: sized by how many, colored by which prevail (--share in the CSS).
  list.itemKey = f => f.path;
  list.renderItem = f => {
    const slash = f.path.lastIndexOf('/');
    const name = f.path.slice(slash + 1);
    const dir = slash >= 0 ? f.path.slice(0, slash) : '';
    let meta = statusLabels[f.status] || f.status;
    if (f.from) meta += ` from ${f.from}`;
    if (f.binary) meta += ' · binary';
    return el('div', { class: `file ${f.status}`, title: f.path },
      bubble(f),
      el('div', { class: 'body' },
        el('div', { class: 'headline' },
          el('span', { class: 'name' }, name),
          dir && el('span', { class: 'dir' }, dir)),
        el('div', { class: 'meta' }, meta)));
  };

  // The added count over the deleted one, each left out when zero. The bubble's color runs
  // from red (only deletions) to green (only additions) by the share of its lines that are
  // additions; a binary file, with no lines to count, stays neutral. Its size maps the file's
  // changed lines onto 0…1 against the most changed file in the list (--busy in the CSS), on a
  // square-root scale, as the hackernews list sizes its bubbles: counts are skewed, so a linear
  // scale would leave most bubbles at the minimum.
  function bubble(f) {
    if (f.binary) return el('span', { class: 'bubble binary', title: 'Binary file' }, 'bin');
    const lines = f.added + f.deleted;
    const node = el('span', { class: 'bubble', title: `${f.added} added, ${f.deleted} deleted` },
      f.added > 0 && el('span', { class: 'add' }, gd.plus(gd.compact(f.added))),
      f.deleted > 0 && el('span', { class: 'del' }, gd.minus(gd.compact(f.deleted))));
    node.style.setProperty('--share', lines ? (f.added / lines).toFixed(3) : '0.5');
    node.style.setProperty('--busy', (topLines ? Math.sqrt(lines / topLines) : 0).toFixed(3));
    return node;
  }

  // Open a file's diff into the pane Deepscape keeps by the name `diff` (a named target):
  // placed right of the list the first time, reused wherever the user has moved it after.
  list.addEventListener('open', e => {
    const f = e.detail.item;
    list.current = f.path;
    const query = new URLSearchParams({ view: 'diff', path: cfg.path, file: f.path });
    if (f.from) query.set('from', f.from);
    window.open(`deepscape://app/git-diff/?${query}`, 'diff', 'x-deepscape-split=right');
  });

  // Another repository, from the tab's Edit dialog: loaded in place. Anything else — this pane
  // turned into a diff — reloads the page.
  gd.onArgs = params => {
    if (params.get('view') === 'diff') return false;
    const path = params.get('path');
    if (path && path !== cfg.path) {
      cfg.path = path;
      list.select(-1);
      list.current = null;
      gd.reload(list);
    }
    return true;
  };

  const reload = () => gd.reload(list);
  totals.addEventListener('click', reload);

  // The list moves and opens with its own keys (ds-nav-list); r reloads.
  addEventListener('keydown', e => {
    if (e.defaultPrevented || e.metaKey || e.ctrlKey || e.altKey || e.key !== 'r') return;
    reload();
    e.preventDefault();
  });

  gd.status('Loading…');
  gd.watch(load);
})();
