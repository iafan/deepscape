// One file's diff against HEAD, in the theme's terminal font, kept current as the work tree
// changes. The list opens it into its `diff` pane, and shows another file here in place. A
// click on the totals reloads it.
(() => {
  const { cfg } = gd;
  const el = dsEl;
  const app = document.getElementById('app');

  const name = el('span', { class: 'path' });
  const from = el('span', { class: 'from' });
  const totals = el('span', { class: 'totals', role: 'button', title: 'Reload' });
  const bar = el('ds-sticky-header', { class: 'bar' }, el('div', { class: 'where' }, name, from), totals);
  const body = el('div', { class: 'lines' });
  app.append(bar, body);

  async function load() {
    // A refresh of the same file keeps the reader's place; another file starts at its top.
    const file = cfg.file;
    const scroll = body.dataset.file === file ? scrollY : 0;
    let data = null, error = null;
    try {
      data = await gd.fetchJSON('diff');
    } catch (e) {
      error = e;
    }
    // Another file was picked meanwhile: its own load follows, and leaves the pane dimmed until
    // it lands.
    if (file !== cfg.file) return;
    if (data) {
      render(data);
    } else {
      body.replaceChildren();
      totals.replaceChildren();
      gd.status(error.message);
    }
    body.dataset.file = file;
    body.classList.remove('stale');
    scrollTo(0, scroll);
  }

  function render(data) {
    const slash = data.path.lastIndexOf('/');
    document.title = data.path.slice(slash + 1);
    name.textContent = data.path;
    from.textContent = data.from ? `from ${data.from}` : '';

    const { lines, added, deleted, binary } = parse(data.diff);
    // A zero count is left out, as in the list's bubbles.
    totals.replaceChildren(...[
      added > 0 && el('span', { class: 'add' }, gd.plus(added)),
      deleted > 0 && el('span', { class: 'del' }, gd.minus(deleted)),
    ].filter(Boolean));
    const fragment = document.createDocumentFragment();
    for (const line of lines) fragment.append(renderLine(line));
    body.replaceChildren(fragment);

    if (binary) gd.status('Binary file.');
    else if (data.truncated) gd.status('The diff is too large to show in full.');
    else if (!lines.length) gd.status(data.from ? 'Renamed, with no changes.' : 'No changes.');
    else gd.status('');
    if (data.truncated) body.append(el('div', { class: 'line note' }, '…'));
  }

  // Parse git's unified diff into the lines shown: hunk headers, and each line of a hunk with
  // its number in the old file, the new one, or both. The file headers before the first hunk
  // (`diff --git`, `index`, `---`, `+++`) are left out — the bar names the file.
  function parse(text) {
    const lines = [];
    let added = 0, deleted = 0, binary = false;
    let inHunk = false, oldNo = 0, newNo = 0;
    for (const line of text.split('\n')) {
      if (line.startsWith('diff ')) {
        inHunk = false;
      } else if (line.startsWith('@@')) {
        // A merge conflict's combined diff (`@@@`) has no such ranges: its lines go unnumbered.
        const m = /^@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@/.exec(line);
        inHunk = true;
        oldNo = m ? +m[1] : NaN;
        newNo = m ? +m[2] : NaN;
        lines.push({ kind: 'hunk', text: line });
      } else if (!inHunk) {
        if (line.startsWith('Binary files ')) binary = true;
      } else if (line[0] === '+') {
        added++;
        lines.push({ kind: 'add', newNo: newNo++, text: line.slice(1) });
      } else if (line[0] === '-') {
        deleted++;
        lines.push({ kind: 'del', oldNo: oldNo++, text: line.slice(1) });
      } else if (line[0] === ' ') {
        lines.push({ kind: 'ctx', oldNo: oldNo++, newNo: newNo++, text: line.slice(1) });
      } else if (line[0] === '\\') {
        lines.push({ kind: 'note', text: line.slice(2) });
      }
    }
    return { lines, added, deleted, binary };
  }

  // A line as a row of the grid: the old and new line numbers, the sign, the text.
  const signs = { add: '+', del: '−', ctx: ' ' };
  const number = n => Number.isFinite(n) ? String(n) : '';
  function renderLine(line) {
    if (line.kind === 'hunk' || line.kind === 'note') {
      return el('div', { class: `line ${line.kind}` }, el('span', { class: 'text' }, line.text));
    }
    return el('div', { class: `line ${line.kind}` },
      el('span', { class: 'num' }, number(line.oldNo)),
      el('span', { class: 'num' }, number(line.newNo)),
      el('span', { class: 'sign' }, signs[line.kind]),
      el('span', { class: 'text' }, line.text));
  }

  // Another file, opened from the list: shown in place. Anything else — this pane turned into
  // the list — reloads the page.
  gd.onArgs = params => {
    if (params.get('view') !== 'diff' || !params.get('file')) return false;
    cfg.file = params.get('file');
    gd.reload(body);
    return true;
  };

  totals.addEventListener('click', () => gd.reload(body));

  gd.status('Loading…');
  gd.watch(load);
})();
