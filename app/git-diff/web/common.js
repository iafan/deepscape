// Shared by the list and diff pages: args and change messages, fetching the tab's data, and
// small helpers. The page's config — its resolved args — is `window.GD` (see pageConfig in
// routes.go).
window.gd = (() => {
  const cfg = window.GD;

  // Deepscape's tab messages. New args (`args`) go to `gd.onArgs`, which returns true when the
  // page showed them in place, and the new args go into the page's URL, so a reload keeps
  // them; otherwise the page reloads on them. `changed` says the work tree changed, and the
  // page refetches (`gd.watch`).
  addEventListener('message', e => {
    if (e.source !== window || !e.data) return;
    if (e.data.type === 'args') {
      if (api.onArgs && api.onArgs(new URLSearchParams(e.data.query))) {
        history.replaceState(history.state, '', '?' + e.data.query);
      } else {
        location.replace('?' + e.data.query);
      }
    } else if (e.data.type === 'changed') {
      refetch();
    }
  });

  // Run `load` now, and again whenever the work tree changes. A burst of changes (a checkout,
  // a build writing files) runs it once it settles, and never twice at a time: a change during
  // a run runs it once more afterwards, so the page ends on the latest state.
  let load = null, running = false, again = false, timer = 0;
  function watch(fn) {
    load = fn;
    refetch(0);
  }
  function refetch(delay = 150) {
    clearTimeout(timer);
    timer = setTimeout(async () => {
      if (!load) return;
      if (running) { again = true; return; }
      running = true;
      try { await load(); } finally { running = false; }
      if (again) { again = false; refetch(0); }
    }, delay);
  }

  // Load again at once, dimming `content` until the new one replaces it: an explicit reload,
  // or another file or repository shown in place.
  function reload(content) {
    content.classList.add('stale');
    refetch(0);
  }

  // The tab's data (`changes` or `diff`, see routes.go). Rejects with git's message.
  async function fetchJSON(name) {
    const res = await fetch(name, { cache: 'no-store' });
    if (!res.ok) throw new Error((await res.text()).trim() || res.statusText);
    return res.json();
  }

  // Build an element: `el('span', { class: 'name' }, 'text', child…)`. Text is set as text,
  // never parsed as HTML.
  function el(tag, attrs, ...children) {
    const node = document.createElement(tag);
    for (const [key, value] of Object.entries(attrs || {})) {
      if (value != null && value !== false) node.setAttribute(key, value === true ? '' : value);
    }
    for (const child of children) {
      if (child != null && child !== false) node.append(child);
    }
    return node;
  }

  // A line count short enough for a bubble: 1234 → 1.2k.
  function compact(n) {
    return n < 1000 ? String(n) : `${(n / 1000).toFixed(n < 10000 ? 1 : 0).replace(/\.0$/, '')}k`;
  }

  // The counts as a diff shows them, the minus a true minus sign so it lines up with the plus.
  const plus = n => `+${n}`;
  const minus = n => `−${n}`;

  const statusEl = document.getElementById('status');
  function status(text) {
    statusEl.textContent = text || '';
    statusEl.hidden = !text;
  }

  const api = { cfg, watch, refetch, reload, fetchJSON, el, compact, plus, minus, status, onArgs: null };
  return api;
})();
