// Draws the grid and the items, vectors at whatever zoom the view has. The stroke under the pen
// and the selection's boxes have a canvas of their own, so a pen move doesn't redraw the rest.
import { identity, multiply, translation } from './matrix.js';
import { contrastColor, selectionColor, shownColor } from './palette.js';
import { Picture } from './picture.js';
import { tracePath } from './stroke.js';

// Distance between dots, in canvas units at full size.
const gridSpacing = { small: 24, large: 96 };
const dotSize = 1.5, dotOpacity = 0.2;
const markedOpacity = 0.2;
// On-screen sizes of what shows the selection.
const haloWidth = 3, haloOpacity = 0.35, boxOpacity = 0.6;
/** How far outside the selected items the box around them is. */
export const boxMargin = 6;
const handleSize = 8;

export class Renderer {
  grid = 'none';
  /** Strokes an erase in progress has marked, shown faded. */
  marked = new Set();
  /** The stroke under the pen — { color, width, points } — or null. */
  live = null;
  /** Whether the selection's box has squares at its corners, which resize it. */
  hasHandles = false;
  /** The box a drag is selecting in, or null. */
  marquee = null;

  #drawing;
  #view;
  #selection;
  #scene;
  #liveCanvas;
  #frame = 0;
  #sceneStale = true;

  constructor(drawing, view, selection, sceneCanvas, liveCanvas) {
    this.#drawing = drawing;
    this.#view = view;
    this.#selection = selection;
    this.#scene = sceneCanvas;
    this.#liveCanvas = liveCanvas;
  }

  /** Redraws everything in the next frame. */
  refresh() {
    this.#sceneStale = true;
    this.refreshLive();
  }

