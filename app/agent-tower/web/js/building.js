// The tower's shell: brickwork, the floors' slabs with each floor's sign, and
// the roof with its clutter — water tower, neon sign, antenna, air
// conditioner, pigeons and whatever the season brings.
import { mix, rand, chance, pick, textWidth, fitText, hash, FONT_W } from './pixel.js';
import { ROOM_W, ROOM_H, SLAB, WALL } from './layout.js';

const BRICK = '#8f4a3a', MORTAR = '#6c3528', CONCRETE = '#a7a29a';

// The brick body of the building, everything but the rooms drawn over it.
// Cached (see Layer): it only changes with the layout and the light.
export function paintFacade(p, L) {
  const { bx, by, bw, ground } = L;
  const top = by - 5;
  p.rect(bx, top, bw, ground - top, BRICK);
  for (let y = top + 2, course = 0; y < ground; y += 3, course++) {
    p.rect(bx, y, bw, 1, MORTAR);
    for (let x = bx + (course % 2 ? 3 : 0); x < bx + bw; x += 6) p.rect(x, y + 1, 1, 2, MORTAR);
  }
  // A few odd bricks, so the wall isn't a perfect grid.
  for (let i = 0; i < (bw * (ground - top)) / 90; i++) {
    const h = hash(`brick${i}`);
    const x = bx + (h % bw), y = top + 3 + ((h >>> 8) % (ground - top - 3));
    p.rect(x - (x - bx) % 6 + 1, y - (y - top - 3) % 3, 5, 2, (h >>> 16) % 2 ? '#9c5544' : '#7f4032');
  }
  // Light catches the left edge; the right is in shade; a drainpipe runs down.
  p.rect(bx, top, 1, ground - top, '#a85a48');
  p.rect(bx + bw - 2, top, 2, ground - top, '#6a3226');
  p.rect(bx + 2, top + 2, 1, ground - top - 2, '#5a5e66');
  for (let y = top + 8; y < ground; y += 16) p.rect(bx + 1, y, 3, 1, '#4a4e56');
  // The roof slab.
  p.rect(bx - 1, top, bw + 2, 2, '#c9c4bb');
  p.rect(bx - 1, top + 2, bw + 2, 1, '#7f7a72');
}

const STATE_LED = {
  working: '#5ee07a', blocked: '#ffb020', done: '#5ab0ff', error: '#ff4a4a', idle: '#8a8f99',
};

// The slab under a room, with the floor's sign: its number, its tenant's
// name (cut short when too long) and a status light.
export function drawSlab(p, room, tenant) {
  const y = room.y + ROOM_H;
  p.rect(room.x - WALL, y, ROOM_W + WALL * 2, SLAB, CONCRETE);
  p.rect(room.x - WALL, y, ROOM_W + WALL * 2, 1, '#c9c4bb');
  p.rect(room.x - WALL, y + SLAB - 1, ROOM_W + WALL * 2, 1, '#7f7a72');

  const live = tenant && !tenant.gone;
  const px = room.x + 2, pw = ROOM_W - 4;
  p.rect(px, y + 1, pw, SLAB - 2, '#23202b');
  const floor = `${room.index + 1}F`;
  p.emissive(() => {
    p.text(floor, px + 2, y + 1, live ? '#ffb85c' : '#6a6070');
    const lx = px + 4 + textWidth(floor) + 3, lw = pw - (lx - px) - 8;
    const label = live ? nameOf(tenant.data) : 'FOR RENT';
    p.text(fitText(label, lw), lx, y + 1, live ? '#f4e3b5' : '#6a6070');
    if (live) p.rect(px + pw - 5, y + 2, 3, 3, STATE_LED[tenant.state] || STATE_LED.idle);
  });
}

// A floor is named after its project's folder, failing that what the
// program calls its task or itself.
export function nameOf(data) {
  return (data.folder || data.title || data.app || 'agent').replace(/\s+/g, ' ').trim();
}

// --- The roof ------------------------------------------------------------

// What the place calls itself on its roof, moving up in the world as it
// gains floors. Each fits between the water tower and the air conditioner
// on a one-room-wide roof.
const NAMES = [
  'AGENT MOTEL', 'AGENT INN', 'AGENT LODGE', 'AGENT HOTEL', 'AGENT PLAZA',
  'AGENT TOWER', 'AGENT HEIGHTS', 'AGENT CITY', 'AGENTOPOLIS',
];

function nameFor(floors) {
  return NAMES[Math.min(Math.max(floors, 1), NAMES.length) - 1];
}

export class Roof {
  constructor() {
    this.pigeons = [];
    this.sign = null; // the sign's tubes, see tickSign
  }

