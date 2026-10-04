// The story list: one feed, a page at a time, in a <ds-nav-list>. Clicking a story's row (or
// Enter on the selected one) opens its discussion and its article into the panes beside the
// list (see hn.openDiscussion / hn.openArticle); j/k or the arrow keys move the selection; r,
// or a click on the current feed's button, reloads.
// The last row, More, loads the next page the same way.
(() => {
  const { cfg } = hn;
  const el = dsEl;
  const app = document.getElementById('app');

  const feeds = [['top', 'Top'], ['new', 'New'], ['best', 'Best'], ['ask', 'Ask'], ['show', 'Show']];
  const nav = el('nav', { class: 'feeds' }, ...feeds.map(([value, label]) =>
    el('button', { class: 'feed', 'data-feed': value }, label)));
  const list = el('ds-nav-list', { class: 'stories', 'page-keys': true });
  const bar = el('ds-sticky-header', { class: 'bar' }, nav);
  app.append(bar, list);

  // The row after the stories that loads the next page, while there is one. An item like the
  // stories, so it's selected and opened the same way.
  const MORE = { more: true };
  let moreLabel = null;

  let stories = [];
  let page = 0;
  // Each story's bubble, by id, for rescale and paint to reach; the rows build them.
  const bubbles = new Map();

  // Load page `next` of the feed. Page 1 replaces the list: the stories on screen dim until
  // the new ones arrive (a feed switch, a reload). Later pages (More) append to it. Only the
  // latest load renders, so a quick run of feed switches ends on the last feed.
  let loads = 0;
  async function loadPage(next) {
    const load = ++loads;
    const replacing = next === 1 && stories.length > 0;
    if (replacing) list.classList.add('stale');
    else if (next > 1) moreLabel.textContent = 'Loading\u2026';   // in place of More, where it was picked
    else hn.status('Loading\u2026');
    try {
      const res = await fetch(`${cfg.root}api/stories?feed=${cfg.feed}&page=${next}`);
      if (!res.ok) throw new Error((await res.text()) || res.statusText);
      const data = await res.json();
      if (load !== loads) return;
      // A selection on More passes to the first story it brought in, which takes its place.
      const onMore = list.selectedItem === MORE;
      if (next === 1) {
        stories = [];
        list.value = [];   // a new feed starts with nothing selected
        scrollTo(0, 0);
      }
      page = next;
      stories.push(...data.stories);
      bubbles.clear();
      list.value = data.more ? [...stories, MORE] : stories;
      if (onMore) list.select(stories.length - data.stories.length, { scroll: false });
      rescale();
      loadActivity(data.stories);
      hn.status(stories.length ? '' : 'No stories.');
    } catch (e) {
      if (load !== loads) return;
      if (moreLabel) moreLabel.textContent = 'More';
      hn.status(`Couldn\u2019t load stories: ${e.message}`);
    } finally {
      if (load === loads) list.classList.remove('stale');
    }
  }

  const reload = () => loadPage(1);

  // The current feed's button reloads it, so it says so.
  function markFeed(feed) {
    for (const button of nav.children) {
      const active = button.dataset.feed === feed;
      button.classList.toggle('active', active);
      button.title = active ? 'Reload (R)' : '';
    }
  }
  markFeed(cfg.feed);

  // A row is one control, like a list in a native app: no links inside it, so the whole row
  // takes the click and the pointer, and nothing in it can be dragged or selected on its own.
  // Its bubble shows the story's comment count: sized by how busy the story is (`rescale`),
  // colored by how recently anyone commented (`paint`).
  list.itemKey = s => (s === MORE ? 'more' : s.id);
  list.renderItem = s => {
    if (s === MORE) {
      moreLabel = el('div', { class: 'more-row' }, 'More');
      return moreLabel;
    }
    const meta = [hn.plural(s.score, 'point'), `by ${s.by}`, hn.timeAgo(s.time)].join(' \u00b7 ');
    const bubble = el('span', { class: 'bubble', title: hn.plural(s.comments, 'comment') }, hn.compact(s.comments));
    bubbles.set(s.id, bubble);
    paint(s.id);   // a row built again (another page loaded, a reload) keeps its color
    return el('div', { class: 'story' },
      bubble,
      el('div', { class: 'body' },
        el('div', { class: 'headline' },
          el('span', { class: 'title' }, s.title),
          s.url && el('span', { class: 'domain' }, hn.domain(s.url))),
        el('div', { class: 'meta' }, meta)));
  };

  // Map each story's comment count onto 0…1 against the busiest story in the list, which sizes
  // its bubble (--busy in hn.css), so the biggest discussions stand out. On a square-root
  // scale: counts are skewed, so a linear one would leave most bubbles near the minimum, while
  // a log scale lifts a story with a comment or two nearly to the middle. Run whenever the list
  // changes, as its busiest may.
  function rescale() {
    const top = Math.max(0, ...stories.map(s => s.comments));
    for (const s of stories) {
      const busy = top ? Math.sqrt(s.comments / top) : 0;
      bubbles.get(s.id)?.style.setProperty('--busy', busy.toFixed(3));
    }
  }

  // When each story last saw activity (unix seconds): its newest comment, or its posting for a
  // story with none, so a story just posted starts hot. Kept across reloads, so a reloaded
  // row takes its color at once while its fresh time loads.
  const lastActive = new Map();

  // Fetch each story's last comment, one request apiece so each bubble colors as its answer
  // arrives; until then it stays neutral rather than showing a temperature it may not have.
  function loadActivity(batch) {
    for (const s of batch) {
      fetch(`${cfg.root}api/last-comment?id=${s.id}`)
        .then(res => res.ok ? res.json() : Promise.reject(new Error(res.statusText)))
        .then(({ last }) => {
          lastActive.set(s.id, last || s.time);
          paint(s.id);
        })
        .catch(() => {});   // leaves the bubble neutral
    }
  }

  // Fade a story's bubble by how long it's been quiet (hn.coolness).
  function paint(id) {
    const bubble = bubbles.get(id);
    const last = lastActive.get(id);
    if (!bubble || last == null) return;
    bubble.style.setProperty('--cool', hn.coolness(last).toFixed(3));
    bubble.classList.add('known');
    const s = stories.find(story => story.id === id);
    bubble.title = s && s.comments
      ? `${hn.plural(s.comments, 'comment')} · latest ${hn.timeAgo(last)}`
      : 'No comments yet';
  }

  // Stories cool as time passes, so the colors are brought up to date every minute.
  setInterval(() => { for (const id of lastActive.keys()) paint(id); }, 60000);

  list.addEventListener('open', e => {
    const s = e.detail.item;
    if (s === MORE) {
      loadPage(page + 1);
      return;
    }
    list.current = s.id;
    // The discussion first: the article is placed relative to it.
    hn.openDiscussion(s.id);
    if (s.url) hn.openArticle(s.url);
  });

  nav.addEventListener('click', async e => {
    const button = e.target.closest('.feed');
    if (!button) return;
    if (button.dataset.feed === cfg.feed) {
      reload();
      return;
    }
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

  // The list moves and opens with its own keys (ds-nav-list); r reloads.
  addEventListener('keydown', e => {
    if (e.defaultPrevented || e.metaKey || e.ctrlKey || e.altKey || e.key !== 'r') return;
    reload();
    e.preventDefault();
  });

  loadPage(1);
})();
