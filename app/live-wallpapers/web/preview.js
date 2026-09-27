// Preview controls (preview.html): pack and wallpaper pickers, a time dial and
// an Auto toggle over the wallpaper. They know nothing of the pack API; the page hands
// them a `host`:
//
//   current()          → { pack, id, minutes, auto } the wallpaper is showing
//   saved()            → the same shape, for the tab's saved settings
//   packs()            → [{ id, name, wallpapers: [{ id, title }] }] to pick from
//   setTime(minutes, { ease }), setAuto(), activate(id), activatePack(id)
//   onMouseMove(fn)    → calls `fn` on every mouse move over the page
//   reset()            → show the saved settings again
//   save()             → save what's shown as the tab's settings
//
// The controls stay out of the way of the wallpaper: hidden at first, shown by
// a mouse move, and hidden again after IDLE_MS without one — unless the pointer
// rests on them. Reset and Save are enabled while what's shown differs from
// what's saved.
// Returns `{ sync }`, which the page calls whenever what's shown may have
// changed; the controls also re-sync after each pick.
(() => {
  const timeLabel = minutes => {
    const hr = Math.floor(minutes / 60) % 24, mn = Math.floor(minutes % 60);
    return `${(hr % 12) || 12}:${String(mn).padStart(2, '0')} ${hr < 12 ? 'AM' : 'PM'}`;
  };

  // Whether two { pack, id, minutes, auto } differ as settings: the minutes of
  // a clock-following one are just the current time.
  const differs = (a, b) => a.pack !== b.pack || a.id !== b.id || a.auto !== b.auto
    || (!a.auto && Math.floor(a.minutes) !== Math.floor(b.minutes));

  // Fills a <select> with `[value, label]` choices, rebuilt only when they
  // change so an open menu isn't replaced under the pointer by each sync.
  const fill = (select, choices, value) => {
    const key = JSON.stringify(choices);
    if (select.dataset.choices !== key) {
      select.dataset.choices = key;
      select.replaceChildren(...choices.map(([v, label]) => new Option(label, v)));
    }
    select.value = value;
  };

  const IDLE_MS = 5000;

  window.previewControls = host => {
    const autoBtn = document.getElementById('auto'), timeEl = document.getElementById('time');
    const packPicker = document.getElementById('pack-picker');
    const picker = document.getElementById('wallpaper-picker');
    const resetBtn = document.getElementById('reset'), saveBtn = document.getElementById('save');

    const panel = document.getElementById('preview');
    let idleTimer = 0;
    const wake = () => {
      panel.classList.add('shown');
      clearTimeout(idleTimer);
      idleTimer = setTimeout(() => {
        if (!panel.matches(':hover')) panel.classList.remove('shown');
      }, IDLE_MS);
    };
    host.onMouseMove(wake);
    // A key press counts as activity too, so stepping the dial with arrow keys
    // doesn't hide it mid-use.
    addEventListener('keydown', wake, true);
    // Leaving the panel restarts the countdown a hover held off.
    panel.addEventListener('mouseleave', wake);

    const dial = window.timeDial(document.getElementById('dial'), (m, stepped) => {
      host.setTime(m, { ease: stepped });
      sync();
    });
    autoBtn.addEventListener('click', () => { host.setAuto(); sync(); });
    resetBtn.addEventListener('click', () => { host.reset(); sync(); });
    saveBtn.addEventListener('click', () => host.save());
    // Each picker hands focus back to the page, so arrow keys meant for the
    // dial don't flip choices and the picker doesn't sit highlighted after its
    // menu closes.
    packPicker.addEventListener('change', () => {
      packPicker.blur();
      host.activatePack(packPicker.value);
      sync();
    });
    picker.addEventListener('change', () => {
      picker.blur();
      host.activate(picker.value);
      sync();
    });

    function sync() {
      const s = host.current();
      const label = timeLabel(s.minutes);
      timeEl.textContent = label;
      dial.set(s.minutes, label);
      autoBtn.setAttribute('aria-pressed', String(s.auto));
      const packs = host.packs();
      const pack = packs.find(p => p.id === s.pack) || { wallpapers: [] };
      fill(packPicker, packs.map(p => [p.id, p.name]), s.pack);
      fill(picker, pack.wallpapers.map(w => [w.id, w.title]), s.id);
      const dirty = differs(s, host.saved());
      resetBtn.disabled = saveBtn.disabled = !dirty;
    }
    // The auto clock advances inside the pack page; follow it each minute.
    setInterval(sync, 15000);
    return { sync };
  };
})();
