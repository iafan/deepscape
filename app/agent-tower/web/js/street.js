// The street at the tower's foot: sidewalk and road, trees dressed for the
// season, and the traffic — cars, and now and then someone out walking
// (with an umbrella in the rain, and sometimes a dog).
import { mix, rand, chance, pick, hash } from './pixel.js';

// The street's rows down from the ground line: the sidewalk, then a curb,
// then the road, with a lane each way; a lane is where its cars' wheels rest.
const SIDEWALK = 6;
const ROAD_TOP = SIDEWALK + 1, ROAD_H = 18;
const FAR_LANE = ROAD_TOP + 8, NEAR_LANE = ROAD_TOP + 17;
const CAR_L = 30;
// Cars and people are drawn this many times their sprites' size, wheels and
// feet where they'd stand (see Painter.zoom).
const TRAFFIC_SCALE = 2;
const CAR_SPAN = CAR_L * TRAFFIC_SCALE;
// How far a car's headlight beam reaches ahead of it, in sprite pixels.
// A car comes on with its beam still off-screen, so the light drives in
// ahead of it rather than appearing at the edge all at once.
const BEAM_L = 24;
const BEAM_SPAN = BEAM_L * TRAFFIC_SCALE;
// Where the lit stretch of road starts, in sprite pixels ahead of the car.
const SPOT_NEAR = 9;

const CAR_COLORS = ['#d84a3a', '#3a7bd5', '#f2c94c', '#4caf7a', '#e8e4dc', '#2a2c34', '#8e6bd8'];
const COATS = ['#c0392b', '#2c6fb0', '#3f9a4a', '#8e44ad', '#d35400', '#34495e'];

// The season's tree colors, by month: blossom, summer green, autumn, bare.
function foliage(month) {
  if (month >= 2 && month <= 4) return { leaves: ['#6fbf5a', '#f7b3c8', '#5aa64a'], bare: false };
  if (month >= 5 && month <= 7) return { leaves: ['#3f9a4a', '#5cbf5a', '#2f7a3a'], bare: false };
  if (month === 8) return { leaves: ['#7aa83a', '#c8a83a', '#5a8a3a'], bare: false };
  if (month === 9) return { leaves: ['#e8761c', '#c84a2a', '#f2b33a'], bare: false, falling: true };
  if (month === 10) return { leaves: ['#a8642a', '#7a4a2a'], bare: false, sparse: true, falling: true };
  return { leaves: [], bare: true };
}

export class Street {
  constructor() {
    this.cars = [];
    this.walkers = [];
    this.leaves = [];
  }

  // Trees at fixed spots either side of the building.
  trees(L, w) {
    const left = [], right = [];
    for (let x = L.bx - 30; x > -20; x -= 46 + (hash(`l${x}`) % 20)) left.push(x);
    for (let x = L.bx + L.bw + 28; x < w + 20; x += 46 + (hash(`r${x}`) % 20)) right.push(x);
    return [...left, ...right];
  }

  // Behind the building's edge: the trees, which stand back from the curb.
  drawBack(p, L, scene, dt) {
    const { w, now, t } = scene;
    const season = foliage(now.getMonth());
    const trees = this.trees(L, w);
    for (const x of trees) this.drawTree(p, x, L.ground, season, scene);
    if (season.falling && trees.length && chance(dt * trees.length * (season.sparse ? 0.15 : 0.4))) {
      const x = pick(trees);
      this.leaves.push({ x: x + rand(-6, 6), y: L.ground - rand(14, 22), color: pick(season.leaves), phase: rand(0, 6) });
    }
    for (const leaf of this.leaves) {
      leaf.y += 7 * dt;
      leaf.x += Math.sin(t * 2 + leaf.phase) * 8 * dt - 2 * dt;
      p.px(Math.round(leaf.x), Math.round(leaf.y), leaf.color);
    }
    this.leaves = this.leaves.filter(l => l.y < L.ground + 3);
  }

