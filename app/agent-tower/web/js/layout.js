// Where everything goes: how big an art pixel is, and how the floors are
// arranged into a building that fits the page.
//
// The tower is a grid of rooms — usually one column, more when the page is
// wide — over a street, under a roof. Floors fill bottom up, left to right; a
// grid with more slots than tenants has vacant rooms on its top row. A page
// tall enough shows the roof and the street; a thin one (a toolbar wallpaper)
// fits just the rooms and lets the rest run off its edges.

export const ROOM_W = 120;   // a room's inside
export const ROOM_H = 40;
export const SLAB = 7;       // the floor between two rooms, with its sign
export const FLOOR_H = ROOM_H + SLAB;
export const WALL = 6;       // the brick between rooms side by side
export const FLOOR_Y = 37;   // where feet stand, in room coordinates
export const ROOF_H = 36;    // room above the top floor for the roof's clutter
export const STREET_H = 32;  // sidewalk and road, with a lane each way

// The most CSS pixels an art pixel grows to: past it, a lone tenant on a big
// page would look like a close-up rather than a building.
const MAX_SCALE = 7;

export function layout(slots, cssW, cssH, insets, dpr) {
  slots = Math.max(1, slots);
  const vw = Math.max(1, cssW - insets.left - insets.right);
  const vh = Math.max(1, cssH - insets.top - insets.bottom);

  // Each column count, scored by how big it lets the building be drawn. The
  // full view includes roof and street; the tight one is for thin pages.
  let best = null;
  for (let cols = 1; cols <= slots; cols++) {
    const rows = Math.ceil(slots / cols);
    const bw = cols * ROOM_W + (cols + 1) * WALL;
    const bh = rows * FLOOR_H;
    const full = Math.min(vw / (bw + 12), vh / (bh + ROOF_H + STREET_H));
    const tight = Math.min(vw / (bw + 4), vh / (bh + 2));
    // Below two device pixels per art pixel the full view is too small to
    // read, so a thin page trades the roof and street for size.
    const fullFits = full * dpr >= 2 || full >= tight * 0.8;
    const scale = fullFits ? full : tight;
    // Prefer fewer columns unless more draw noticeably bigger.
    if (!best || scale > best.scale * 1.08) best = { cols, rows, bw, bh, scale, full: fullFits };
  }

  // Whole device pixels per art pixel keep every pixel crisp.
  const k = Math.max(1, Math.min(Math.floor(best.scale * dpr), Math.floor(MAX_SCALE * dpr)));
  const w = Math.ceil((cssW * dpr) / k), h = Math.ceil((cssH * dpr) / k);
  const toArt = v => (v * dpr) / k;
  const vis = { x: toArt(insets.left), y: toArt(insets.top), w: toArt(vw), h: toArt(vh) };

  const { cols, rows, bw, bh } = best;
  const bx = Math.round(vis.x + (vis.w - bw) / 2);
  let ground;
  if (best.full) ground = Math.round(vis.y + vis.h - STREET_H + 4);
  else ground = Math.round(vis.y + (vis.h + bh) / 2);
  const by = ground - bh; // the top of the top floor's room

  const rooms = [];
  for (let i = 0; i < cols * rows; i++) {
    const row = Math.floor(i / cols), col = i % cols;
    rooms.push({
      index: i,
      x: bx + WALL + col * (ROOM_W + WALL),
      y: ground - (row + 1) * FLOOR_H,
    });
  }

  return { k, w, h, cssScale: k / dpr, vis, cols, rows, bx, by, bw, bh, ground, rooms };
}
