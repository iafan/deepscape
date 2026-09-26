// Circular 24-hour time control: a ring with a draggable thumb, midnight at the
// top and running clockwise (noon at the bottom). It only displays a time and
// reports the user's picks; the runtime decides which time is shown.
//
// Expects an <svg viewBox="0 0 48 48"> holding a `.thumb` circle and a
// `.focus-ring` circle that travels with it (shown by CSS while the dial has
// focus, so the ring marks the part arrow keys move). Dragging
// anywhere on it jumps the thumb to that angle; arrow keys step 15 minutes
// (an hour with Shift, a single minute with Alt for fine nudges).
// `onInput(minutes, stepped)` reports each pick; `stepped` marks a key step
// rather than a drag, so the runtime can ease into it.
(() => {
  const WP = window.Wallpaper;
  // Matches the `.track` circle in the page markup; leaves room for the thumb
  // inside the 48-unit box.
  const CENTER = 24, RADIUS = 17;

  WP.timeDial = (svg, onInput) => {
    const markers = [svg.querySelector('.focus-ring'), svg.querySelector('.thumb')];
    let value = 0;

    function set(minutes, label) {
      value = ((Math.round(minutes) % 1440) + 1440) % 1440;
      const a = (value / 1440) * 2 * Math.PI;
      const cx = (CENTER + RADIUS * Math.sin(a)).toFixed(2), cy = (CENTER - RADIUS * Math.cos(a)).toFixed(2);
      markers.forEach(m => { m.setAttribute('cx', cx); m.setAttribute('cy', cy); });
      svg.setAttribute('aria-valuenow', value);
      svg.setAttribute('aria-valuetext', label);
    }

    // Angle from the dial's center, 0 at the top growing clockwise, as minutes.
    function minutesAt(e) {
      const r = svg.getBoundingClientRect();
      const a = Math.atan2(e.clientX - (r.left + r.width / 2), -(e.clientY - (r.top + r.height / 2)));
      return Math.round(((a / (2 * Math.PI)) * 1440 + 1440) % 1440);
    }

    // A drag follows pointer events, captured so it keeps tracking outside
    // the dial. WebKit sometimes drops the pointerdown of the first click
    // after a native popup (the scene picker's menu) closes, delivering only
    // the mouse events, so a mousedown that no pointerdown preceded starts
    // the drag too, followed through mouse events on the window. Handled
    // pointerdowns are default-prevented, which suppresses their mousedown.
    let mouseDrag = false;
    const press = e => {
      e.preventDefault();
      svg.focus();
      onInput(minutesAt(e));
    };
    svg.addEventListener('pointerdown', e => {
      svg.setPointerCapture(e.pointerId);
      press(e);
    });
    svg.addEventListener('pointermove', e => {
      if (svg.hasPointerCapture(e.pointerId)) onInput(minutesAt(e));
    });
    svg.addEventListener('mousedown', e => {
      if (e.button !== 0) return;
      mouseDrag = true;
      press(e);
    });
    addEventListener('mousemove', e => {
      if (mouseDrag) onInput(minutesAt(e));
    });
    addEventListener('mouseup', () => { mouseDrag = false; });
    svg.addEventListener('keydown', e => {
      const step = e.altKey ? 1 : e.shiftKey ? 60 : 15;
      const delta = { ArrowRight: step, ArrowUp: step, ArrowLeft: -step, ArrowDown: -step }[e.key];
      if (!delta) return;
      e.preventDefault();
      onInput((value + delta + 1440) % 1440, true);
    });

    return { set };
  };
})();
