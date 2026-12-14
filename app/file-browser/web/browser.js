// The file browser: one folder under the tab's root at a time, in a <ds-nav-list>. Opening a
// folder enters it; opening a file shows it in the preview app, in a pane beside the list
// that later files load into too. h, ← or Backspace go up a folder, l or → open like Enter,
// r reloads, and . shows or hides dotfiles. The page's config — its resolved args — is
// `window.FB` (see pageConfig in routes.go).
(() => {
  const cfg = window.FB;
  const el = dsEl;
  const list = document.getElementById('files');
  const crumbs = document.querySelector('.crumbs');
  const statusEl = document.getElementById('status');

  // Folders first, then names in the order Finder gives them: case-insensitive, and with
  // numbers by value, so file2 comes before file10. A file's listing leaves `dir` out
  // (folder.go), hence the Number(!!…).
  const collator = new Intl.Collator(undefined, { numeric: true, sensitivity: 'base' });
  const byFolderThenName = (a, b) =>
    (Number(!!b.dir) - Number(!!a.dir)) || collator.compare(a.name, b.name);

  // The row above a subfolder's entries that goes up to its parent. Its key holds a slash,
  // which no entry's name can, so it never takes an entry's selection.
  const PARENT = { parent: true };

  const rootPath = cfg.root.replace(/(.)\/$/, '$1');
  const join = (dir, name) => (dir ? `${dir}/${name}` : name);
  const parentOf = dir => dir.slice(0, Math.max(0, dir.lastIndexOf('/')));
  const baseName = dir => dir.slice(dir.lastIndexOf('/') + 1);
  const absPath = rel => (rel ? `${rootPath === '/' ? '' : rootPath}/${rel}` : rootPath);

  // The folder on screen, and its entries, sorted, dotfiles included.
  let shown = null;
  let entries = [];
  // The file showing in the preview pane, under the root; its row is marked while its folder
  // is on screen.
  let previewing = null;
  // The range of the visible files' sizes, as logs, which sizes their dots (sizeDot).
  let sizeRange = { low: 0, high: 0 };

  function status(text) {
    statusEl.textContent = text || '';
    statusEl.hidden = !text;
  }

  // Load `dir` and show it. Entering another folder dims the one on screen until it arrives,
  // then selects `select` (an entry's name) or its first row. Listing the folder on screen
  // again (a change on disk, r) keeps the selection on the same entry, or on the row where it
  // was when the entry is gone. Only the latest load renders, so a quick run of moves ends on
  // the last folder.
  let loads = 0;
  async function show(dir, { select } = {}) {
    const load = ++loads;
    const entering = dir !== shown;
    if (entering && shown !== null) list.classList.add('stale');
    try {
      const res = await fetch(`list?dir=${encodeURIComponent(dir)}`);
      if (!res.ok) throw new Error((await res.text()) || res.statusText);
      const data = await res.json();
      if (load !== loads) return;
      // A folder that's gone lists its nearest existing parent (listFolder in folder.go),
      // which becomes the tab's.
      if (data.dir !== dir) save({ dir: data.dir });
      const moved = data.dir !== shown;
      shown = data.dir;
      entries = data.entries.sort(byFolderThenName);
      render({ entering: moved, select });
    } catch (e) {
      if (load !== loads) return;
      status(`Couldn\u2019t list the folder: ${e.message}`);
    } finally {
      if (load === loads) list.classList.remove('stale');
    }
  }

  function visible() {
    return cfg.hidden ? entries : entries.filter(e => !e.name.startsWith('.'));
  }

  // The list's rows: the parent row, except at the root, then the visible entries.
  function rows() {
    return shown ? [PARENT, ...visible()] : visible();
  }

  function render({ entering = false, select } = {}) {
    const before = list.selectedIndex;
    if (entering) list.value = [];
    const logs = visible().filter(e => !e.dir).map(e => Math.log1p(e.size));
    sizeRange = { low: Math.min(...logs), high: Math.max(...logs) };
    list.value = rows();
    list.current = previewing && parentOf(previewing) === shown ? baseName(previewing) : null;
    if (entering) {
      scrollTo(0, 0);
      // Entering a folder selects its first row — the parent row, below the root — so Enter
      // goes straight back up.
      const index = select ? list.indexOfKey(select) : -1;
      list.select(index >= 0 ? index : Math.min(0, list.value.length - 1));
    } else if (list.selectedIndex < 0 && before >= 0) {
      list.select(Math.min(before, list.value.length - 1), { scroll: false });
    }
    renderCrumbs();
    document.title = baseName(absPath(shown)) || '/';
    status(visible().length ? '' : entries.length ? 'Only hidden files (press . to show them)' : 'Empty folder');
  }

  // The root, then each folder down to the one shown. The root shows its own name, with its
  // full path on hover.
  function renderCrumbs() {
    const parts = shown ? shown.split('/') : [];
    const items = [crumb('', baseName(rootPath) || '/', rootPath)];
    parts.forEach((part, i) => {
      items.push(el('span', { class: 'crumb-sep', 'aria-hidden': 'true' }, '\u203a'));
      items.push(crumb(parts.slice(0, i + 1).join('/'), part));
    });
    crumbs.replaceChildren(...items);
  }

  function crumb(dir, label, title) {
    const button = el('button', { class: 'crumb', title }, label);
    button.addEventListener('click', () => {
      // A folder above the shown one goes back to the entry that leads down toward it.
      const below = shown.slice(dir ? dir.length + 1 : 0).split('/')[0];
      navigate(dir, below);
    });
    return button;
  }

  // Show `dir` and save it as the tab's, so the tab reopens there.
  function navigate(dir, select) {
    if (dir === shown) {
      if (select) list.select(list.indexOfKey(select));
      return;
    }
    show(dir, { select });
    save({ dir });
  }

  function goUp() {
    if (shown) navigate(parentOf(shown), baseName(shown));
  }

  // Show the file in the preview app, in the pane named `preview` beside the list. The tab's
  // folder is the preview's root, so a Markdown file's `/…` and `../` paths resolve within it.
  function preview(rel) {
    previewing = rel;
    list.current = baseName(rel);
    const query = new URLSearchParams({ file: absPath(rel), root: rootPath });
    window.open(`deepscape://app/preview/?${query}`, 'preview', 'x-deepscape-split=right');
  }

  list.itemKey = entry => (entry === PARENT ? '/..' : entry.name);
  list.renderItem = entry => {
    if (entry === PARENT) {
      return el('div', { class: 'entry parent', title: absPath(parentOf(shown)) },
        icon(PARENT_ICON), el('span', { class: 'name' }, 'Parent folder'));
    }
    const classes = ['entry'];
    if (entry.dir) classes.push('folder');
    if (entry.link) classes.push('link');
    if (entry.name.startsWith('.')) classes.push('hidden-entry');
    return el('div', { class: classes.join(' '), title: entry.link ? 'Symbolic link' : null },
      entry.dir ? icon(FOLDER_ICON) : sizeDot(entry.size),
      el('span', { class: 'name' }, entry.name),
      el('span', { class: 'meta' },
        el('span', { class: 'size' }, entry.dir ? '' : formatSize(entry.size)),
        modified(entry.modified)),
      el('span', { class: 'chevron', 'aria-hidden': 'true' }, entry.dir ? '\u203a' : ''));
  };

  list.addEventListener('open', e => {
    const { item } = e.detail;
    if (item === PARENT) goUp();
    else if (item.dir) navigate(join(shown, item.name));
    else preview(join(shown, item.name));
  });

  // Saved args come back as the tab's `args` message once Deepscape has stored them. The
  // page's own saves are already on screen, so their echoes only update its URL; an echo can
  // lag behind a later move, so it must not move the page back. Anything else — the tab's
  // Edit dialog, a config file — is applied: another folder or hidden setting in place,
  // another root by reloading.
  const unconfirmed = [];
  function save(changes) {
    unconfirmed.push(changes);
    fetch(`save?${new URLSearchParams(changes)}`, { method: 'POST' }).catch(() => {});
  }
  function isEcho(params) {
    const i = unconfirmed.findIndex(c => Object.entries(c).every(([k, v]) => (params.get(k) || '') === v));
    if (i < 0) return false;
    unconfirmed.splice(0, i + 1);
    return true;
  }

  const loadedRoot = new URLSearchParams(location.search).get('root') || '';
  addEventListener('message', e => {
    if (e.source !== window || !e.data) return;
    if (e.data.type === 'refresh') {
      if (shown !== null) show(shown);
    } else if (e.data.type === 'args') {
      const params = new URLSearchParams(e.data.query);
      if ((params.get('root') || '') !== loadedRoot) {
        location.replace('?' + e.data.query);
        return;
      }
      history.replaceState(history.state, '', '?' + e.data.query);
      if (isEcho(params)) return;
      const hidden = params.get('hidden') === 'true';
      if (hidden !== cfg.hidden) {
        cfg.hidden = hidden;
        render();
      }
      show(params.get('dir') || '');
    }
  });

  addEventListener('keydown', e => {
    if (e.defaultPrevented || e.metaKey || e.ctrlKey || e.altKey) return;
    switch (e.key) {
      case 'h': case 'ArrowLeft': case 'Backspace': goUp(); break;
      case 'l': case 'ArrowRight': list.open(list.selectedIndex, e); break;
      case 'r': if (shown !== null) show(shown); break;
      case '.':
        cfg.hidden = !cfg.hidden;
        render();
        save({ hidden: String(cfg.hidden) });
        break;
      default: return;
    }
    e.preventDefault();
  });

  // Cmd+C copies the selected entry's path, relative to the root, unless text is selected on
  // the page. WebKit enables Edit › Copy with nothing selected only when `beforecopy` is
  // canceled; without that, Cmd+C never reaches the `copy` event.
  function copyablePath() {
    const item = list.selectedItem;
    if (!item || item === PARENT || !getSelection().isCollapsed) return null;
    return join(shown, item.name);
  }
  addEventListener('beforecopy', e => {
    if (copyablePath() !== null) e.preventDefault();
  });
  addEventListener('copy', e => {
    const rel = copyablePath();
    if (rel === null) return;
    e.clipboardData.setData('text/plain', rel);
    e.preventDefault();
  });

  const FOLDER_ICON = '<path d="M1.5 2.5a1 1 0 0 1 1-1h3.6l1.5 1.5h5.9a1 1 0 0 1 1 1v8.5a1 1 0 0 1-1 1h-11a1 1 0 0 1-1-1z" fill="currentColor"/>';
  const PARENT_ICON = '<path d="M13.5 8h-11M6.5 4 2.5 8l4 4" fill="none" stroke="currentColor" stroke-width="1.4" stroke-linecap="round" stroke-linejoin="round"/>';
  function icon(paths) {
    const span = el('span', { class: 'icon', 'aria-hidden': 'true' });
    span.innerHTML = `<svg viewBox="0 0 16 16" width="100%" height="100%">${paths}</svg>`;
    return span;
  }

  // A file's size as a dot, from smallest to largest across the folder's files (--busy in
  // browser.css). On a log scale between the smallest and the largest: sizes in one folder can
  // span bytes to gigabytes, and on a linear or square-root scale all but the largest few
  // would sit at the minimum. A folder of one size gives every dot the middle.
  function sizeDot(size) {
    const { low, high } = sizeRange;
    const busy = high > low ? (Math.log1p(size) - low) / (high - low) : 0.5;
    const dot = el('span', { class: 'icon dot', 'aria-hidden': 'true' });
    dot.style.setProperty('--busy', busy.toFixed(3));
    return dot;
  }

  // Sizes in the decimal units Finder uses: 1 KB is 1000 bytes.
  function formatSize(bytes) {
    if (bytes < 1000) return `${bytes} B`;
    const units = ['KB', 'MB', 'GB', 'TB'];
    let n = bytes, unit = -1;
    do { n /= 1000; unit++; } while (n >= 1000 && unit < units.length - 1);
    return `${n < 10 ? n.toFixed(1).replace(/\.0$/, '') : Math.round(n)} ${units[unit]}`;
  }

  // How long ago an entry changed, in words, faded by age (--fresh in browser.css): full
  // strength for a change just now, down to dim at FADED_AGE and beyond. On a log scale, like
  // the size dots: on a linear one, everything but the last few hours' changes would read as
  // old.
  const FADED_AGE = 90 * 24 * 60 * 60;
  const JUST_NOW = 60;
  function modified(seconds) {
    const age = Math.max(0, Date.now() / 1000 - seconds);
    const span = el('span', { class: 'modified' }, timeAgo(age));
    const faded = (Math.log(Math.max(age, JUST_NOW)) - Math.log(JUST_NOW)) / (Math.log(FADED_AGE) - Math.log(JUST_NOW));
    span.style.setProperty('--fresh', (1 - Math.min(faded, 1)).toFixed(3));
    return span;
  }

  // In the largest whole unit: 59 minutes ago, then 1 hour ago. A future time — a clock ahead
  // of this Mac's — counts as just now.
  const relative = new Intl.RelativeTimeFormat('en', { numeric: 'always' });
  const UNITS = [['year', 365 * 86400], ['month', 30 * 86400], ['day', 86400], ['hour', 3600], ['minute', 60]];
  function timeAgo(age) {
    if (age < JUST_NOW) return 'A few moments ago';
    const [unit, length] = UNITS.find(([, length]) => age >= length);
    return relative.format(-Math.floor(age / length), unit);
  }

  show(cfg.dir);
})();