  // `floors` is how many floors have tenants, which names the place.
  draw(p, L, scene, dt, floors) {
    const { bx, by, bw } = L;
    const { t, light, now, weather } = scene;
    const roof = by - 5;
    const night = light.day < 0.45;
    const snowy = weather.kind === 'snow';

    // Parapet.
    p.rect(bx - 1, roof - 3, bw + 2, 3, '#8a8378');
    p.rect(bx - 2, roof - 4, bw + 4, 1, '#cfc8bc');
    if (snowy) p.rect(bx - 2, roof - 5, bw + 4, 1, '#ffffff');

    this.drawWaterTower(p, bx + 8, roof - 3, snowy);
    const sign = this.tickSign(nameFor(floors), t);
    this.drawSign(p, bx + Math.round(bw / 2), roof - 3, night, sign, t);
    this.drawAC(p, bx + bw - 34, roof - 3, t);
    this.drawAntenna(p, bx + bw - 10, roof - 3, night);

    // The season's touch.
    const month = now.getMonth();
    if (month === 9) this.drawPumpkin(p, bx + 26, roof - 4, night);
    if (month === 11) {
      p.emissive(() => {
        const colors = ['#ff5c5c', '#5cff8a', '#5cb8ff', '#ffd75c'];
        for (let x = bx; x < bx + bw; x += 4) {
          const i = (x / 4) | 0;
          p.px(x, roof - 2 + (i % 2), night ? colors[i % 4] : mix(colors[i % 4], '#3a3a40', 0.5));
        }
      });
    }
    this.drawPigeons(p, L, scene, dt);
  }

  drawWaterTower(p, x, base, snowy) {
    const wood = '#7d5233', band = '#4a3324';
    p.rect(x + 1, base - 7, 1, 7, '#3a3a40'); p.rect(x + 10, base - 7, 1, 7, '#3a3a40');
    p.rect(x + 5, base - 7, 1, 7, '#3a3a40');
    p.px(x + 2, base - 4, '#3a3a40'); p.px(x + 3, base - 3, '#3a3a40'); p.px(x + 9, base - 4, '#3a3a40'); p.px(x + 8, base - 3, '#3a3a40');
    p.rect(x, base - 17, 12, 10, wood);
    for (let i = 0; i < 12; i += 3) p.rect(x + i, base - 17, 1, 10, mix(wood, '#000000', 0.15));
    p.rect(x, base - 15, 12, 1, band); p.rect(x, base - 10, 12, 1, band);
    p.rect(x + 1, base - 19, 10, 2, '#5a3a26'); p.rect(x + 3, base - 21, 6, 2, '#5a3a26'); p.rect(x + 5, base - 22, 2, 1, '#5a3a26');
    if (snowy) { p.rect(x + 1, base - 20, 10, 1, '#ffffff'); p.rect(x + 3, base - 22, 6, 1, '#ffffff'); }
  }

  // The sign's tubes age: a sign may come with a dead letter, and every
  // minute or three one letter stutters for a moment, then settles, dead or
  // lit again — at most two dead at a time. A new name means new tubes.
  tickSign(text, t) {
    const letters = [...text].map((ch, i) => i).filter(i => text[i] !== ' ');
    let s = this.sign;
    if (!s || s.text !== text) {
      s = this.sign = { text, dead: new Set(), stutter: null, next: t + rand(60, 180) };
      if (chance(0.35)) s.dead.add(pick(letters));
    }
    if (!s.stutter && t >= s.next) s.stutter = { letter: pick(letters), until: t + rand(0.6, 1.5) };
    if (s.stutter && t >= s.stutter.until) {
      const { letter } = s.stutter;
      if (chance(0.5) && s.dead.size < 2) s.dead.add(letter);
      else s.dead.delete(letter);
      s.stutter = null;
      s.next = t + rand(60, 180);
    }
    return s;
  }

  // The place's name in neon on a frame, a word in each color, lit after
  // dark but for its dead or stuttering letters (see tickSign).
  drawSign(p, cx, base, night, sign, t) {
    const { text, dead, stutter } = sign;
    const w = textWidth(text) + 6, x = cx - Math.round(w / 2), top = base - 14;
    p.rect(x + 2, top + 8, 1, 6, '#3a3a40'); p.rect(x + w - 3, top + 8, 1, 6, '#3a3a40');
    p.rect(x, top, w, 9, '#2a2630');
    p.rect(x, top, w, 1, '#3a3640');
    const colors = ['#ff4fa3', '#4fe3ff'];
    p.emissive(() => {
      let word = 0;
      [...text].forEach((ch, i) => {
        if (ch === ' ') { word++; return; }
        const c = colors[word % 2];
        const flicker = stutter && stutter.letter === i && Math.sin(t * 37 + i) > 0;
        const lit = night && !dead.has(i) && !flicker;
        p.text(ch, x + 3 + i * FONT_W, top + 2, lit ? c : mix(c, '#3a3a40', 0.65));
      });
    });
    if (night) p.glow(0.12, () => p.rect(x - 2, top - 2, w + 4, 13, '#ff7ad0'));
  }

