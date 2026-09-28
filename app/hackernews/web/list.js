// The story list: one feed, a page at a time. Clicking a story's row (or Enter on the
// selected one) opens its discussion and its article into the panes beside the list (see
// hn.openDiscussion / hn.openArticle); j/k or the arrow keys move the selection, r reloads.
// The last row, More, loads the next page the same way.
(() => {
  const { cfg, el } = hn;
  const app = document.getElementById('app');

  const feeds = [['top', 'Top'], ['new', 'New'], ['best', 'Best'], ['ask', 'Ask'], ['show', 'Show']];
  const nav = el('nav', { class: 'feeds' }, ...feeds.map(([value, label]) =>
    el('button', { class: value === cfg.feed ? 'feed active' : 'feed', 'data-feed': value }, label)));
  const refresh = el('button', { class: 'refresh', title: 'Reload (R)' }, 'Reload');
  const list = el('ol', { class: 'stories' });
  const bar = el('header', { class: 'bar' }, nav, refresh);
  app.append(bar, list);

  // The row after the stories that loads the next page, while there is one. A row like the
  // stories, so it's selected and opened the same way.
  const moreRow = el('li', { class: 'row more-row', role: 'button' }, 'More');

  // The bar stays over the top of the page, so a row scrolled into view (select) stops below
  // it rather than under it.
  new ResizeObserver(() => {
    document.documentElement.style.scrollPaddingTop = `${bar.offsetHeight}px`;
  }).observe(bar);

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
    if (replacing) list.classList.add('stale');
    else if (next > 1) moreRow.textContent = 'Loading…';   // in place of More, where it was picked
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
      moreRow.remove();
      for (const s of data.stories) {
        list.append(row(s));
        stories.push(s);
      }
      moreRow.textContent = 'More';
      if (data.more) list.append(moreRow);
      // A selection on More passes to the first story it brought in, which takes its place.
      if (selected >= 0) select(Math.min(selected, list.children.length - 1), { scroll: false });
      rescale();
      loadActivity(data.stories);
      hn.status(stories.length ? '' : 'No stories.');
    } catch (e) {
      if (load !== loads) return;
      moreRow.textContent = 'More';
      hn.status(`Couldn\u2019t load stories: ${e.message}`);
    } finally {
      if (load === loads) list.classList.remove('stale');
    }
  }

  const reload = () => loadPage(1);

  function markFeed(feed) {
    for (const button of nav.children) button.classList.toggle('active', button.dataset.feed === feed);
  }

  // A row is one control, like a list in a native app: no links inside it, so the whole row
  // takes the click and the pointer, and nothing in it can be dragged or selected on its own.
  // Its bubble shows the story's comment count: sized by how busy the story is (`rescale`),
  // colored by how recently anyone commented (`paint`).
  function row(s) {
    const meta = [hn.plural(s.score, 'point'), `by ${s.by}`, hn.timeAgo(s.time)].join(' · ');
    return el('li', { class: s.id === current ? 'row story current' : 'row story',
                      'data-id': s.id, role: 'button' },
      el('span', { class: 'bubble', title: hn.plural(s.comments, 'comment') }, compact(s.comments)),
      el('div', { class: 'body' },
        el('div', { class: 'headline' },
          el('span', { class: 'title' }, s.title),
          s.url && el('span', { class: 'domain' }, hn.domain(s.url))),
        el('div', { class: 'meta' }, meta)));
  }

  // The comment count, short enough for its bubble: 1234 → 1.2k.
  function compact(n) {
    return n < 1000 ? String(n) : `${(n / 1000).toFixed(n < 10000 ? 1 : 0).replace(/\.0$/, '')}k`;
  }

  // Map each story's comment count onto 0…1 against the busiest story in the list, which sizes
  // its bubble (--busy in hn.css), so the biggest discussions stand out. On a square-root
  // scale: counts are skewed, so a linear one would leave most bubbles near the minimum, while
  // a log scale lifts a story with a comment or two nearly to the middle. Run whenever the list
  // changes, as its busiest may.
  function rescale() {
    const top = Math.max(0, ...stories.map(s => s.comments));
    stories.forEach((s, i) => {
      const busy = top ? Math.sqrt(s.comments / top) : 0;
      list.children[i].firstChild.style.setProperty('--busy', busy.toFixed(3));
    });
  }

  // When each story last saw activity (unix seconds): its newest comment, or its posting for a
  // story with none, so a story just posted starts hot. Kept across reloads, so a reloaded
  // row takes its color at once while its fresh time loads.
  const lastActive = new Map();

  // Fetch each story's last comment, one request apiece so each bubble colors as its answer
  // arrives; until then it stays neutral rather than showing a temperature it may not have.
  function loadActivity(batch) {
    for (const s of batch) {
      if (lastActive.has(s.id)) paint(s.id);
      fetch(`${cfg.root}api/last-comment?id=${s.id}`)
        .then(res => res.ok ? res.json() : Promise.reject(new Error(res.statusText)))
        .then(({ last }) => {
          lastActive.set(s.id, last || s.time);
          paint(s.id);
        })
        .catch(() => {});   // leaves the bubble neutral
    }
  }

  // Fade a story's bubble by how long it's been quiet: solid under a minute, faintest at 12
  // hours and beyond (--cool in hn.css). On a log scale, so the last hour — where activity
  // matters most — spans most of the range: 10 minutes is about a third of the way, an hour
  // past half.
  const HOT_SECONDS = 60, COLD_SECONDS = 12 * 3600;
  function paint(id) {
    const bubble = list.querySelector(`.story[data-id="${id}"] .bubble`);
    const last = lastActive.get(id);
    if (!bubble || last == null) return;
    const quiet = Math.max(HOT_SECONDS, Date.now() / 1000 - last);
    const cool = Math.min(1, Math.log(quiet / HOT_SECONDS) / Math.log(COLD_SECONDS / HOT_SECONDS));
    bubble.style.setProperty('--cool', cool.toFixed(3));
    bubble.classList.add('known');
    const s = stories.find(story => story.id === id);
    bubble.title = s && s.comments
      ? `${hn.plural(s.comments, 'comment')} · latest ${hn.timeAgo(last)}`
      : 'No comments yet';
  }

  // Stories cool as time passes, so the colors are brought up to date every minute.
  setInterval(() => { for (const id of lastActive.keys()) paint(id); }, 60000);

  // Select row `index` of the list — a story, or More after them.
  function select(index, { scroll = true } = {}) {
    const item = list.children[index];
    if (!item) return;
    list.querySelector('.row.selected')?.classList.remove('selected');
    selected = index;
    item.classList.add('selected');
    if (scroll) item.scrollIntoView({ block: 'nearest' });
  }

  function open(index) {
    if (list.children[index] === moreRow) {
      loadPage(page + 1);
      return;
    }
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
    const item = e.target.closest('.row');
    if (!item || e.button !== 0) return;
    const index = Array.prototype.indexOf.call(list.children, item);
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
