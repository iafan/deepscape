// Renders one session's calendar: the current month, with today highlighted.
// Month and weekday names follow the browser's locale.
//
// The session state arrives embedded in the page (`window.CALENDAR.state`),
// then as `{ type: 'state', state, query }` messages Deepscape posts to this
// window whenever the tab's settings change. The page writes `query` into its
// own URL, so a reload keeps the new settings.
(() => {
  // Running as a toolbar wallpaper (Deepscape's `wallpaperMode`), the calendar fills the
  // padded page and sits at its bottom instead of its center (see calendar.css).
  const wallpaperMode = !!(window.deepscape && window.deepscape.wallpaperMode);
  if (wallpaperMode) document.documentElement.classList.add('wallpaper');

  let state = window.CALENDAR.state;
  const grid = document.getElementById('grid');
  const monthEl = document.getElementById('month'), yearEl = document.getElementById('year');

  // Today at local midnight, so it compares equal to the grid's day cells.
  function today() {
    const d = new Date();
    return new Date(d.getFullYear(), d.getMonth(), d.getDate());
  }

  let shown = '';
  function render() {
    const day = today();
    const key = `${day.toDateString()}|${state.weekStart}`;
    if (key === shown) return;
    shown = key;

    const locale = navigator.language;
    monthEl.textContent = day.toLocaleDateString(locale, { month: 'long' });
    yearEl.textContent = day.getFullYear();

    // Columns run from the week's first day; 0 = Sunday, as Date.getDay counts.
    const first = state.weekStart === 'sunday' ? 0 : 1;
    const cells = [];
    for (let i = 0; i < 7; i++) {
      // 2023-01-01 was a Sunday, so its (first + i)th day names column i.
      const name = new Date(2023, 0, 1 + first + i).toLocaleDateString(locale, { weekday: 'short' });
      cells.push(cell('weekday', name, 'columnheader'));
    }
    // Whole weeks covering the month: from the week-start day on or before the
    // 1st, as many days as fill out the last week.
    const monthStart = new Date(day.getFullYear(), day.getMonth(), 1);
    const lead = (monthStart.getDay() - first + 7) % 7;
    const daysInMonth = new Date(day.getFullYear(), day.getMonth() + 1, 0).getDate();
    const total = Math.ceil((lead + daysInMonth) / 7) * 7;
    for (let i = 0; i < total; i++) {
      const d = new Date(day.getFullYear(), day.getMonth(), 1 - lead + i);
      const isToday = d.getTime() === day.getTime();
      const classes = ['day'];
      if (d.getMonth() !== day.getMonth()) classes.push('outside');
      if (d.getDay() === 0 || d.getDay() === 6) classes.push('weekend');
      if (isToday) classes.push('today');
      const c = cell(classes.join(' '), d.getDate(), 'gridcell');
      if (isToday) c.setAttribute('aria-current', 'date');
      cells.push(c);
    }
    grid.replaceChildren(...cells);
    // A month takes five or six rows, which changes the calendar's shape.
    if (wallpaperMode) fit();
  }

  // As a wallpaper, scales the calendar to fill the padded page in its tighter direction —
  // the strip may be any shape — by measuring it at a known font size. A page with no room
  // (zero size while its view moves between windows) keeps the last size.
  const calendarEl = document.querySelector('.calendar');
  function fit() {
    const body = document.body, style = getComputedStyle(body);
    const width = body.clientWidth - parseFloat(style.paddingLeft) - parseFloat(style.paddingRight);
    const height = body.clientHeight - parseFloat(style.paddingTop) - parseFloat(style.paddingBottom);
    if (!(width > 0 && height > 0)) return;
    calendarEl.style.fontSize = '100px';
    const size = calendarEl.getBoundingClientRect();
    calendarEl.style.fontSize = `${100 * Math.min(width / size.width, height / size.height)}px`;
  }
  if (wallpaperMode) addEventListener('resize', fit);

  function cell(className, text, role) {
    const el = document.createElement('div');
    el.className = className;
    el.textContent = text;
    el.setAttribute('role', role);
    return el;
  }

  addEventListener('message', e => {
    // Deepscape posts into this window itself; ignore anything else.
    if (e.source !== window || !e.data || e.data.type !== 'state') return;
    state = e.data.state;
    history.replaceState(history.state, '', '?' + e.data.query);
    render();
  });

  render();
  // Re-check each minute to move on at midnight, which also catches a Mac waking
  // from sleep on a later day (a single midnight timer would fire late).
  setInterval(render, 60000);
})();