  drawTree(p, x, ground, season, scene) {
    const trunk = '#5a3a26';
    p.rect(x, ground - 10, 2, 10, trunk);
    p.px(x - 1, ground - 1, trunk); p.px(x + 2, ground - 1, trunk);
    const snowy = scene.weather.kind === 'snow';
    if (season.bare) {
      p.rect(x - 3, ground - 14, 1, 5, trunk); p.rect(x - 2, ground - 10, 2, 1, trunk);
      p.rect(x + 4, ground - 16, 1, 6, trunk); p.rect(x + 2, ground - 11, 2, 1, trunk);
      p.rect(x, ground - 18, 1, 8, trunk);
      if (snowy) { p.px(x - 3, ground - 15, '#ffffff'); p.px(x + 4, ground - 17, '#ffffff'); p.px(x, ground - 19, '#ffffff'); }
      return;
    }
    const [a, b, c] = season.leaves;
    const sway = Math.sin(scene.t * 0.7 + x) > 0.7 ? 1 : 0;
    p.rect(x - 6 + sway, ground - 20, 14, 9, a);
    p.rect(x - 4 + sway, ground - 23, 10, 3, a);
    p.rect(x - 7 + sway, ground - 17, 16, 5, a);
    if (!season.sparse) {
      p.dither(x - 6 + sway, ground - 14, 14, 3, c || a);
      p.rect(x - 3 + sway, ground - 22, 4, 2, b);
      p.rect(x + 2 + sway, ground - 19, 3, 2, b);
      p.px(x - 5 + sway, ground - 18, b);
    }
  }

  drawGround(p, L, scene, dt) {
    const { w, h, weather, t } = scene;
    const g = L.ground;
    const snowy = weather.kind === 'snow', wet = weather.kind === 'rain';
    // Sidewalk, curb, road, the far verge.
    p.rect(0, g, w, SIDEWALK, snowy ? '#e8ecf2' : '#b8b2a6');
    p.rect(0, g, w, 1, snowy ? '#ffffff' : '#ccc6ba');
    if (!snowy) for (let x = L.bx % 12; x < w; x += 12) p.rect(x, g + 1, 1, SIDEWALK - 1, '#a8a296');
    p.rect(0, g + SIDEWALK, w, 1, '#8d877c');
    p.rect(0, g + ROAD_TOP, w, ROAD_H, wet ? '#2e3038' : '#3b3d45');
    p.rect(0, g + ROAD_TOP + ROAD_H, w, Math.max(0, h - g - ROAD_TOP - ROAD_H), snowy ? '#e8ecf2' : '#56604a');
    if (wet) {
      for (let x = 12; x < w; x += 57) {
        p.rect(x, g + 3, 10, 1, '#5a6a8a');
        if (Math.floor(t * 3 + x) % 4 === 0) p.px(x + 4, g + 2, '#a9c4ee');
      }
    }

    // A fire hydrant by the door.
    const hx = L.bx - 9, hy = g + 2;
    p.rect(hx, hy - 7, 5, 7, '#d0352a');
    p.rect(hx - 1, hy - 5, 7, 2, '#d0352a');
    p.rect(hx + 1, hy - 8, 3, 1, '#a82820');
    p.rect(hx, hy - 7, 1, 7, '#e85a4a');

    this.drawWalkers(p, L, scene, dt);
    this.drawCars(p, L, scene, dt);
  }

