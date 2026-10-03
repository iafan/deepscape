// The radio's page: a carousel of station cards, and the playback behind them.
//
// A YouTube station plays in a browser pane this page owns (`deepscape.surfaces`,
// key `player`): hidden, it keeps playing, and the menu (a click on the centered card,
// or Return) shows it in a window of its own. The content script there
// (surfaces/youtube.js) reports whether it's playing. A direct audio stream plays in
// this page's own <audio>. One station plays at a time.
//
// The pane outlives a reload of this page, which finds it again by key and
// picks the playing station back up. Stations arrive embedded in the page
// with the stream volume (`window.RADIO`), then as `{ type: 'settings', stations,
// streamVolume, query }` messages when Settings saves (settings.js); the page writes
// `query`, its tab's args, into its own URL so a reload keeps them, and carries on
// playing.
(() => {
  const PANE = 'player';

  const track = document.getElementById('track');
  const carousel = document.getElementById('carousel');
  const statusLine = document.getElementById('status');
  const menu = document.getElementById('menu');
  const audio = new Audio();

  let stations = window.RADIO.stations || [];
  // YouTube metadata by station URL (see meta.go).
  const meta = new Map();
  // Station URLs whose last lookup failed; their cards take their hue until a retry answers.
  const metaFailed = new Set();
  // The centered card, fractional while a drag or scroll is between cards.
  let position = 0;
  // The station playing: its URL and kind, and 'loading', 'playing' or 'paused'.
  let current = null;
  // The owned pane, once opened or found again.
  let pane = null;

  // MARK: Station identity

  // What makes two URLs the same station: a YouTube page's video and playlist,
  // since the pane's URL gains parameters as YouTube loads it.
  function stationKey(url) {
    try {
      const u = new URL(url);
      if (/(^|\.)youtube\.com$/i.test(u.hostname)) {
        return `yt:${u.searchParams.get('v') || ''}:${u.searchParams.get('list') || ''}`;
      }
      return u.href;
    } catch {
      return url;
    }
  }

  const indexOf = (url) => stations.findIndex((s) => stationKey(s.url) === stationKey(url));
  const playingIndex = () => (current ? indexOf(current.url) : -1);

  // MARK: Rendering

  function cardSize() {
    const style = getComputedStyle(document.documentElement);
    return parseFloat(style.getPropertyValue('--card-width')) + parseFloat(style.getPropertyValue('--card-gap'));
  }

  // "Channel / Title" names split into the card's two lines, until YouTube's
  // own title and channel arrive.
  function labels(station) {
    const m = meta.get(station.url);
    if (m && m.title) return { author: m.author || '', title: m.title };
    const slash = station.name.indexOf(' / ');
    if (slash < 0) return { author: '', title: station.name };
    return { author: station.name.slice(0, slash), title: station.name.slice(slash + 3) };
  }

  // The radio icon in the middle of a direct stream's card, which has no picture to show.
  // Source: https://lucide.dev/icons/radio
  const radioIcon = '<svg class="icon" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">'
    + '<path d="M16.247 7.761a6 6 0 0 1 0 8.478"/><path d="M19.075 4.933a10 10 0 0 1 0 14.134"/>'
    + '<path d="M4.925 19.067a10 10 0 0 1 0-14.134"/><path d="M7.753 16.239a6 6 0 0 1 0-8.478"/>'
    + '<circle cx="12" cy="12" r="2"/></svg>';

  // A stable hue per card, for a station with no picture to show.
  function hue(text) {
    let hash = 0;
    for (let i = 0; i < text.length; i++) {
      hash = (hash + text.charCodeAt(i)) >>> 0;
      hash = (hash + (hash << 10)) >>> 0;
      hash = (hash ^ (hash >>> 6)) >>> 0;
    }
    hash = (hash + (hash << 3)) >>> 0;
    hash = (hash ^ (hash >>> 11)) >>> 0;
    hash = (hash + (hash << 15)) >>> 0;
    return hash % 360;
  }

  function render() {
    const playing = playingIndex();
    track.replaceChildren(...stations.map((station, i) => {
      const { author, title } = labels(station);
      const card = document.createElement('div');
      card.className = 'card';
      card.dataset.index = i;
      card.style.setProperty('--card-hue', hue(author + title));
      if (station.kind !== 'youtube') card.innerHTML = radioIcon;
      // A YouTube station's card stays clear while its picture is on the way: until its
      // lookup answers without one, or the image fails to load.
      const m = meta.get(station.url);
      const thumbnail = m?.thumbnail;
      const pending = !m && !metaFailed.has(station.url);
      card.classList.toggle('awaiting-picture', station.kind === 'youtube' && (pending || !!thumbnail));
      if (thumbnail) {
        const img = document.createElement('img');
        img.src = thumbnail;
        img.alt = '';
        img.onerror = () => {
          img.remove();
          card.classList.remove('awaiting-picture');
        };
        card.append(img);
      }
      const caption = document.createElement('div');
      caption.className = 'caption';
      const text = document.createElement('div');
      text.className = 'text';
      text.innerHTML = '<div class="author"></div><div class="title"></div>';
      text.firstChild.textContent = author;
      text.lastChild.textContent = title;
      const indicator = document.createElement('div');
      indicator.className = 'indicator';
      if (i === playing) {
        indicator.classList.add(current.state);
        if (current.state !== 'loading') indicator.innerHTML = '<span class="bar"></span>'.repeat(3);
      }
      caption.append(text, indicator);
      card.append(caption);
      return card;
    }));
    place(false);
  }

  // Slides the track so `position` is centered.
  function place(animated) {
    track.classList.toggle('animated', animated);
    track.style.transform = `translateX(${-position * cardSize()}px)`;
  }

  function focusCard(index) {
    position = Math.max(0, Math.min(stations.length - 1, index));
    place(true);
  }

  const focusedIndex = () => Math.round(position);

  let statusTimer;
  function showStatus(message) {
    statusLine.textContent = message;
    statusLine.classList.add('visible');
    clearTimeout(statusTimer);
    statusTimer = setTimeout(() => statusLine.classList.remove('visible'), 5000);
  }

  // MARK: Playback

  function setState(state) {
    if (!current || current.state === state) return;
    current.state = state;
    render();
  }

  async function toggle(index) {
    const station = stations[index];
    if (!station) return;
    if (playingIndex() === index) {
      stop();
    } else {
      await play(station);
    }
  }

  async function play(station) {
    current = { url: station.url, kind: station.kind, state: 'loading' };
    render();
    if (station.kind === 'stream') {
      closePane();
      audio.src = station.url;
      audio.play().catch((e) => fail(station, e));
      return;
    }
    stopAudio();
    try {
      if (pane) {
        await pane.navigate(station.url);
      } else {
        watch(await deepscape.surfaces.open({ key: PANE, url: station.url }));
      }
    } catch (e) {
      fail(station, e);
    }
  }

  // The station didn't start; unless another took its place meanwhile, nothing plays.
  function fail(station, error) {
    if (current && current.url !== station.url) return;
    showStatus(String(error && error.message || error));
    stop();
  }

  function stop() {
    current = null;
    stopAudio();
    closePane();
    render();
  }

  function stopAudio() {
    audio.pause();
    audio.removeAttribute('src');
    audio.load();
  }

  // Closing rather than pausing: a closed pane stops for sure and frees its page.
  function closePane() {
    if (!pane) return;
    pane.close().catch(() => {});
    pane = null;
  }

  audio.addEventListener('playing', () => current?.kind === 'stream' && setState('playing'));
  audio.addEventListener('waiting', () => current?.kind === 'stream' && setState('loading'));
  audio.addEventListener('pause', () => current?.kind === 'stream' && audio.src && setState('paused'));
  audio.addEventListener('error', () => {
    if (current?.kind === 'stream' && audio.src) fail(current, 'The stream can\u2019t be played');
  });

  function watch(handle) {
    pane = handle;
    handle.on('message', (m) => {
      if (handle !== pane || m.type !== 'state' || current?.kind !== 'youtube') return;
      setState(m.state);
    });
    handle.on('load', () => handle === pane && setState('loading'));
    handle.on('closed', () => {
      if (handle !== pane) return;
      pane = null;
      if (current?.kind === 'youtube') stop();
    });
  }

  // A reload finds the pane a previous load of this page opened, and the
  // station it plays.
  async function reclaim() {
    const handle = await deepscape.surfaces.get(PANE);
    if (!handle) return;
    watch(handle);
    const index = handle.url ? indexOf(handle.url) : -1;
    current = { url: index >= 0 ? stations[index].url : handle.url, kind: 'youtube', state: 'loading' };
    if (index >= 0) position = index;
    try {
      current.state = (await handle.call('state')).state;
    } catch {
      // The pane's page is between loads; its content script reports when it plays.
    }
    render();
  }

  // MARK: Metadata

  function loadMeta() {
    for (const station of stations) {
      if (station.kind !== 'youtube' || meta.has(station.url)) continue;
      fetch(`../meta?url=${encodeURIComponent(station.url)}`)
        .then((r) => (r.ok ? r.json() : null))
        .catch(() => null)
        .then((m) => {
          if (m) {
            meta.set(station.url, m);
            metaFailed.delete(station.url);
          } else {
            metaFailed.add(station.url);
          }
          render();
        });
    }
  }

  // MARK: Input

  // Scroll and drag move the track freely; it settles on the nearest card.
  let settleTimer;
  function scrollBy(cards) {
    position = Math.max(0, Math.min(stations.length - 1, position + cards));
    place(false);
    clearTimeout(settleTimer);
    settleTimer = setTimeout(() => focusCard(focusedIndex()), 150);
  }

  carousel.addEventListener('wheel', (e) => {
    e.preventDefault();
    const delta = Math.abs(e.deltaX) > Math.abs(e.deltaY) ? e.deltaX : e.deltaY;
    scrollBy(delta / cardSize());
  }, { passive: false });

  // A press that moves more than a few pixels is a drag, not a click on a card.
  let drag = null;
  carousel.addEventListener('pointerdown', (e) => {
    if (e.button !== 0) return;
    drag = { x: e.clientX, start: position, moved: false };
    carousel.setPointerCapture(e.pointerId);
  });
  carousel.addEventListener('pointermove', (e) => {
    if (!drag) return;
    const dx = e.clientX - drag.x;
    if (Math.abs(dx) > 3) drag.moved = true;
    if (!drag.moved) return;
    position = Math.max(0, Math.min(stations.length - 1, drag.start - dx / cardSize()));
    place(false);
  });
  carousel.addEventListener('pointerup', (e) => {
    if (!drag) return;
    const { moved } = drag;
    drag = null;
    if (moved) {
      focusCard(focusedIndex());
      return;
    }
    // A click on the centered card opens the menu; on another card it centers that one.
    const card = document.elementFromPoint(e.clientX, e.clientY)?.closest('.card');
    if (!card) return;
    const index = Number(card.dataset.index);
    if (index === focusedIndex()) openMenu();
    else focusCard(index);
  });
  carousel.addEventListener('pointercancel', () => {
    drag = null;
    focusCard(focusedIndex());
  });

  // ← → move between cards, Space plays or stops the centered one, Return opens the menu,
  // and Esc goes back to the playing station, then stops it.
  addEventListener('keydown', (e) => {
    if (e.metaKey || e.ctrlKey || e.altKey) return;
    if (menuOpen()) {
      menuKey(e);
      e.preventDefault();
      return;
    }
    switch (e.key) {
      case 'ArrowLeft': focusCard(focusedIndex() - 1); break;
      case 'ArrowRight': focusCard(focusedIndex() + 1); break;
      case ' ': toggle(focusedIndex()); break;
      case 'Enter': openMenu(); break;
      case 'Escape': {
        const playing = playingIndex();
        if (playing >= 0 && playing !== focusedIndex()) focusCard(playing);
        else if (current) stop();
        break;
      }
      default: return;
    }
    e.preventDefault();
  });

  // Leaving the window brings the playing station back to the center.
  addEventListener('blur', () => {
    const playing = playingIndex();
    if (playing >= 0) focusCard(playing);
  });

  // MARK: Menu

  // The menu dims the whole window and shows its items at the center. A click on the
  // centered card or Return opens it; ↑ ↓ move between the items that apply, Return runs
  // one, and Esc or a click outside closes it. The item under the pointer is the selection,
  // and leaving it clears the selection, as in a macOS menu; a clicked item shows selected
  // for a moment before it runs.
  const menuItems = document.getElementById('menu-items');
  // The open menu's items, each `{ label, enabled, action }`, and the selected one's index.
  let entries = [];
  let selected = -1;

  const menuOpen = () => !menu.hidden;

  function openMenu() {
    const shown = !!pane?.shown;
    entries = [
      // Stops the centered station when it's the one playing; otherwise plays it.
      playingIndex() === focusedIndex() && current
        ? { label: 'Stop', enabled: true, action: stop }
        : { label: 'Play', enabled: stations.length > 0, action: () => toggle(focusedIndex()) },
      {
        label: shown ? 'Hide Web Page' : 'Show Web Page',
        enabled: !!pane,
        action: () => (shown ? pane.hide() : pane.show({ window: true, focus: true }))
          .catch((err) => showStatus(err.message)),
      },
      { label: 'Settings\u2026', enabled: true, action: openSettings },
    ];
    selected = entries.findIndex((entry) => entry.enabled);
    menuItems.replaceChildren(...entries.map((entry, i) => {
      const button = document.createElement('button');
      button.textContent = entry.label;
      button.disabled = !entry.enabled;
      button.addEventListener('click', () => clickEntry(i));
      button.addEventListener('pointerenter', () => {
        if (entry.enabled && !clickTimer) select(i);
      });
      button.addEventListener('pointerleave', () => {
        if (selected === i && !clickTimer) select(-1);
      });
      return button;
    }));
    select(selected);
    menu.hidden = false;
  }

  // The Settings window: this app in its settings view, in a window of its own. The name
  // finds the window again if it's still open.
  function openSettings() {
    window.open('deepscape://app/radio/?view=settings', 'radio-settings', 'x-deepscape-window,x-deepscape-focus');
  }

  function closeMenu() {
    menu.hidden = true;
  }

  function select(index) {
    selected = index;
    [...menuItems.children].forEach((button, i) => button.classList.toggle('selected', i === index));
  }

  // Moves the selection `step` items (1 down, -1 up) to the next one that applies, wrapping.
  // With none selected (the pointer left the items), ↓ starts at the top and ↑ at the bottom.
  function moveSelection(step) {
    const count = entries.length;
    const from = selected >= 0 ? selected : step > 0 ? -1 : count;
    for (let k = 1; k <= count; k++) {
      const index = (((from + step * k) % count) + count) % count;
      if (entries[index].enabled) return select(index);
    }
  }

  // How long a clicked item shows selected before the menu closes and it runs.
  const CLICK_FLASH_MS = 120;
  let clickTimer;

  function clickEntry(index) {
    if (!entries[index]?.enabled || clickTimer) return;
    select(index);
    clickTimer = setTimeout(() => {
      clickTimer = undefined;
      runEntry(index);
    }, CLICK_FLASH_MS);
  }

  function runEntry(index) {
    const entry = entries[index];
    if (!entry || !entry.enabled) return;
    closeMenu();
    entry.action();
  }

  // While the menu is open, it takes every key.
  function menuKey(e) {
    switch (e.key) {
      case 'ArrowDown': moveSelection(1); break;
      case 'ArrowUp': moveSelection(-1); break;
      case 'Enter': runEntry(selected); break;
      case 'Escape': closeMenu(); break;
    }
  }

  // A right-click does nothing: the menu opens on a click, and the page's context menu (Back,
  // Reload, Inspect) has nothing for a radio.
  addEventListener('contextmenu', (e) => e.preventDefault());

  // A press on the dimmed backdrop, outside the items, closes the menu.
  menu.addEventListener('pointerdown', (e) => {
    if (e.target === menu) closeMenu();
  });

  // MARK: Settings

  addEventListener('message', (e) => {
    // Deepscape posts into this window itself; ignore anything else.
    if (e.source !== window || !e.data || e.data.type !== 'settings') return;
    history.replaceState(history.state, '', '?' + e.data.query);
    setStreamVolume(e.data.streamVolume);
    stations = e.data.stations || [];
    position = Math.min(position, Math.max(0, stations.length - 1));
    render();
    loadMeta();
  });

  addEventListener('resize', () => place(false));

  // A direct stream plays at the volume Settings sets, 0–100; a change reaches a stream
  // already playing.
  function setStreamVolume(volume) {
    if (typeof volume === 'number') audio.volume = Math.min(Math.max(volume, 0), 100) / 100;
  }

  setStreamVolume(window.RADIO.streamVolume);
  render();
  loadMeta();
  reclaim().catch(() => {});
})();