  drawAC(p, x, base, t) {
    p.rect(x, base - 7, 12, 7, '#b8bcc4');
    p.rect(x, base - 7, 12, 1, '#d8dce4');
    p.rect(x + 1, base - 6, 6, 5, '#5a5e66');
    // A fan blade turning behind the grille.
    const f = Math.floor(t * 10) % 2;
    p.rect(x + 2 + f, base - 5 + (1 - f), 4 - f * 2, 1 + f * 2, '#2a2c32');
    p.rect(x + 8, base - 5, 3, 1, '#7a7e86'); p.rect(x + 8, base - 3, 3, 1, '#7a7e86');
  }

  drawAntenna(p, x, base, night) {
    p.rect(x, base - 24, 1, 24, '#4a4a52');
    p.rect(x - 3, base - 16, 7, 1, '#4a4a52');
    p.rect(x - 2, base - 20, 5, 1, '#4a4a52');
    p.px(x - 1, base - 1, '#4a4a52'); p.px(x + 1, base - 1, '#4a4a52');
    // An aircraft warning light, on after dark.
    p.emissive(() => p.px(x, base - 25, night ? '#ff3a3a' : '#5a1a1a'));
    if (night) p.glow(0.25, () => p.rect(x - 2, base - 27, 5, 5, '#ff3a3a'));
  }

  drawPumpkin(p, x, base, night) {
    p.rect(x, base - 4, 7, 4, '#e8761c');
    p.rect(x + 1, base - 5, 5, 1, '#e8761c');
    p.rect(x + 2, base - 4, 1, 4, '#c85e10'); p.rect(x + 4, base - 4, 1, 4, '#c85e10');
    p.rect(x + 3, base - 7, 1, 2, '#4a7a2a');
    const face = night ? '#ffd23f' : '#7a3a08';
    p.emissive(() => {
      p.px(x + 1, base - 3, face); p.px(x + 5, base - 3, face);
      p.rect(x + 2, base - 2, 3, 1, face);
    });
    if (night) p.glow(0.18, () => p.rect(x - 2, base - 7, 11, 8, '#ffb020'));
  }

  // The building lost a floor and its roof drops away under the pigeons:
  // they all take off at once.
  scare() {
    for (const b of this.pigeons) if (b.state === 'perch') this.takeOff(b);
  }

  // A pigeon leaving flies off out and up until it's off the page.
  takeOff(b) {
    b.state = 'leave';
    b.vx = b.facing * 36;
    b.vy = -18;
  }

  // Pigeons land on the parapet, peck and shuffle about, and take off again.
  // One on the parapet keeps its place along it (`rx`, from the building's
  // left edge), so it rides the roof up when a floor is added.
  drawPigeons(p, L, scene, dt) {
    const { bx, by, bw } = L;
    const t = scene.t, rail = by - 9;
    if (this.pigeons.length < 3 && scene.light.day > 0.3 && chance(dt / 20)) {
      const from = chance(0.5) ? -1 : 1;
      this.pigeons.push({ x: from < 0 ? bx - 30 : bx + bw + 30, y: rail - 20, rx: rand(6, bw - 6), state: 'fly', facing: -from, peckAt: 0 });
    }
    for (const b of this.pigeons) {
      if (b.state === 'leave') {
        b.x += b.vx * dt;
        b.y += b.vy * dt;
        b.gone = b.x < -10 || b.x > scene.w + 10 || b.y < -10;
      } else if (b.state === 'fly') {
        // Flying in, it heads for its spot on the roof wherever the roof is.
        const dx = bx + b.rx - b.x, dy = rail - b.y;
        const d = Math.hypot(dx, dy) || 1, sp = 40 * dt;
        b.facing = Math.sign(dx) || b.facing;
        if (d <= sp) { b.state = 'perch'; b.until = t + rand(15, 60); }
        else { b.x += (dx / d) * sp; b.y += (dy / d) * sp; }
      } else {
        if (chance(dt / 3)) b.peckAt = t + 0.3;
        if (chance(dt / 6)) { b.rx += b.facing; if (chance(0.3)) b.facing *= -1; }
        if (t > b.until || scene.light.day < 0.2) this.takeOff(b);
      }
      if (b.state === 'perch') {
        b.x = bx + b.rx;
        b.y = rail;
      }
      const x = Math.round(b.x), y = Math.round(b.y), f = b.facing;
      const flying = b.state !== 'perch';
      const pecking = t < b.peckAt;
      p.rect(x - 2, y - 3, 4, 3, '#8a8f9a');
      p.rect(x + (f > 0 ? 1 : -2), y - 5 + (pecking ? 2 : 0), 2, 2, '#6a7080');
      p.px(x + (f > 0 ? 3 : -3), y - 4 + (pecking ? 2 : 0), '#e0a040');
      p.px(x - f * 3, y - 2, '#5a5e66');
      if (flying) { const up = Math.floor(t * 10) % 2; p.rect(x - 2, y - 4 - up * 2, 4, 1, '#b0b4be'); }
      else { p.px(x - 1, y, '#c07050'); p.px(x + 1, y, '#c07050'); }
    }
    this.pigeons = this.pigeons.filter(b => !b.gone);
  }
}
