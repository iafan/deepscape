// The changed files of the tab's repository, kept current as the work tree changes. Clicking a
// file's row (or Enter on the selected one) opens its diff in the pane beside the list; j/k or
// the arrow keys move the selection; r, or a click on the totals, reloads.
(() => {
  const { cfg, el } = gd;
  const app = document.getElementById('app');

  const repo = el('span', { class: 'repo' });
  const branch = el('span', { class: 'branch' });
  const totals = el('span', { class: 'totals', role: 'button', title: 'Reload (R)' });
  const bar = el('header', { class: 'bar' }, el('div', { class: 'where' }, repo, branch), totals);
  const list = el('ol', { class: 'files' });
  app.append(bar, list);

  // The bar stays over the top of the page, so a row scrolled into view (select) stops below
  // it rather than under it.
  new ResizeObserver(() => {
    document.documentElement.style.scrollPaddingTop = `${bar.offsetHeight}px`;
  }).observe(bar);

  let files = [];
  // Rows are rebuilt on every change, so the selection and the file showing in the diff pane
  // are kept by path, and survive a refresh while their file is still listed.
  let selected = null;
  let current = null;

  async function load() {
    try {
      const data = await gd.fetchJSON('changes');
      render(data);
    } catch (e) {
      files = [];
      list.replaceChildren();
      totals.replaceChildren();
      gd.status(e.message);
    } finally {
      list.classList.remove('stale');
    }
  }

  function render(data) {
    files = data.files;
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
    list.replaceChildren(...files.map(row));
    rescale();
    const index = files.findIndex(f => f.path === selected);
    if (index >= 0) select(index, { scroll: false });
    gd.status(files.length ? '' : 'No changes.');
  }

  const statusLabels = {
    modified: 'Modified', added: 'Added', deleted: 'Deleted', renamed: 'Renamed', copied: 'Copied',
    untracked: 'Untracked', conflicted: 'Conflicted',
  };

  // A row is one control, like a list in a native app: the whole row takes the click, and
  // nothing in it can be selected on its own. Its bubble shows the lines the file adds and
  // deletes: sized by how many (`rescale`), colored by which prevail (--share in the CSS).
  function row(f) {
    const slash = f.path.lastIndexOf('/');
    const name = f.path.slice(slash + 1);
    const dir = slash >= 0 ? f.path.slice(0, slash) : '';
    let meta = statusLabels[f.status] || f.status;
    if (f.from) meta += ` from ${f.from}`;
    if (f.binary) meta += ' · binary';
    const classes = ['row', 'file', f.status];
    if (f.path === current) classes.push('current');
    return el('li', { class: classes.join(' '), 'data-path': f.path, role: 'button', title: f.path },
      bubble(f),
      el('div', { class: 'body' },
        el('div', { class: 'headline' },
          el('span', { class: 'name' }, name),
          dir && el('span', { class: 'dir' }, dir)),
        el('div', { class: 'meta' }, meta)));
  }

  // The added count over the deleted one, each left out when zero. The bubble's color runs
  // from red (only deletions) to green (only additions) by the share of its lines that are
  // additions; a binary file, with no lines to count, stays neutral.
  function bubble(f) {
    if (f.binary) return el('span', { class: 'bubble binary', title: 'Binary file' }, 'bin');
    const lines = f.added + f.deleted;
    const node = el('span', { class: 'bubble', title: `${f.added} added, ${f.deleted} deleted` },
      f.added > 0 && el('span', { class: 'add' }, gd.plus(gd.compact(f.added))),
      f.deleted > 0 && el('span', { class: 'del' }, gd.minus(gd.compact(f.deleted))));
    node.style.setProperty('--share', lines ? (f.added / lines).toFixed(3) : '0.5');
    return node;
  }

  // Map each file's changed lines (added plus deleted) onto 0…1 against the most changed file
  // in the list, which sizes its bubble (--busy in the CSS). On a square-root scale, as the
  // hackernews list sizes its bubbles: counts are skewed, so a linear scale would leave most
  // bubbles at the minimum.
  function rescale() {
    const top = Math.max(0, ...files.map(f => f.added + f.deleted));
    files.forEach((f, i) => {
      const busy = top ? Math.sqrt((f.added + f.deleted) / top) : 0;
      list.children[i].firstChild.style.setProperty('--busy', busy.toFixed(3));
    });
  }

  function select(index, { scroll = true } = {}) {
    const item = list.children[index];
    if (!item) return;
    list.querySelector('.row.selected')?.classList.remove('selected');
    selected = files[index].path;
    item.classList.add('selected');
    if (scroll) item.scrollIntoView({ block: 'nearest' });
  }

  function selectedIndex() {
    return files.findIndex(f => f.path === selected);
  }

  // Open a file's diff into the pane Deepscape keeps by the name `diff` (a named target):
  // placed right of the list the first time, reused wherever the user has moved it after.
  function open(index) {
    const f = files[index];
    if (!f) return;
    list.querySelector('.current')?.classList.remove('current');
    list.children[index].classList.add('current');
    current = f.path;
    const query = new URLSearchParams({ view: 'diff', path: cfg.path, file: f.path });
    if (f.from) query.set('from', f.from);
    window.open(`deepscape://app/git-diff/?${query}`, 'diff', 'x-deepscape-split=right');
  }

  list.addEventListener('click', e => {
    const item = e.target.closest('.row');
    if (!item || e.button !== 0) return;
    const index = Array.prototype.indexOf.call(list.children, item);
    select(index, { scroll: false });
    open(index);
  });

  // Another repository, from the tab's Edit dialog: loaded in place. Anything else — this pane
  // turned into a diff — reloads the page.
  gd.onArgs = params => {
    if (params.get('view') === 'diff') return false;
    const path = params.get('path');
    if (path && path !== cfg.path) {
      cfg.path = path;
      selected = current = null;
      gd.reload(list);
    }
    return true;
  };

  const reload = () => gd.reload(list);
  totals.addEventListener('click', reload);

  addEventListener('keydown', e => {
    if (e.metaKey || e.ctrlKey || e.altKey) return;
    const index = selectedIndex();
    switch (e.key) {
      case 'j': case 'ArrowDown': select(Math.min(files.length - 1, index + 1)); break;
      case 'k': case 'ArrowUp': select(Math.max(0, index - 1)); break;
      case 'Enter': case 'o': open(index); break;
      case 'r': reload(); break;
      default: return;
    }
    e.preventDefault();
  });

  gd.status('Loading…');
  gd.watch(load);
})();
