// One story's discussion: the story, its text, and the comment tree, each thread
// collapsible. Links — the title, "on Hacker News", links inside comments — open into the
// article pane (hn.openArticle), leaving this one on the discussion.
(() => {
  const { cfg } = hn;
  const el = dsEl;
  const app = document.getElementById('app');

  // Comment and story text is HTML written by strangers, and this page may open panes, so
  // it's rebuilt from an allow-list — HN's own formatting — never inserted as is.
  const ALLOWED = new Set(['P', 'A', 'I', 'EM', 'B', 'STRONG', 'PRE', 'CODE', 'BR']);

  function sanitize(html) {
    const doc = new DOMParser().parseFromString(html || '', 'text/html');
    const out = document.createDocumentFragment();
    copyChildren(doc.body, out);
    markQuotes(out);
    return out;
  }

  // HN has no quote markup: a quote is a paragraph its writer began with ">". HN leaves the
  // first paragraph bare, before any <p>, so it's wrapped in one to be matched like the rest.
  function markQuotes(frag) {
    const first = document.createElement('p');
    while (frag.firstChild && !['P', 'PRE'].includes(frag.firstChild.nodeName)) {
      first.append(frag.firstChild);
    }
    if (first.hasChildNodes()) frag.prepend(first);
    for (const p of frag.children) {
      if (p.tagName === 'P' && p.textContent.trimStart().startsWith('>')) {
        stripQuoteMarker(p);
        p.classList.add('quote');
      }
    }
  }

  // The quote's bar stands in for the ">", so the marker and the space after it are dropped.
  // It can sit inside formatting (<i>&gt; …</i>), hence the walk to the first text.
  function stripQuoteMarker(p) {
    const walker = document.createTreeWalker(p, NodeFilter.SHOW_TEXT);
    for (let t = walker.nextNode(); t; t = walker.nextNode()) {
      if (!t.data.trim()) continue;
      t.data = t.data.replace(/^\s*>\s*/, '');
      return;
    }
  }

  function copyChildren(from, to) {
    for (const node of from.childNodes) {
      if (node.nodeType === Node.TEXT_NODE) {
        to.append(node.textContent);
      } else if (node.nodeType === Node.ELEMENT_NODE) {
        if (!ALLOWED.has(node.tagName)) {
          copyChildren(node, to);   // unwrap: keep the text, drop the element
          continue;
        }
        const copy = document.createElement(node.tagName);
        if (node.tagName === 'A') {
          const href = node.getAttribute('href') || '';
          if (/^https?:\/\//i.test(href)) copy.setAttribute('href', href);
        }
        copyChildren(node, copy);
        to.append(copy);
      }
    }
  }

  // Comments under an item.
  function countComments(item) {
    return (item.children || []).reduce((n, child) => n + 1 + countComments(child), 0);
  }

  // A comment's thread: the comment and every reply under it. Its bubble and its collapsed
  // count both show this, so they agree.
  function threadSize(c) {
    return countComments(c) + 1;
  }

  // When anyone last posted in a subtree (unix seconds): its newest comment, the item's own
  // included.
  function latestActivity(item) {
    return (item.children || []).reduce((t, child) => Math.max(t, latestActivity(child)),
      item.created_at_i || 0);
  }

  // A comment's bubble, like a story's in the list: its thread's size (threadSize), faded by
  // how long the thread has been quiet (hn.coolness). Under 10 comments it's a bare dot, from
  // a bullet for a lone comment to its largest at 9; from 10 it holds the count, sized against
  // the busiest thread in the discussion (--busy in hn.css).
  const COUNTED = 10;
  function bubble(c, busiest) {
    const n = threadSize(c);
    const last = latestActivity(c);
    const counted = n >= COUNTED;
    const busy = !counted ? (n - 1) / (COUNTED - 2)
      : busiest > COUNTED ? Math.sqrt((n - COUNTED) / (busiest - COUNTED)) : 0;
    const title = `${hn.plural(n, 'comment')} · latest ${hn.timeAgo(last)}`;
    const node = el('span', { class: counted ? 'bubble known counted' : 'bubble known', title },
      counted && hn.compact(n));
    node.style.setProperty('--busy', busy.toFixed(3));
    node.style.setProperty('--cool', hn.coolness(last).toFixed(3));
    return node;
  }

  function comment(c, busiest) {
    const replies = (c.children || []).map(child => comment(child, busiest)).filter(Boolean);
    if (!c.author && !c.text && !replies.length) return null;   // deleted, nothing under it
    const hidden = threadSize(c);
    const toggle = el('button', { class: 'toggle', 'aria-expanded': 'true', title: 'Collapse thread' }, '[–]');
    const node = el('li', { class: 'comment' },
      el('div', { class: 'meta' }, bubble(c, busiest), toggle, ' ',
        el('span', { class: 'author' }, c.author || '[deleted]'), ' · ',
        el('span', { class: 'age' }, hn.timeAgo(c.created_at_i)),
        el('span', { class: 'hidden-count' }, ` · ${hn.plural(hidden, 'comment')} hidden`)),
      el('div', { class: 'text' }, c.text ? sanitize(c.text) : '[deleted]'),
      replies.length ? el('ol', { class: 'replies' }, ...replies) : null);
    toggle.addEventListener('click', () => {
      const collapsed = node.classList.toggle('collapsed');
      toggle.textContent = collapsed ? '[+]' : '[–]';
      toggle.setAttribute('aria-expanded', String(!collapsed));
      toggle.title = collapsed ? 'Expand thread' : 'Collapse thread';
    });
    return node;
  }

  function render(story) {
    document.title = story.title || 'Discussion';
    const count = countComments(story);
    // A thread holds every reply under it, so the busiest is a top-level one.
    const busiest = Math.max(0, ...(story.children || []).map(threadSize));
    const articleURL = story.url || hn.itemURL(story.id);
    const meta = [
      story.points != null && hn.plural(story.points, 'point'),
      story.author && `by ${story.author}`,
      hn.timeAgo(story.created_at_i),
      hn.plural(count, 'comment'),
    ].filter(Boolean).join(' · ');
    // The story's own text (Ask HN, Show HN); a link-only story shows the address it links to.
    const body = story.text
      ? el('div', { class: 'story-text text' }, sanitize(story.text))
      : story.url && el('div', { class: 'story-text story-url' }, el('a', { href: story.url }, story.url));
    // Filtered: replaceChildren inserts a null or false argument as the text "null"/"false".
    app.replaceChildren(...[
      el('header', { class: 'story-header' },
        el('h1', {}, el('a', { class: 'title', href: articleURL }, story.title || '')),
        el('div', { class: 'meta' },
          story.url && el('span', { class: 'domain' }, hn.domain(story.url)),
          story.url && ' · ', meta, ' · ',
          el('a', { href: hn.itemURL(story.id) }, 'on Hacker News'))),
      body,
      el('ol', { class: 'thread' }, ...(story.children || []).map(c => comment(c, busiest)).filter(Boolean)),
    ].filter(Boolean));
  }

  // Every link opens into the article pane; a modified click keeps its ordinary meaning.
  app.addEventListener('click', e => {
    const link = e.target.closest('a[href]');
    if (!link || hn.isModified(e)) return;
    e.preventDefault();
    hn.openArticle(link.href);
  });

  // The first load says so; a later one dims the discussion on screen until the next one
  // replaces it. Only the latest load renders, so a quick run of clicks ends on the last story.
  let loads = 0;
  async function load() {
    const load = ++loads;
    const replacing = app.hasChildNodes();
    if (replacing) app.classList.add('stale');
    else hn.status('Loading…');
    try {
      const res = await fetch(`${cfg.root}api/discussion?id=${cfg.item}`);
      if (!res.ok) throw new Error((await res.text()) || res.statusText);
      const story = await res.json();
      if (load !== loads) return;
      render(story);
      hn.status('');
      if (replacing) scrollTo(0, 0);
    } catch (e) {
      if (load !== loads) return;
      hn.status(`Couldn\u2019t load the discussion: ${e.message}`);
    } finally {
      if (load === loads) app.classList.remove('stale');
    }
  }

  // Another story, as the list opens one into this pane: shown in place. Anything else —
  // this pane turned into a list, say — reloads the page.
  hn.onArgs = params => {
    const item = Number(params.get('item'));
    if (params.get('view') !== 'discussion' || !item) return false;
    cfg.item = item;
    cfg.layout = params.get('layout') === 'columns' ? 'columns' : 'stacked';
    load();
    return true;
  };

  load();
})();