  drawCars(p, L, scene, dt) {
    const { w, light, t } = scene;
    if (this.cars.length < 3 && chance(dt / 14)) {
      const dir = chance(0.5) ? 1 : -1;
      this.cars.push({ dir, x: dir > 0 ? -CAR_SPAN - BEAM_SPAN - 10 : w + BEAM_SPAN + 10, speed: rand(30, 50) * TRAFFIC_SCALE, color: pick(CAR_COLORS), kind: chance(0.15) ? 'van' : 'car' });
    }
    const night = light.day < 0.5;
    // The far lane first, so the near one passes in front of it.
    for (const car of [...this.cars].sort((a, b) => a.dir - b.dir)) {
      car.x += car.dir * car.speed * dt;
      const y = L.ground + (car.dir > 0 ? NEAR_LANE : FAR_LANE);
      const x = Math.round(car.x), f = car.dir;
      p.zoom(TRAFFIC_SCALE, x, y, () => {
        const front = f > 0 ? x + CAR_L - 1 : x, back = f > 0 ? x : x + CAR_L - 1;
        const shade = mix(car.color, '#000000', 0.25), shine = mix(car.color, '#ffffff', 0.3);
        const glass = '#9ad0f0';
        if (car.kind === 'van') {
          p.rect(x, y - 15, CAR_L, 12, car.color);
          p.rect(x, y - 15, CAR_L, 1, shine);
          p.rect(f > 0 ? x + CAR_L - 7 : x + 2, y - 13, 5, 5, glass);
          p.rect(f > 0 ? x + 4 : x + 13, y - 13, 13, 4, glass);
        } else {
          // The cabin sits back from the hood.
          const cab = f > 0 ? x + 6 : x + 9;
          p.rect(cab + 1, y - 13, 13, 1, car.color);
          p.rect(cab, y - 12, 15, 4, car.color);
          p.rect(cab + 2, y - 11, 5, 3, glass); p.rect(cab + 8, y - 11, 5, 3, glass);
          p.rect(x, y - 8, CAR_L, 5, car.color);
          p.rect(x, y - 8, CAR_L, 1, shine);
        }
        p.rect(x, y - 3, CAR_L, 1, shade);
        // Wheels, a spoke turning.
        const turn = Math.floor(t * 10) % 2;
        for (const wx of [x + 4, x + CAR_L - 10]) {
          p.rect(wx, y - 4, 6, 4, '#1a1a1e'); p.rect(wx + 1, y - 5, 4, 1, '#1a1a1e');
          p.rect(wx + 2 + turn, y - 3, 1, 2, '#6a6a72');
        }
        p.emissive(() => {
          p.rect(front, y - 7, 1, 2, night ? '#fff6c8' : '#e8e4c8');
          p.rect(back, y - 7, 1, 2, night ? '#ff3a3a' : '#a03a3a');
        });
        if (night) {
          // Dipped: the beam lights a stretch of road ahead, from SPOT_NEAR
          // to BEAM_L, and is the triangle between the lamp and that stretch
          // — bounded by the lines from the lamp to its two ends, so it
          // narrows to a point at the far end. The lit stretch of road
          // itself glows a little brighter.
          // The road is the row the wheels' bottoms rest on.
          const lamp = y - 6.5, road = y - 1;
          const ahead = i => (f > 0 ? front + 1 + i : front - 1 - i);
          p.glow(0.16, () => {
            for (let i = 0; i < BEAM_L; i++) {
              const top = Math.round(lamp + ((road - lamp) * i) / BEAM_L);
              const bottom = Math.min(road, Math.round(lamp + ((road - lamp) * i) / SPOT_NEAR)) + 1;
              p.rect(ahead(i), top, 1, bottom - top, '#fff0b0');
            }
          });
          p.glow(0.1, () => {
            for (let i = SPOT_NEAR; i < BEAM_L; i++) p.px(ahead(i), road, '#fff0b0');
          });
        }
      });
    }
    // A car is gone once it has passed the edge it drives toward.
    this.cars = this.cars.filter(c => (c.dir > 0 ? c.x < w + 20 : c.x > -CAR_SPAN - 20));
  }

  drawWalkers(p, L, scene, dt) {
    const { w, weather } = scene;
    if (this.walkers.length < 2 && chance(dt / 22)) {
      const dir = chance(0.5) ? 1 : -1;
      this.walkers.push({
        dir, x: dir > 0 ? -40 : w + 40, speed: rand(8, 13) * TRAFFIC_SCALE, dist: rand(0, STRIDE), coat: pick(COATS),
        skin: pick(['#f1c8a0', '#d9a07a', '#a8714a', '#7a4a2a']), hair: pick(['#2a1a10', '#5a3a20', '#c8a060', '#8a8a8a']),
        pants: pick(['#2a2c34', '#3a4a6a', '#5a4a3a']), dog: chance(0.3), dogFur: pick(['#8a5a3a', '#e8e0d0', '#2a2a2a', '#c89a5a']),
        umbrella: pick(['#d84a3a', '#3a7bd5', '#f2c94c', '#2a2c34']),
      });
    }
    // People walk along the sidewalk, seen side on. They're drawn on one
    // grid of TRAFFIC_SCALE-sized pixels across the scene (zoomed about its
    // left edge), so a planted foot keeps its place exactly while the body
    // moves on.
    const y = L.ground + SIDEWALK - 1;
    const S = TRAFFIC_SCALE, toSprite = v => Math.round(v / S);
    for (const wk of this.walkers) {
      wk.x += wk.dir * wk.speed * dt;
      wk.dist += wk.speed * dt;
      const f = wk.dir, bx = toSprite(wk.x);
      // Where each foot is, in art pixels ahead of the hip, and whether it's
      // lifted (see gait). The far leg is half a stride behind the near one.
      const near = gait(wk.dist, STRIDE), far = gait(wk.dist + STRIDE / 2, STRIDE);
      const foot = g => ({ x: toSprite(wk.x + f * g.ahead), lift: g.lift });
      const nearFoot = foot(near), farFoot = foot(far);
      // An arm swings against the leg on its own side: back as the leg
      // reaches forward.
      const swing = g => f * Math.round((-g.ahead / (STRIDE / 4)) * 1.5);
      p.zoom(S, 0, y, () => {
        const shade = mix(wk.coat, '#000000', 0.25);
        // The far arm and leg, behind the body and darker.
        drawLeg(p, bx, farFoot, y, f, mix(wk.pants, '#000000', 0.3));
        p.rect(bx + swing(far), y - 8, 1, 3, shade);
        p.rect(bx - 1, y - 9, 3, 5, wk.coat);
        drawLeg(p, bx, nearFoot, y, f, wk.pants);
        // Head in profile: hair over the top and the back, an eye and a nose
        // to the front.
        p.rect(bx - 1, y - 13, 3, 4, wk.skin);
        p.rect(bx - 1, y - 13, 3, 1, wk.hair);
        p.px(bx - f, y - 12, wk.hair);
        p.px(bx + f, y - 12, '#2a1a10');
        p.px(bx + 2 * f, y - 11, wk.skin);
        const arm = swing(near);
        p.rect(bx + arm, y - 8, 1, 3, shade);
        p.px(bx + arm, y - 5, wk.skin);
        if (weather.kind === 'rain' || weather.kind === 'snow') {
          p.rect(bx + f, y - 17, 1, 9, '#2a2c34');
          p.rect(bx + f - 5, y - 18, 11, 1, wk.umbrella); p.rect(bx + f - 4, y - 19, 9, 1, wk.umbrella); p.rect(bx + f - 2, y - 20, 5, 1, wk.umbrella);
        }
        if (wk.dog) drawDog(p, bx - 2 - f * 11, y, f, wk, bx, toSprite);
      });
    }
    this.walkers = this.walkers.filter(wk => wk.x > -60 && wk.x < w + 60);
  }
}

