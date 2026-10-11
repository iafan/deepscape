// Small short-lived effects in a room — confetti, Zs, sweat, smoke, steam,
// hearts, notes, water, dropped popcorn — in room coordinates.
import { rand, pick } from './pixel.js';

const CONFETTI = ['#ff5c8a', '#ffd166', '#5ad1ff', '#7ee081', '#b48cff'];

export class Particles {
  constructor() {
    this.list = [];
  }

  add(kind, x, y, opts = {}) {
    if (this.list.length > 160) return;
    const p = { kind, x, y, vx: 0, vy: 0, age: 0, life: 1, ...opts };
    switch (kind) {
      case 'confetti':
        p.vx = rand(-30, 30); p.vy = rand(-55, -25); p.life = rand(1.2, 2); p.color = pick(CONFETTI);
        break;
      case 'z':
        p.vx = rand(3, 7); p.vy = -6; p.life = 2.6;
        break;
      case 'sweat':
        p.vx = rand(-14, 14); p.vy = rand(-20, -12); p.life = 0.7;
        break;
      case 'smoke':
        p.vx = rand(-2, 2); p.vy = rand(-7, -4); p.life = rand(1.8, 2.6);
        break;
      case 'steam':
        p.vy = -4; p.life = 1.4; p.phase = rand(0, 6);
        break;
      case 'heart':
        p.vx = rand(-3, 3); p.vy = -8; p.life = 1.6;
        break;
      case 'note':
        p.vx = rand(-4, 4); p.vy = -7; p.life = 1.8; p.phase = rand(0, 6); p.color = pick(['#7a4fd8', '#d84f9a', '#2f8fd8']);
        break;
      case 'drop':
        p.vx = rand(2, 6); p.vy = rand(0, 4); p.life = 0.6;
        break;
      case 'spark':
        p.vx = rand(-6, 6); p.vy = rand(-14, -8); p.life = 0.25;
        break;
      case 'paper':
        p.life = 0.9; p.cx = x; p.cy = y;
        break;
      case 'popcorn':
        p.vx = rand(-8, 4); p.vy = rand(-10, -4); p.life = 1.2;
        break;
    }
    this.list.push(p);
  }

  update(dt) {
    for (const p of this.list) {
      p.age += dt;
      switch (p.kind) {
        case 'confetti': p.vy += 60 * dt; p.vx *= 0.97; break;
        case 'sweat': case 'drop': case 'popcorn': p.vy += 70 * dt; break;
        case 'smoke': p.vx += rand(-4, 4) * dt; break;
      }
      if (p.kind === 'paper') {
        // A crumpled page arcing from (x, y) into the bin at (tx, ty).
        const f = Math.min(1, p.age / p.life);
        p.cx = p.x + (p.tx - p.x) * f;
        p.cy = p.y + (p.ty - p.y) * f - Math.sin(Math.PI * f) * 10;
      } else {
        p.x += p.vx * dt;
        p.y += p.vy * dt;
      }
    }
    this.list = this.list.filter(p => p.age < p.life && p.y < 40);
  }

  draw(painter, t) {
    for (const p of this.list) {
      const x = Math.round(p.kind === 'paper' ? p.cx : p.x), y = Math.round(p.kind === 'paper' ? p.cy : p.y);
      const fade = 1 - p.age / p.life;
      switch (p.kind) {
        case 'confetti':
          painter.emissive(() => painter.rect(x, y, Math.sin(t * 20 + p.vx) > 0 ? 2 : 1, 1, p.color));
          break;
        case 'z':
          painter.alpha(Math.min(1, fade * 2), () => painter.emissive(() => {
            const s = p.age > 1.2 ? 1 : 0; // grows as it rises
            painter.rect(x, y, 3 + s, 1, '#c9d2ff');
            painter.px(x + 1 + s, y + 1, '#c9d2ff');
            painter.rect(x, y + 2, 3 + s, 1, '#c9d2ff');
          }));
          break;
        case 'sweat':
          painter.px(x, y, '#7fc4ff');
          break;
        case 'smoke':
          painter.alpha(fade * 0.8, () => painter.rect(x, y, p.age > 1 ? 3 : 2, p.age > 1 ? 3 : 2, '#8e8e98'));
          break;
        case 'steam':
          painter.alpha(fade * 0.7, () => painter.emissive(() => painter.px(x + Math.round(Math.sin(t * 4 + p.phase)), y, '#f4f4f8')));
          break;
        case 'heart':
          painter.alpha(fade, () => painter.emissive(() => {
            painter.px(x, y, '#ff5c7a'); painter.px(x + 2, y, '#ff5c7a');
            painter.rect(x, y + 1, 3, 1, '#ff5c7a'); painter.px(x + 1, y + 2, '#ff5c7a');
          }));
          break;
        case 'note':
          painter.alpha(fade, () => painter.emissive(() => {
            const nx = x + Math.round(Math.sin(t * 3 + p.phase) * 1.5);
            painter.rect(nx, y + 2, 2, 1, p.color); painter.rect(nx + 1, y - 1, 1, 3, p.color); painter.px(nx + 2, y - 1, p.color);
          }));
          break;
        case 'drop':
          painter.px(x, y, '#6fb6ff');
          break;
        case 'spark':
          painter.emissive(() => painter.px(x, y, '#ffffff'));
          break;
        case 'paper':
          painter.rect(x, y, 2, 2, '#f1ece2');
          break;
        case 'popcorn':
          painter.px(x, y, '#fff4d6');
          break;
      }
    }
  }
}
