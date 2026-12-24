// The mouse pointer over the canvas, which shows what a press there does: a dot in the pen's
// color, the eraser, an arrow for selecting, or the system's pointers for moving and panning.
import { contrastColor, shownColor } from './palette.js';

const systemCursors = { select: 'default', move: 'move', pan: 'grabbing' };

const center = [12, 12];
// The point of each 24-pixel picture that is at the mouse's position. The eraser's is on its
// lower left edge, the one that would touch the paper.
const hotSpots = { pen: center, eraser: [5, 19], select: center, move: center, pan: center };

/** The toolbar's icon, filled and outlined to stand out from the strokes under it. */
function eraser() {
  // The icon's ground line is cut to the part that closes the eraser's bottom edge.
  const icon = document.querySelector('#eraser svg').innerHTML.replace('M22 21H7', 'M13 21H7');
  return '<g stroke-linecap="round" stroke-linejoin="round">' +
    `<g fill="${contrastColor()}" stroke="${contrastColor()}" stroke-width="4">${icon}</g>` +
    `<g fill="none" stroke="${shownColor(0)}" stroke-width="1.75">${icon}</g></g>`;
}

function shape({ mode, color }) {
  switch (mode) {
    case 'pen': return `<circle cx="12" cy="12" r="3" fill="${shownColor(color)}"/>`;
    case 'eraser': return eraser();
    // Like the system's pointers, which these stand in for. The arrow reaches past the square.
    case 'select': return '<path d="M12 12v13.5l3.1-3 2.1 4.8 2.1-.9-2.1-4.7h4.3z" fill="#000" stroke="#fff"/>';
    case 'move':
    case 'pan': {
      const arrows = '<path d="M12 4v16M4 12h16M9.5 6.5 12 4l2.5 2.5M9.5 17.5 12 20l2.5-2.5' +
        'M6.5 9.5 4 12l2.5 2.5M17.5 9.5 20 12l-2.5 2.5"/>';
      return '<g fill="none" stroke-linecap="round" stroke-linejoin="round">' +
        `<g stroke="#fff" stroke-width="3.5">${arrows}</g>` +
        `<g stroke="#000" stroke-width="1.5">${arrows}</g></g>`;
    }
  }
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
   * `lookAt(x, y)` returns the look for a page point: `{ mode, color }`, where `mode` is
   * a tool's, 'move' or 'pan'.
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

  /** Brings the look up to date, after a change to anything `lookAt` depends on. */
  refresh() {
    this.#look = this.#lookAt(this.#x, this.#y);
    const { mode, color } = this.#look;
    // The ink tells the light and dark variants apart.
    const shown = [mode, color, shownColor(0)].join();
    if (shown === this.#shown) return;
    this.#shown = shown;
    const [hotX, hotY] = hotSpots[mode];
    this.#stage.style.cursor = systemCursors[mode] ??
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
