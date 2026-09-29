// Shared by the list and discussion pages: opening a story's panes, and small formatting
// helpers. The page's config — its resolved args — is `window.HN` (see pageConfig in
// routes.go).
window.hn = (() => {
  const cfg = window.HN;

  // New args arrive as Deepscape's `args` tab message. A page that can show them in place
  // sets `hn.onArgs`, which returns true when it did, and the new args go into the page's
  // URL, so a reload keeps them; otherwise the page reloads on them.
  addEventListener('message', e => {
    if (e.source !== window || !e.data || e.data.type !== 'args') return;
    if (api.onArgs && api.onArgs(new URLSearchParams(e.data.query))) {
      history.replaceState(history.state, '', '?' + e.data.query);
    } else {
      location.replace('?' + e.data.query);
    }
  });

  // A story opens into two panes Deepscape keeps by name (named targets): its discussion,
  // and its article. The features place each pane the first time; later opens reuse it
  // wherever the user has moved it. The discussion page opens its links into the article
  // pane too — `of=discussion` names itself there.
  function openDiscussion(id) {
    const query = new URLSearchParams({ view: 'discussion', item: id, layout: cfg.layout });
    window.open(`deepscape://app/hackernews/?${query}`, 'discussion', 'x-deepscape-split=right');
  }

  function openArticle(url) {
    const features = cfg.layout === 'columns'
      ? 'x-deepscape-split=right,x-deepscape-of=discussion'
      : 'x-deepscape-split=below,x-deepscape-of=discussion';
    window.open(url, 'article', features);
  }

  // Whether a click should keep its ordinary meaning (⌘-click opens a new tab, and so on)
  // rather than open into a named pane.
  function isModified(e) {
    return e.button !== 0 || e.metaKey || e.ctrlKey || e.shiftKey || e.altKey;
  }

  function itemURL(id) {
    return `https://news.ycombinator.com/item?id=${id}`;
  }

  function domain(url) {
    try { return new URL(url).hostname.replace(/^www\./, ''); } catch (e) { return ''; }
  }

  function timeAgo(seconds) {
    const s = Math.max(0, Date.now() / 1000 - seconds);
    const units = [['year', 31536000], ['month', 2592000], ['day', 86400], ['hour', 3600], ['minute', 60]];
    for (const [name, size] of units) {
      const n = Math.floor(s / size);
      if (n >= 1) return `${n} ${name}${n === 1 ? '' : 's'} ago`;
    }
    return 'just now';
  }

  function plural(n, word) {
    return `${n} ${word}${n === 1 ? '' : 's'}`;
  }

  // Build an element: `el('a', { class: 'title', href }, 'text', child…)`. Text is set as
  // text, never parsed as HTML.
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

  // A comment count short enough for a bubble: 1234 → 1.2k.
  function compact(n) {
    return n < 1000 ? String(n) : `${(n / 1000).toFixed(n < 10000 ? 1 : 0).replace(/\.0$/, '')}k`;
  }

  // How quiet a bubble's thread has been since `last` (unix seconds), as its --cool (hn.css):
  // 0 under a minute, 1 at 12 hours and beyond. On a log scale, so the last hour — where
  // activity matters most — spans most of the range: 10 minutes is about a third of the way,
  // an hour past half.
  const HOT_SECONDS = 60, COLD_SECONDS = 12 * 3600;
  function coolness(last) {
    const quiet = Math.max(HOT_SECONDS, Date.now() / 1000 - last);
    return Math.min(1, Math.log(quiet / HOT_SECONDS) / Math.log(COLD_SECONDS / HOT_SECONDS));
  }

  const statusEl = document.getElementById('status');
  function status(text) {
    statusEl.textContent = text || '';
    statusEl.hidden = !text;
  }

  const api = { cfg, openDiscussion, openArticle, isModified, itemURL, domain, timeAgo, plural,
    compact, coolness, el, status, onArgs: null };
  return api;
})();
