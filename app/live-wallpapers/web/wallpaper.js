// Shows one session's wallpaper: loads the pack's page in an iframe and drives
// it through the pack API (`LiveWallpaper`: activate, setTime, setAuto,
// getState). The page is served from the same origin as the pack, so it calls
// the API directly.
//
// The session state arrives embedded in the page (`window.WALLPAPER.state`),
// then as tab messages Deepscape posts to this window: `{ type: 'state', state,
// query }` when the tab's settings change, and `{ type: 'packs', state, changed }`
// when the installed packs change. A settings change leaves the page's URL to
// the page, which writes `query` into it so a reload keeps the new settings.
(() => {
  const { root, tab } = window.WALLPAPER;
  let state = window.WALLPAPER.state;
  const frame = document.getElementById('pack');
  const errorEl = document.getElementById('error');

  const toMinutes = hhmm => { const [h, m] = hhmm.split(':').map(Number); return h * 60 + m; };
  const toHHMM = minutes => {
    const pad = n => String(Math.floor(n)).padStart(2, '0');
    return `${pad(minutes / 60)}:${pad(minutes % 60)}`;
  };

  // What the iframe was loaded with — `{ pack, wallpaper, time }`, the session
  // state itself unless the preview controls picked another pack — and whether
  // that page has finished loading. Until it has, `contentWindow` may still be
  // the previous pack's page, so its API isn't used.
  let shown = null, ready = false;
  const api = () => {
    if (!ready) return null;
    try { return frame.contentWindow && frame.contentWindow.LiveWallpaper; } catch { return null; }
  };

  // Loads a pack page already showing `target`: the pack reads ?scene= and
  // ?time= on load, so its first frame is the right one rather than its default.
  function load(target) {
    shown = target;
    ready = false;
    errorEl.hidden = !target.error;
    errorEl.textContent = target.error || '';
    if (target.error) { frame.removeAttribute('src'); frame.hidden = true; return; }
    frame.hidden = false;
    const q = new URLSearchParams({ scene: target.wallpaper });
    if (target.time) q.set('time', target.time);
    frame.src = `${root}pack/${encodeURIComponent(target.pack)}/?${q}`;
  }

  // Shows the session state: re-applied to the loaded pack page, easing a time
  // change so the light drifts to it, or loaded afresh when the page shows
  // another pack or hasn't finished loading.
  function apply() {
    const lw = api();
    if (!lw || shown.pack !== state.pack) { load(state); return; }
    shown = state;
    lw.activate(state.wallpaper);
    if (state.time) lw.setTime(toMinutes(state.time), { ease: true });
    else if (!lw.getState().auto) lw.setAuto();
  }

  // Loads pack `id` keeping what's shown: the time (or following the clock),
  // and the wallpaper when that pack has one of the same id, else its first.
  function showPack(id) {
    const cur = current();
    const wallpapers = (state.packs.find(p => p.id === id) || { wallpapers: [] }).wallpapers;
    const wallpaper = wallpapers.some(w => w.id === cur.id) ? cur.id : (wallpapers[0] || { id: '' }).id;
    load({ pack: id, wallpaper, time: cur.auto ? null : toHHMM(cur.minutes) });
  }

  // A pack rescan leaves what's shown alone: only a change to the shown pack's
  // own files reloads it, keeping its settings. The saved settings come back
  // only when the shown pack is gone (or nothing could be shown before).
  function packsChanged(changed) {
    if (state.error || shown.error || !state.packs.some(p => p.id === shown.pack)) load(state);
    else if (changed.includes(shown.pack)) showPack(shown.pack);
  }

  frame.addEventListener('load', () => { ready = true; controls.sync(); });

  addEventListener('message', e => {
    // Deepscape posts into this window itself; ignore anything the pack page
    // (or anything else) sends.
    if (e.source !== window || !e.data) return;
    const { type, changed } = e.data;
    if (type !== 'state' && type !== 'packs') return;
    const wasError = state.error;
    state = e.data.state;
    if (type === 'state' && e.data.query != null) history.replaceState(history.state, '', '?' + e.data.query);
    if (type === 'packs') packsChanged(changed || []);
    else if (wasError || state.error) load(state);
    else apply();
    controls.sync();
  });

  // What the wallpaper is showing, as { pack, id, minutes, auto }.
  const settingsOf = t => ({ pack: t.pack, id: t.wallpaper, minutes: t.time ? toMinutes(t.time) : 0, auto: !t.time });
  function current() {
    const lw = api();
    return lw ? { ...lw.getState(), pack: shown.pack } : settingsOf(shown);
  }

  // Preview controls (preview.html); they drive the pack through this host
  // rather than the API directly. What they show is unsaved until Save; the
  // session state (`state`) is what's saved. Running as a toolbar wallpaper
  // (Deepscape's `wallpaperMode`), the page is only a fill: the controls are
  // left out, since mouse moves still reach it and would wake them.
  const wallpaperMode = !!(window.deepscape && window.deepscape.wallpaperMode);
  if (wallpaperMode) document.getElementById('preview').remove();
  const controls = wallpaperMode ? { sync() {} } : window.previewControls({
    current,
    saved: () => settingsOf(state),
    packs: () => state.packs,
    setTime: (minutes, opts) => { const lw = api(); if (lw) lw.setTime(minutes, opts); },
    setAuto: () => { const lw = api(); if (lw) lw.setAuto(); },
    activate: id => { const lw = api(); if (lw) lw.activate(id); },
    activatePack: showPack,
    // Mouse moves anywhere on the page, including over the wallpaper, whose
    // frame gets its own listener each time a pack page loads.
    onMouseMove(fn) {
      addEventListener('mousemove', fn, true);
      frame.addEventListener('load', () => {
        try { frame.contentWindow.addEventListener('mousemove', fn, true); } catch {}
      });
    },
    reset: apply,
    // Deepscape confirms by sending the saved args back as a `state` message,
    // which is what makes the controls read as saved.
    save() {
      const s = current();
      const args = { pack: s.pack, wallpaper: s.id, auto: String(s.auto) };
      if (!s.auto) args.time = toHHMM(s.minutes);
      fetch(`${root}${tab}/save`, { method: 'POST', body: JSON.stringify(args) });
    },
  });

  load(state);
  controls.sync();
})();