  /** Redraws only the stroke under the pen and the selection's boxes in the next frame. */
  refreshLive() {
    this.#frame ||= requestAnimationFrame(() => {
      this.#frame = 0;
      if (this.#sceneStale) this.#drawScene();
      this.#sceneStale = false;
      this.#drawLive();
    });
  }

  #drawScene() {
    const { ctx, width, height, scale } = prepare(this.#scene);
    this.#drawGrid(ctx, width, height, scale);

    const { x, y, zoom } = this.#view;
    const right = x + width / zoom, bottom = y + height / zoom;
    const { items: selected, shift } = this.#selection;
    // Room for the halo, which reaches past a stroke's bounds.
    const halo = haloWidth / zoom;
    for (const item of this.#drawing.items) {
      const isSelected = selected.has(item);
      const { bounds } = item;
      const isMoving = isSelected && shift.matrix !== identity;
      if (!isMoving && (bounds.right + halo < x || bounds.left - halo > right ||
                        bounds.bottom + halo < y || bounds.top - halo > bottom)) continue;
      const matrix = isMoving ? multiply(shift.matrix, item.matrix) : item.matrix;
      // In the item's own units, which its scale enlarges.
      const itemHalo = isSelected ? halo / item.scale / shift.scale : 0;
      if (item instanceof Picture) {
        this.#drawPicture(ctx, scale, item, matrix, itemHalo);
        continue;
      }
      if (isSelected) {
        ctx.globalAlpha = haloOpacity;
        const outline = { color: selectionColor, width: item.width + 2 * itemHalo, points: item.points };
        this.#drawStroke(ctx, scale, outline, item.path, matrix);
      }
      ctx.globalAlpha = this.marked.has(item) ? markedOpacity : 1;
      this.#drawStroke(ctx, scale, item, item.path, matrix);
    }
  }

  #drawLive() {
    const { ctx, scale } = prepare(this.#liveCanvas);
    if (this.live) this.#drawStroke(ctx, scale, this.live, tracePath(this.live.points));
    const { frame } = this.#selection;
    if (frame) this.#drawFrame(ctx, scale, frame);
    if (this.marquee) this.#drawMarquee(ctx, scale, this.marquee);
  }

  #drawFrame(ctx, scale, { center: [centerX, centerY], halfWidth, halfHeight, angle }) {
    const { x, y, zoom } = this.#view;
    ctx.setTransform(scale, 0, 0, scale, (centerX - x) * zoom * scale, (centerY - y) * zoom * scale);
    ctx.rotate(angle * Math.PI / 180);
    const across = halfWidth * zoom + boxMargin, down = halfHeight * zoom + boxMargin;
    ctx.strokeStyle = shownColor(selectionColor);
    ctx.lineWidth = 1;
    ctx.globalAlpha = boxOpacity;
    ctx.strokeRect(-across, -down, 2 * across, 2 * down);
    ctx.globalAlpha = 1;
    if (!this.hasHandles || this.marquee) return;
    ctx.fillStyle = contrastColor();
    ctx.lineWidth = 1.5;
    for (const cornerX of [-across, across]) {
      for (const cornerY of [-down, down]) {
        const handle = [cornerX - handleSize / 2, cornerY - handleSize / 2, handleSize, handleSize];
        ctx.fillRect(...handle);
        ctx.strokeRect(...handle);
      }
    }
  }

  #drawMarquee(ctx, scale, { left, top, right, bottom }) {
    const { x, y, zoom } = this.#view;
    ctx.setTransform(scale, 0, 0, scale, 0, 0);
    const box = [(left - x) * zoom, (top - y) * zoom, (right - left) * zoom, (bottom - top) * zoom];
    ctx.fillStyle = ctx.strokeStyle = shownColor(selectionColor);
    ctx.lineWidth = 1;
    ctx.globalAlpha = 0.1;
    ctx.fillRect(...box);
    ctx.globalAlpha = boxOpacity;
    ctx.strokeRect(...box);
    ctx.globalAlpha = 1;
  }

  /** Draws a picture through its `matrix`, with an outline `halo` wide unless that is 0. */
  #drawPicture(ctx, scale, { box: { left, top, width, height }, image }, matrix, halo) {
    this.#placeAt(ctx, scale, matrix, left, top);
    ctx.globalAlpha = 1;
    ctx.drawImage(image.element, 0, 0, width, height);
    if (!halo) return;
    ctx.globalAlpha = haloOpacity;
    ctx.strokeStyle = shownColor(selectionColor);
    ctx.lineWidth = halo;
    ctx.lineJoin = 'miter';
    ctx.strokeRect(-halo / 2, -halo / 2, width + halo, height + halo);
  }

  /** Sets up the canvas to draw through `matrix` from the point (originX, originY) on. */
  #placeAt(ctx, scale, matrix, originX, originY) {
    const { x, y, zoom } = this.#view;
    const s = zoom * scale;
    ctx.setTransform(...multiply([s, 0, 0, s, -x * s, -y * s], multiply(matrix, translation(originX, originY))));
  }

  #drawStroke(ctx, scale, { color, width, points }, path, matrix = identity) {
    this.#placeAt(ctx, scale, matrix, points[0], points[1]);
    if (points.length === 2) {
      // A canvas draws nothing for a line of no length, so a dot is a filled circle.
      ctx.fillStyle = shownColor(color);
      ctx.beginPath();
      ctx.arc(0, 0, width / 2, 0, 2 * Math.PI);
      ctx.fill();
      return;
    }
    ctx.strokeStyle = shownColor(color);
    ctx.lineWidth = width;
    ctx.lineCap = ctx.lineJoin = 'round';
    ctx.stroke(path);
  }

  // Zooming out would crowd the dots together, so each halving of the zoom doubles their
  // spacing. The dots about to go (every other row and column) fade out on the way.
  #drawGrid(ctx, width, height, scale) {
    const base = gridSpacing[this.grid];
    if (!base) return;
    const { x, y, zoom } = this.#view;
    const closest = 0.6;
    const spacing = base * 2 ** Math.ceil(Math.log2(closest / zoom));
    const fade = Math.min(1, (spacing * zoom / base - closest) / 0.3);

    ctx.setTransform(scale, 0, 0, scale, 0, 0);
    ctx.fillStyle = shownColor(0);
    const staying = new Path2D(), going = new Path2D();
    const lastColumn = Math.floor((x + width / zoom) / spacing);
    const lastRow = Math.floor((y + height / zoom) / spacing);
    for (let row = Math.ceil(y / spacing); row <= lastRow; row++) {
      for (let column = Math.ceil(x / spacing); column <= lastColumn; column++) {
        const dots = row % 2 === 0 && column % 2 === 0 ? staying : going;
        dots.rect((column * spacing - x) * zoom - dotSize / 2, (row * spacing - y) * zoom - dotSize / 2, dotSize, dotSize);
      }
    }
    ctx.globalAlpha = dotOpacity;
    ctx.fill(staying);
    ctx.globalAlpha = dotOpacity * fade;
    ctx.fill(going);
    ctx.globalAlpha = 1;
  }
}

/** Clears a canvas for a new frame, matching its pixels to its size on the current display. */
function prepare(canvas) {
  const ctx = canvas.getContext('2d');
  const scale = devicePixelRatio;
  const width = canvas.clientWidth, height = canvas.clientHeight;
  const pixelWidth = Math.round(width * scale), pixelHeight = Math.round(height * scale);
  if (canvas.width !== pixelWidth || canvas.height !== pixelHeight) {
    canvas.width = pixelWidth;
    canvas.height = pixelHeight;
  }
  ctx.setTransform(1, 0, 0, 1, 0, 0);
  ctx.globalAlpha = 1;
  ctx.clearRect(0, 0, pixelWidth, pixelHeight);
  return { ctx, width, height, scale };
}
