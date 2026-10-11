// The building's floors gliding into place when one is added or taken away,
// rather than jumping: a new top floor rises out of the one below it, lifting
// the roof, and when a floor goes, the ones above it settle down into the gap.
//
// Every layout places rooms afresh; `Slides` remembers where each tenant's
// room was and offsets it from its new place by the difference, an offset
// that then eases away to nothing.
import { FLOOR_H } from './layout.js';

// How quickly an offset eases away, per second (an exponential decay rate).
const EASE = 6;

export class Slides {
  constructor() {
    this.rooms = new Map(); // tenant key → { x, y, emerge }
    this.vacant = { x: 0, y: 0, emerge: false }; // vacant rooms of the top row
    this.roof = 0;
    this.placed = new Map(); // tenant key → its room in the current layout
  }

  // Plans the glide from `before` to `after`, the layouts either side of the
  // tenant list changing; `keys` are the tenants' keys, in floor order. A
  // layout that changes scale or column count has no glide: nothing in it
  // lines up with what was there.
  plan(before, after, keys) {
    this.rooms.clear();
    this.roof = 0;
    this.vacant = { x: 0, y: 0, emerge: false };
    if (before && before.k === after.k && before.cols === after.cols) {
      const grew = after.rows > before.rows;
      const topRow = i => Math.floor(i / after.cols) === after.rows - 1;
      keys.forEach((key, i) => {
        const was = this.placed.get(key), room = after.rooms[i];
        if (was) this.rooms.set(key, { x: was.x - room.x, y: was.y - room.y, emerge: false });
        else if (grew && topRow(i)) this.rooms.set(key, { x: 0, y: FLOOR_H, emerge: true });
      });
      this.roof = before.by - after.by;
      this.vacant = { x: 0, y: this.roof, emerge: grew };
    }
    this.placed = new Map(keys.map((key, i) => [key, after.rooms[i]]));
  }

  tick(dt) {
    const k = Math.exp(-EASE * dt);
    const ease = v => (Math.abs(v * k) < 0.5 ? 0 : v * k);
    for (const [key, o] of this.rooms) {
      o.x = ease(o.x);
      o.y = ease(o.y);
      if (!o.x && !o.y) this.rooms.delete(key);
    }
    this.vacant.y = ease(this.vacant.y);
    this.roof = ease(this.roof);
  }

  // Room `room` as it stands this frame — slot `index` of `L`, with its
  // tenant's key or none — and whether it's rising out of the floor below,
  // so has to be drawn within its own slot.
  room(room, key, L) {
    const o = key ? this.rooms.get(key) : Math.floor(room.index / L.cols) === L.rows - 1 ? this.vacant : null;
    if (!o || (!o.x && !o.y)) return { room, emerge: false };
    return { room: { ...room, x: room.x + Math.round(o.x), y: room.y + Math.round(o.y) }, emerge: o.emerge && o.y > 0 };
  }
}
