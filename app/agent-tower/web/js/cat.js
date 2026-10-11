// The building's cat. Every few minutes it lets itself into a room — any
// room, tenant or not — finds a spot (the bed, the windowsill, the floor, or
// the keyboard of whoever isn't typing), sits, maybe naps, and wanders off.
// A tenant may play with it while it's there (see tease).
import { rand, pick, chance } from './pixel.js';
import { drawCat } from './sprites.js';
import { FLOOR_Y } from './layout.js';
import { BED_Y } from './agent.js';

const COATS = [
  { fur: '#f2a54a', ear: '#d9822a' }, // ginger
  { fur: '#3a3a42', ear: '#24242a' }, // black
  { fur: '#c9c4bc', ear: '#9a948a' }, // grey
  { fur: '#f4efe6', ear: '#e0a8a0' }, // white
];

// Where a cat settles, and whether the tenant then stands in front of it.
// It also sits on a desk nobody is at, wherever that room's desk is.
const SPOTS = {
  floor: () => ({ x: rand(26, 44), y: FLOOR_Y, behind: true, petable: true }),
  bed: () => ({ x: rand(30, 40), y: BED_Y - 1, behind: true, petable: true }),
  sill: () => ({ x: rand(52, 64), y: 20, behind: true, petable: false }),
};

export class Cat {
  constructor(t) {
    this.coat = pick(COATS);
    this.room = -1;
    this.state = 'away';
    this.until = t + rand(15, 45);
    this.x = 8;
    this.y = FLOOR_Y;
    this.facing = 1;
    this.spot = null;
    this.blinkAt = t;
    this.teasedAt = -Infinity;
    this.playFrom = 0;
  }

  get behind() {
    return !this.spot || this.spot.behind || this.state === 'walk' || this.state === 'leave';
  }

  get petable() {
    return (this.state === 'sit' || this.state === 'sleep') && this.spot && this.spot.petable;
  }

  // `rooms` is the slot count; `deskSpot(i)` where on room i's desk to sit
  // (Tenant.desk.cat), or null when there's no desk or someone's at it.
  tick(dt, t, rooms, deskSpot) {
    if (this.room >= rooms) this.goAway(t);
    switch (this.state) {
      case 'away':
        if (t >= this.until && rooms > 0) {
          this.room = Math.floor(Math.random() * rooms);
          const kinds = ['floor', 'bed', 'sill', 'bed'];
          const desk = deskSpot(this.room);
          if (desk) kinds.push('desk', 'desk');
          const kind = pick(kinds);
          this.spot = kind === 'desk' ? { ...desk, petable: false } : SPOTS[kind]();
          this.x = 8;
          this.y = FLOOR_Y;
          this.state = 'walk';
        }
        break;
      case 'walk':
        if (this.step(dt, this.spot.x)) {
          this.state = 'hop';
          this.hopAt = t;
        }
        break;
      case 'hop': {
        const f = Math.min(1, (t - this.hopAt) / 0.35);
        this.y = FLOOR_Y + (this.spot.y - FLOOR_Y) * f - Math.sin(Math.PI * f) * 5;
        if (f >= 1) {
          this.state = 'sit';
          this.until = t + rand(25, 80);
          this.napAt = chance(0.6) ? t + rand(6, 20) : Infinity;
        }
        break;
      }
      case 'sit':
      case 'sleep':
        if (t >= this.napAt) this.state = 'sleep';
        if (t >= this.until) {
          this.state = 'leave';
          this.y = FLOOR_Y;
        }
        break;
      case 'leave':
        if (this.step(dt, 6)) this.goAway(t);
        break;
    }
  }

  // A toy dangled over its head (Tenant 'play'), each frame it's there: the
  // cat wakes, faces it — the tenant stands to its left — and stays for the
  // game rather than wandering off mid-pounce.
  tease(t) {
    if (this.state !== 'sit' && this.state !== 'sleep') return;
    if (!this.playing(t)) this.playFrom = t;
    this.teasedAt = t;
    this.state = 'sit';
    this.napAt = Infinity;
    this.until = Math.max(this.until, t + 4);
    this.facing = -1;
  }

  playing(t) {
    return t - this.teasedAt < 0.3;
  }

  goAway(t) {
    this.state = 'away';
    this.room = -1;
    this.spot = null;
    this.until = t + rand(60, 200);
  }

  // Walks toward x; true on arrival.
  step(dt, x) {
    const dir = Math.sign(x - this.x);
    this.facing = dir || this.facing;
    this.x += dir * 16 * dt;
    if (Math.sign(x - this.x) !== dir) {
      this.x = x;
      return true;
    }
    return false;
  }

  draw(p, t) {
    if (this.state === 'away') return;
    let frame = 'sit', dy = 0;
    if (this.state === 'walk' || this.state === 'leave') frame = Math.floor(t * 6) % 2 ? 'walkA' : 'walkB';
    if (this.state === 'sleep') frame = 'sleep';
    if (this.state === 'sit' && this.playing(t)) {
      // Crouches, watching the toy, pounces at it, and bats it a moment.
      const f = (t - this.playFrom) % 2.4;
      frame = f < 1.2 ? 'crouch' : 'bat';
      if (f >= 1.2 && f < 1.7) dy = -Math.round(Math.sin((Math.PI * (f - 1.2)) / 0.5) * 4);
    }
    if (t > this.blinkAt) this.blinkAt = t + rand(2, 5);
    drawCat(p, Math.round(this.x), Math.round(this.y) + dy, frame, this.facing, this.coat, this.blinkAt - t < 0.15);
  }
}
