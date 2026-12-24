// Draws the grid, the artwork and the strokes, from their vectors at whatever zoom the view has. The stroke
// under the pen and the selection's boxes have a canvas of their own, so a pen move doesn't
// redraw the rest.
import { selectionColor, shownColor } from './palette.js';
import { tracePath } from './stroke.js';

// Distance between dots, in canvas units at full size.
const gridSpacing = { small: 24, large: 96 };
const dotSize = 1.5, dotOpacity = 0.2;
const markedOpacity = 0.2;
// On-screen sizes of what shows the selection.
const haloWidth = 3, boxMargin = 6;

export class Renderer {
  grid = 'none';
  /** Strokes an erase in progress has marked, shown faded. */
  marked = new Set();
  /** The stroke under the pen — { color, width, points } — or null. */
  live = null;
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
    const { background } = this.#drawing;
    if (background) {
      const { box, image } = background;
      const s = zoom * scale;
      ctx.setTransform(s, 0, 0, s, (box.left - x) * s, (box.top - y) * s);
      ctx.drawImage(image, 0, 0, box.right - box.left, box.bottom - box.top);
    }
    const right = x + width / zoom, bottom = y + height / zoom;
    const { strokes: selected, offset } = this.#selection;
    // Room for the halo, which reaches past a stroke's bounds.
    const halo = haloWidth / zoom;
    for (const stroke of this.#drawing.strokes) {
      const { bounds } = stroke;
      const isSelected = selected.has(stroke);
      const [dx, dy] = isSelected ? offset : [0, 0];
      if (bounds.right + dx + halo < x || bounds.left + dx - halo > right ||
          bounds.bottom + dy + halo < y || bounds.top + dy - halo > bottom) continue;
      if (isSelected) {
        ctx.globalAlpha = 0.35;
        const outline = { color: selectionColor, width: stroke.width + 2 * halo, points: stroke.points };
        this.#drawStroke(ctx, scale, outline, stroke.path, dx, dy);
      }
      ctx.globalAlpha = this.marked.has(stroke) ? markedOpacity : 1;
      this.#drawStroke(ctx, scale, stroke, stroke.path, dx, dy);
    }
  }

  #drawLive() {
    const { ctx, scale } = prepare(this.#liveCanvas);
    if (this.live) this.#drawStroke(ctx, scale, this.live, tracePath(this.live.points));
    const selected = this.#selection.bounds;
    if (selected) this.#drawBox(ctx, scale, selected, boxMargin);
    if (this.marquee) this.#drawBox(ctx, scale, this.marquee, 0, 0.1);
  }

  /** Outlines a box, `margin` page pixels outside it, filled at `opacity`. */
  #drawBox(ctx, scale, { left, top, right, bottom }, margin, opacity = 0) {
    const { x, y, zoom } = this.#view;
    ctx.setTransform(scale, 0, 0, scale, 0, 0);
    ctx.beginPath();
    ctx.rect((left - x) * zoom - margin, (top - y) * zoom - margin,
             (right - left) * zoom + 2 * margin, (bottom - top) * zoom + 2 * margin);
    ctx.fillStyle = ctx.strokeStyle = shownColor(selectionColor);
    ctx.lineWidth = 1;
    ctx.globalAlpha = opacity;
    ctx.fill();
    ctx.globalAlpha = 0.6;
    ctx.stroke();
    ctx.globalAlpha = 1;
  }

  #drawStroke(ctx, scale, { color, width, points }, path, dx = 0, dy = 0) {
    const { x, y, zoom } = this.#view;
    const s = zoom * scale;
    ctx.setTransform(s, 0, 0, s, (points[0] + dx - x) * s, (points[1] + dy - y) * s);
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
