// What a working program says it's doing ("Running cd …"), shown in a
// bubble at the top left of its room, in the scene's own pixels so it reads
// as part of it, over everything else on a canvas of its own. What doesn't
// fit is cut short.
import { Painter, FONT_W, fitText } from './pixel.js';
import { ROOM_W } from './layout.js';

const LINES = 3;
const PAD = 2;       // font pixels around the text
const LINE_H = 6;    // a 5-pixel glyph and a pixel of spacing

export class Captions {
  constructor(canvas) {
    this.canvas = canvas;
    this.ctx = canvas.getContext('2d');
    this.painter = new Painter(this.ctx);
  }

  // Sizes the canvas to the page in device pixels.
  resize(cssW, cssH, dpr) {
    this.canvas.width = Math.round(cssW * dpr);
    this.canvas.height = Math.round(cssH * dpr);
    this.canvas.style.width = `${cssW}px`;
    this.canvas.style.height = `${cssH}px`;
  }

  // Draws a bubble for each `{ room, text }`, `room` at its place this frame
  // in art pixels of layout `L`.
  draw(L, captions) {
    const { ctx, painter } = this;
    ctx.setTransform(1, 0, 0, 1, 0, 0);
    ctx.clearRect(0, 0, this.canvas.width, this.canvas.height);
    // A font pixel is an art pixel.
    ctx.setTransform(L.k, 0, 0, L.k, 0, 0);
    for (const { room, text } of captions) {
      const x = Math.round(room.x) + 2, y = Math.round(room.y) + 2;
      // The left two thirds of the room, clear of the agent at the desk.
      const maxW = Math.floor((ROOM_W * 2) / 3) - 2;
      const lines = wrap(text, Math.floor((maxW - PAD * 2 + 1) / FONT_W));
      if (!lines.length) continue;
      const w = Math.max(...lines.map(l => l.length)) * FONT_W - 1 + PAD * 2;
      const h = lines.length * LINE_H - 1 + PAD * 2;
      painter.rect(x, y, w, h, '#2a2433');
      painter.rect(x + 1, y + 1, w - 2, h - 2, '#fbf7ee');
      lines.forEach((line, i) => painter.text(line, x + PAD, y + PAD + i * LINE_H, '#2a2433'));
    }
  }
}

// `text` in lines of at most `width` characters, broken at a space where one
// falls late enough in the line, the last line cut short with "..".
function wrap(text, width) {
  if (width < 3) return [];
  let rest = text.replace(/\s+/g, ' ').trim();
  const lines = [];
  while (rest && lines.length < LINES) {
    if (lines.length === LINES - 1 || rest.length <= width) {
      lines.push(fitText(rest, width * FONT_W - 1));
      break;
    }
    let cut = rest.lastIndexOf(' ', width);
    if (cut < width / 2) cut = width;
    lines.push(rest.slice(0, cut).trimEnd());
    rest = rest.slice(cut).trimStart();
  }
  return lines;
}
