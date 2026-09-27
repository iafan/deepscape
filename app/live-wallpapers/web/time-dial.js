// Circular 24-hour time control: a ring with a draggable thumb, midnight at the
// top and running clockwise (noon at the bottom). It only displays a time and
// reports the user's picks; the wallpaper page decides which time is shown.
//
// Expects an element holding a `.thumb`, laid out by preview.css, which places
// the thumb on the ring by its `--turn` (shown with a focus ring while the dial
// has focus, marking the part arrow keys move). Dragging anywhere on it jumps
// the thumb to that angle; arrow keys step 15 minutes (an hour with Shift, a
// single minute with Alt for fine nudges).
// `onInput(minutes, stepped)` reports each pick; `stepped` marks a key step
// rather than a drag, so the page can ease into it.
(() => {
  window.timeDial = (dial, onInput) => {
    const thumb = dial.querySelector('.thumb');
    let value = 0;

    function set(minutes, label) {
      value = ((Math.round(minutes) % 1440) + 1440) % 1440;
      thumb.style.setProperty('--turn', `${value / 1440}turn`);
      dial.setAttribute('aria-valuenow', value);
      dial.setAttribute('aria-valuetext', label);
    }

    // Angle from the dial's center, 0 at the top growing clockwise, as minutes.
    function minutesAt(e) {
      const r = dial.getBoundingClientRect();
      const a = Math.atan2(e.clientX - (r.left + r.width / 2), -(e.clientY - (r.top + r.height / 2)));
      return Math.round(((a / (2 * Math.PI)) * 1440 + 1440) % 1440);
    }

    // A drag follows pointer events, captured so it keeps tracking outside
    // the dial. WebKit sometimes drops the pointerdown of the first click
    // after a native popup (the wallpaper picker's menu) closes, delivering only
    // the mouse events, so a mousedown that no pointerdown preceded starts
    // the drag too, followed through mouse events on the window. Handled
    // pointerdowns are default-prevented, which suppresses their mousedown.
    let mouseDrag = false;
    const press = e => {
      e.preventDefault();
      dial.focus();
      onInput(minutesAt(e));
    };
    dial.addEventListener('pointerdown', e => {
      dial.setPointerCapture(e.pointerId);
      press(e);
    });
    dial.addEventListener('pointermove', e => {
      if (dial.hasPointerCapture(e.pointerId)) onInput(minutesAt(e));
    });
    dial.addEventListener('mousedown', e => {
      if (e.button !== 0) return;
      mouseDrag = true;
      press(e);
    });
    addEventListener('mousemove', e => {
      if (mouseDrag) onInput(minutesAt(e));
    });
    addEventListener('mouseup', () => { mouseDrag = false; });
    dial.addEventListener('keydown', e => {
      const step = e.altKey ? 1 : e.shiftKey ? 60 : 15;
      const delta = { ArrowRight: step, ArrowUp: step, ArrowLeft: -step, ArrowDown: -step }[e.key];
      if (!delta) return;
      e.preventDefault();
      onInput((value + delta + 1440) % 1440, true);
    });

    return { set };
  };
})();