// A walker's stride: the art pixels walked in one cycle of both legs. A
// dog's is half as long, so its legs go twice as fast to keep up.
const STRIDE = 16;
const DOG_STRIDE = STRIDE / 2;

// Where a foot is at `dist` along a walk of `stride`: planted for half the
// stride, landing a quarter stride ahead of the hip and lifting the same
// behind — sliding back relative to the hip exactly as fast as the hip moves
// on, so it stays put on the ground; lifted, it swings forward clear of the
// ground the whole way, as a foot moving along the ground would read as
// sliding.
function gait(dist, stride) {
  const reach = stride / 4;
  const phase = (((dist / stride) % 1) + 1) % 1;
  if (phase < 0.5) return { ahead: reach - (phase / 0.5) * 2 * reach, lift: 0 };
  const swing = (phase - 0.5) * 2;
  return { ahead: -reach + swing * 2 * reach, lift: 1 };
}

// A leg from the hip down to its foot, and under it a shoe: the heel right
// below the leg's end, the toe a pixel ahead the way the walker faces. The
// shoe has a row of its own, so on a leg slanting back the toe can't land
// under the leg and read as the foot turned round.
function drawLeg(p, hx, foot, y, f, color) {
  const sole = y - 1 - foot.lift, top = y - 4, bottom = sole - 1;
  for (let row = top; row <= bottom; row++) {
    const at = bottom === top ? 1 : (row - top) / (bottom - top);
    p.px(Math.round(hx + (foot.x - hx) * at), row, color);
  }
  p.px(foot.x, sole, '#1a1a1e');
  p.px(foot.x + f, sole, '#1a1a1e');
}

// A dog trotting a leash's length behind its walker: diagonal pairs of legs
// step together, each paw planted like a walker's foot (see gait), on the
// same grid of sprite pixels.
function drawDog(p, dx, y, f, wk, bx, toSprite) {
  const head = f > 0 ? dx + 6 : dx - 2;
  p.rect(dx, y - 5, 7, 3, wk.dogFur);
  p.rect(head, y - 7, 3, 3, wk.dogFur);
  p.px(f > 0 ? head + 2 : head, y - 6, '#1a1a1a');
  p.px(f > 0 ? head : head + 2, y - 8, wk.dogFur);
  // The tail wags once a stride.
  const wag = Math.floor((wk.dist / DOG_STRIDE) * 2) % 2;
  p.px(f > 0 ? dx - 1 : dx + 7, y - 6 - wag, wk.dogFur);
  const leg = mix(wk.dogFur, '#000000', 0.3);
  [dx, dx + 2, dx + 4, dx + 6].forEach((hx, i) => {
    const g = gait(wk.dist + (i % 2) * (DOG_STRIDE / 2), DOG_STRIDE);
    // The hip's place in art pixels, unrounded, so a planted paw's stays put.
    const paw = toSprite(wk.x + (hx - bx) * TRAFFIC_SCALE + f * g.ahead);
    if (g.lift) p.px(paw, y - 2, leg);
    else { p.px(hx, y - 2, leg); p.px(paw, y - 1, leg); }
  });
  p.alpha(0.6, () => {
    // From the dog's head to the walker's hand.
    const from = head + 1, to = bx - f;
    for (let i = 1; i < 6; i++) p.px(Math.round(from + ((to - from) * i) / 6), y - 8 + Math.round(Math.sin((i / 6) * Math.PI)), '#2a2c34');
  });
}
