// The mouse pointer over the canvas, which shows what a press there does: a dot in the pen's
// color, the eraser, an arrow for selecting, or the system's pointers for moving, resizing
// and panning, with an arc of its own for turning.
import { contrastColor, shownColor } from './palette.js';

const systemCursors = { select: 'default', move: 'move', pan: 'grabbing' };
// Every 45 degrees, starting across.
const resizeCursors = ['ew-resize', 'nwse-resize', 'ns-resize', 'nesw-resize'];

function systemCursor({ mode, angle }) {
  return mode === 'resize' ? resizeCursors[steps(angle, 45) % 4] : systemCursors[mode];
}

/** The number of steps of `step` degrees nearest to an angle, within a full turn. */
function steps(angle, step) {
  const turn = 360 / step;
  return ((Math.round(angle / step) % turn) + turn) % turn;
}

const center = [12, 12];
// The point of each 24-pixel picture that is at the mouse's position. The eraser's is on its
// lower left edge, the one that would touch the paper.
const hotSpots = {
  pen: center, eraser: [5, 19], select: center, move: center, pan: center, resize: center, turn: center,
};

/** The toolbar's icon, filled and outlined to stand out from the strokes under it. */
function eraser() {
  // The icon's ground line is cut to the part that closes the eraser's bottom edge.
  const icon = document.querySelector('#eraser svg').innerHTML.replace('M22 21H7', 'M13 21H7');
  return '<g stroke-linecap="round" stroke-linejoin="round">' +
    `<g fill="${contrastColor()}" stroke="${contrastColor()}" stroke-width="4">${icon}</g>` +
    `<g fill="none" stroke="${shownColor(0)}" stroke-width="1.75">${icon}</g></g>`;
}

function shape({ mode, color, angle }) {
  switch (mode) {
    case 'pen': return `<circle cx="12" cy="12" r="3" fill="${shownColor(color)}"/>`;
    case 'eraser': return eraser();
    // Like the system's pointers, which these stand in for. The arrow reaches past the square.
    case 'select': return '<path d="M12 12v13.5l3.1-3 2.1 4.8 2.1-.9-2.1-4.7h4.3z" fill="#000" stroke="#fff"/>';
    case 'resize': return arrows('M4 12h16M7 9l-3 3 3 3M17 9l3 3-3 3', steps(angle, 45) * 45);
    // An arc around the corner, which is to its left at no angle.
    case 'turn': return arrows('M9.31 5.6A6.5 6.5 0 0 1 9.31 18.4M13.25 4.02 9.31 5.6l1.58 3.94' +
      'M10.89 14.46 9.31 18.4l3.94 1.58', steps(angle, 15) * 15);
    case 'move':
    case 'pan': return arrows('M12 4v16M4 12h16M9.5 6.5 12 4l2.5 2.5M9.5 17.5 12 20l2.5-2.5' +
      'M6.5 9.5 4 12l2.5 2.5M17.5 9.5 20 12l-2.5 2.5');
  }
}

function arrows(data, angle = 0) {
  return `<g fill="none" stroke-linecap="round" stroke-linejoin="round" transform="rotate(${angle} 12 12)">` +
    `<path d="${data}" stroke="#fff" stroke-width="3.5"/><path d="${data}" stroke="#000" stroke-width="1.5"/></g>`;
}

function picture(look) {
  return `<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24">${shape(look)}</svg>`;
}

/**
 * Keeps the pointer's look up to date, and keeps it in sight. macOS hides the pointer when a
 * page handles a key press, until the mouse moves, and a page can't prevent that; so after
 * such a key press a still picture of the pointer stands in its place until then.
 */
export class Pointer {
  #stage;
  #lookAt;
  #look;
  #shown = '';
  #still = document.createElement('div');
  // NaN while the pointer isn't over the canvas.
  #x = NaN;
  #y = NaN;

  /**
   * `lookAt(x, y)` returns the look for a page point: `{ mode, color, angle }`, where
   * `mode` is a tool's, 'move', 'pan', 'resize' or 'turn'. The last two have an `angle`, the
   * direction away from the selection's center.
   */
  constructor(stage, lookAt) {
    this.#stage = stage;
    this.#lookAt = lookAt;
    this.#still.className = 'still-pointer';
    this.#still.hidden = true;
    document.body.append(this.#still);

    stage.addEventListener('pointermove', e => this.#moveTo(e.clientX, e.clientY));
    stage.addEventListener('pointerleave', () => this.#moveTo(NaN, NaN));
    // The mouse may go on to another window without the page hearing of it.
    addEventListener('blur', () => { this.#still.hidden = true; });
    // On the window, so it runs after the document's handler, which acts on the key and
    // prevents the default for one it handles: the condition macOS hides the pointer on.
    addEventListener('keydown', e => { if (e.defaultPrevented) this.#showStill(); });
  }

  /** Where the pointer is on the page, `[x, y]`, or null while it isn't over the canvas. */
  get position() {
    return Number.isNaN(this.#x) ? null : [this.#x, this.#y];
  }

  /** Brings the look up to date, after a change to anything `lookAt` depends on. */
  refresh() {
    this.#look = this.#lookAt(this.#x, this.#y);
    const { mode, color, angle = 0 } = this.#look;
    // The ink tells the light and dark variants apart.
    const shown = [mode, color, steps(angle, 15), shownColor(0)].join();
    if (shown === this.#shown) return;
    this.#shown = shown;
    const [hotX, hotY] = hotSpots[mode];
    this.#stage.style.cursor = systemCursor(this.#look) ??
      `url("data:image/svg+xml,${encodeURIComponent(picture(this.#look))}") ${hotX} ${hotY}, crosshair`;
    if (!this.#still.hidden) this.#showStill();
  }

  #moveTo(x, y) {
    // WebKit also reports moves when only the page changed, which leave the pointer hidden.
    if (x !== this.#x || y !== this.#y) this.#still.hidden = true;
    this.#x = x;
    this.#y = y;
    this.refresh();
  }

  #showStill() {
    if (Number.isNaN(this.#x)) return;
    const [hotX, hotY] = hotSpots[this.#look.mode];
    this.#still.innerHTML = picture(this.#look);
    this.#still.style.left = `${this.#x - hotX}px`;
    this.#still.style.top = `${this.#y - hotY}px`;
    this.#still.hidden = false;
  }
}
