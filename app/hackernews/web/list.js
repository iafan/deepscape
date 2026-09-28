// The story list: one feed, a page at a time. Clicking a story (or Enter on the selected
// one) opens its discussion and its article into the panes beside the list (see
// hn.openDiscussion / hn.openArticle); j/k or the arrow keys move the selection, r reloads.
(() => {
  const { cfg, el } = hn;
  const app = document.getElementById('app');

  const feeds = [['top', 'Top'], ['new', 'New'], ['best', 'Best'], ['ask', 'Ask'], ['show', 'Show']];
  const nav = el('nav', { class: 'feeds' }, ...feeds.map(([value, label]) =>
    el('button', { class: value === cfg.feed ? 'feed active' : 'feed', 'data-feed': value }, label)));
  const refresh = el('button', { class: 'refresh', title: 'Reload (R)' }, 'Reload');
  const list = el('ol', { class: 'stories' });
  const more = el('button', { class: 'more', hidden: true }, 'More');
  app.append(el('header', { class: 'bar' }, el('h1', {}, 'Hacker News'), nav, refresh), list, more);

  let stories = [];
  let page = 0;
  let selected = -1;
  // The story whose panes are showing, marked in the list.
  let current = null;

  // Load page `next` of the feed. Page 1 replaces the list: the stories on screen dim until
  // the new ones arrive (a feed switch, a reload). Later pages (More) append to it. Only the
  // latest load renders, so a quick run of feed switches ends on the last feed.
  let loads = 0;
  async function loadPage(next) {
    const load = ++loads;
    const replacing = next === 1 && stories.length > 0;
    more.hidden = true;
    if (replacing) list.classList.add('stale');
    else hn.status('Loading…');
    try {
      const res = await fetch(`${cfg.root}api/stories?feed=${cfg.feed}&page=${next}`);
      if (!res.ok) throw new Error((await res.text()) || res.statusText);
      const data = await res.json();
      if (load !== loads) return;
      if (next === 1) {
        stories = [];
        selected = -1;
        list.replaceChildren();
        scrollTo(0, 0);
      }
      page = next;
      for (const s of data.stories) {
        list.append(row(s, stories.length));
        stories.push(s);
      }
      more.hidden = !data.more;
      hn.status(stories.length ? '' : 'No stories.');
    } catch (e) {
      if (load !== loads) return;
      hn.status(`Couldn\u2019t load stories: ${e.message}`);
      more.hidden = page === 0;
    } finally {
      if (load === loads) list.classList.remove('stale');
    }
  }

  const reload = () => loadPage(1);

  function markFeed(feed) {
    for (const button of nav.children) button.classList.toggle('active', button.dataset.feed === feed);
  }

  function row(s, index) {
    const titleURL = s.url || hn.itemURL(s.id);
    const meta = [hn.plural(s.score, 'point'), `by ${s.by}`, hn.timeAgo(s.time)].join(' · ');
    return el('li', { class: s.id === current ? 'story current' : 'story', 'data-index': index },
      el('span', { class: 'rank' }, `${index + 1}.`),
      el('div', { class: 'body' },
        el('div', { class: 'headline' },
          el('a', { class: 'title', href: titleURL, target: 'article' }, s.title),
          s.url && el('span', { class: 'domain' }, hn.domain(s.url))),
        el('div', { class: 'meta' }, meta, ' · ',
          el('a', { class: 'comments', href: hn.itemURL(s.id), target: 'discussion' },
            s.comments ? hn.plural(s.comments, 'comment') : 'discuss'))));
  }

  function select(index, { scroll = true } = {}) {
    if (index < 0 || index >= stories.length) return;
    list.children[selected]?.classList.remove('selected');
    selected = index;
    const item = list.children[index];
    item.classList.add('selected');
    if (scroll) item.scrollIntoView({ block: 'nearest' });
  }

  function open(index) {
    const s = stories[index];
    if (!s) return;
    list.querySelector('.current')?.classList.remove('current');
    list.children[index].classList.add('current');
    current = s.id;
    // The discussion first: the article is placed relative to it.
    hn.openDiscussion(s.id);
    if (s.url) hn.openArticle(s.url);
  }

  list.addEventListener('click', e => {
    const item = e.target.closest('.story');
    if (!item || hn.isModified(e)) return;
    e.preventDefault();
    const index = Number(item.dataset.index);
    select(index, { scroll: false });
    open(index);
  });

  nav.addEventListener('click', async e => {
    const button = e.target.closest('.feed');
    if (!button || button.dataset.feed === cfg.feed) return;
    // Shown as picked at once; the feed loads once Deepscape confirms the save (hn.onArgs
    // below). Saved on the tab, so the feed survives a relaunch.
    markFeed(button.dataset.feed);
    list.classList.add('stale');
    const res = await fetch(`save?feed=${button.dataset.feed}`, { method: 'POST' }).catch(() => null);
    if (!res || !res.ok) {
      markFeed(cfg.feed);
      list.classList.remove('stale');
    }
  });

  // Another feed, saved from the buttons above or the tab's Edit dialog: loaded in place. A
  // change of layout needs nothing (hn.openArticle reads it when it opens a pane); anything
  // else — this pane turned into a discussion, say — reloads the page.
  hn.onArgs = params => {
    if (params.get('view') === 'discussion') return false;
    const feed = feeds.some(([value]) => value === params.get('feed')) ? params.get('feed') : 'top';
    cfg.layout = params.get('layout') === 'columns' ? 'columns' : 'stacked';
    if (feed !== cfg.feed) {
      cfg.feed = feed;
      markFeed(feed);
      loadPage(1);
    }
    return true;
  };

  refresh.addEventListener('click', reload);
  more.addEventListener('click', () => loadPage(page + 1));

  addEventListener('keydown', e => {
    if (e.metaKey || e.ctrlKey || e.altKey) return;
    switch (e.key) {
      case 'j': case 'ArrowDown': select(selected + 1); break;
      case 'k': case 'ArrowUp': select(Math.max(0, selected - 1)); break;
      case 'Enter': case 'o': open(selected); break;
      case 'r': reload(); break;
      default: return;
    }
    e.preventDefault();
  });

  loadPage(1);
})();
