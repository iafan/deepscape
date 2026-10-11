// One floor's room, seen through its missing front wall: the furniture, the
// monitor's screen, the lamp — and, between the furniture behind and in front
// of it, the tenant and any visiting cat. Room coordinates run 0…ROOM_W across
// and 0…ROOM_H down; feet stand on FLOOR_Y.
import { mix, rgb, rng, hash, clamp } from './pixel.js';
import { ROOM_W, ROOM_H, FLOOR_Y } from './layout.js';
import { roomTint } from './sky.js';
import { drawHeadphones } from './sprites.js';
import { BED_Y, PLANT_SPOTS } from './agent.js';
import {
  drawPoster, drawClock, drawWallPiece, drawCorner, drawRug, drawFairyLights, drawNeonStrips,
  drawHangingPlant, drawSillPlant, drawPlush,
} from './decor.js';

// How far the room's colors wash toward its wall color (see Painter.setFade).
const BACKDROP_FADE = 0.5;

// The furniture's wood. A room's floor is its own (Tenant.style.floor).
const WOOD = '#a8754a', WOOD_LIGHT = '#c08a5a', WOOD_DARK = '#7a5236';

// Draws `room` (its top-left at room.x, room.y) with its tenant, if any.
export function drawRoom(p, room, tenant, cat, scene) {
  const t = scene.t;
  const lamp = tenant && !tenant.gone ? tenant.lampLevel : 0;
  const lighting = tenant ? tenant.style.light : 'ceiling';
  p.setTint(roomTint(scene.light, lamp, lighting));
  p.at(room.x, room.y, () => {
    const vacant = !tenant || tenant.gone;
    const style = vacant ? VACANT_STYLE : tenant.style;
    const props = vacant ? NO_PROPS : tenant.props;
    // The room is a backdrop: washed toward its wall color, so the tenant
    // and the cat, drawn vivid, stand out from the furniture.
    p.setFade(style.wall, BACKDROP_FADE);

    // What's in the room, and where, is the tenant's taste (personality.js);
    // only the trophy shelf and the bin are in every room, as they keep score.
    drawWall(p, style);
    if (style.rug) drawRug(p, style.rug);
    drawWindow(p, scene, props.curtains, style);
    if (vacant || lighting === 'ceiling' || lighting === 'bright') drawLamp(p, vacant ? 0 : lamp);
    if (!vacant && lighting === 'cozy') drawSconce(p, lamp);
    if (vacant) {
      drawVacancy(p);
    } else {
      const touches = style.touches;
      if (touches.sillPlant) drawSillPlant(p);
      if (style.wallPiece) p.at(style.wallShift, 0, () => drawWallPiece(p, style.wallPiece, lamp));
      if (style.poster) drawPoster(p, style.poster);
      if (style.clock) drawClock(p, style.clock, scene.now);
      drawShelf(p, props.trophies);
      drawBin(p, tenant.data.errors || 0, tenant.key);
      if (style.corner) drawCorner(p, style.corner);
      const spot = tenant.plantSpot;
      if (spot) p.at(spot.x - PLANT_AT.x, spot.base - PLANT_AT.base, () => drawPlant(p, style.plant, tenant.plant, t));
      if (touches.hangingPlant) drawHangingPlant(p, t);
      if (touches.fairyLights) drawFairyLights(p, lamp);
      if (touches.neonStrips) drawNeonStrips(p, lamp);
    }
    drawDoor(p, props.doorOpen, !vacant && tenant.state === 'blocked');
    if (!vacant) drawBed(p, style, props.inBed);
    if (!vacant && style.touches.plush) drawPlush(p);
    if (!vacant && props.popcorn) drawPopcorn(p);
    if (!vacant && !props.dumbbellHeld) drawDumbbell(p);
    if (!vacant) drawDesk(p, tenant, props, t, true);

    if (cat && cat.behind) p.vivid(() => cat.draw(p, t));
    if (!vacant) p.vivid(() => tenant.draw(p, t));
    if (!vacant && props.inBed) drawBlanket(p, style);
    if (!vacant) drawDesk(p, tenant, props, t, false);
    if (cat && !cat.behind) p.vivid(() => cat.draw(p, t));
    if (!vacant) p.vivid(() => tenant.drawOverlay(p, t));
    p.setFade(null);

    if (!vacant) drawLampLight(p, tenant, lamp);
    if (!vacant) drawScreenLight(p, tenant, scene, t);
  });
  p.setTint(null);
}

const VACANT_STYLE = {
  wall: '#c9c2b2', pattern: 'plain', window: 'curtains', curtain: '#9a8f7a', vacant: true,
  floor: { base: '#9a8a74', light: '#ac9c84', dark: '#7a6a54' },
};
const NO_PROPS = { trophies: 0 };

function drawWall(p, style) {
  const wall = style.wall;
  // Patterns are a shade darker than the wall, or lighter on a dark one.
  const [r, g, b] = rgb(wall);
  const dark = r + g + b < 330;
  const ink = dark ? mix(wall, '#ffffff', 0.08) : mix(wall, '#000000', 0.07);
  p.rect(0, 0, ROOM_W, FLOOR_Y, wall);
  switch (style.pattern) {
    case 'stripes':
      for (let x = 2; x < ROOM_W; x += 6) p.rect(x, 0, 2, FLOOR_Y - 2, ink);
      break;
    case 'dots':
      for (let y = 3; y < FLOOR_Y - 3; y += 5) for (let x = (y % 2) * 3 + 1; x < ROOM_W; x += 6) p.px(x, y, ink);
      break;
    case 'diamonds':
      for (let y = 4; y < FLOOR_Y - 3; y += 8) for (let x = 3 + (y % 16 ? 4 : 0); x < ROOM_W; x += 8) {
        p.px(x, y - 1, ink); p.px(x - 1, y, ink); p.px(x + 1, y, ink); p.px(x, y + 1, ink);
      }
      break;
    case 'hearts':
      for (let y = 4; y < FLOOR_Y - 6; y += 8) for (let x = 4 + (y % 16 ? 6 : 0); x < ROOM_W; x += 12) {
        const c = mix(wall, '#ff5c8a', 0.25);
        p.px(x, y, c); p.px(x + 2, y, c); p.rect(x, y + 1, 3, 1, c); p.px(x + 1, y + 2, c);
      }
      break;
    case 'grid': {
      const c = mix(wall, '#ff4fd8', 0.16);
      for (let x = 4; x < ROOM_W; x += 8) p.rect(x, 0, 1, FLOOR_Y - 2, c);
      for (let y = 6; y < FLOOR_Y - 2; y += 8) p.rect(0, y, ROOM_W, 1, c);
      break;
    }
    case 'stars':
      for (let i = 0; i < 46; i++) {
        const x = (i * 37 + 11) % ROOM_W, y = 3 + ((i * 23) % (FLOOR_Y - 8));
        p.px(x, y, i % 5 ? mix(wall, '#c8d0ff', 0.35) : '#e8ecff');
      }
      break;
    case 'checker':
      // A racing-flag band across the wall.
      for (let x = 0; x < ROOM_W; x += 2) {
        const odd = (x / 2) % 2;
        p.rect(x, 22, 2, 1, odd ? '#1a1a1e' : '#f4f4f0');
        p.rect(x, 23, 2, 1, odd ? '#f4f4f0' : '#1a1a1e');
      }
      break;
    case 'wainscot': {
      const panel = mix(wall, '#000000', 0.18);
      p.rect(0, 21, ROOM_W, FLOOR_Y - 23, panel);
      p.rect(0, 21, ROOM_W, 1, mix(wall, '#000000', 0.32));
      for (let x = 6; x < ROOM_W; x += 12) p.rect(x, 23, 1, FLOOR_Y - 27, mix(panel, '#000000', 0.15));
      break;
    }
  }
  if (style.vacant) {
    // Paler squares where pictures used to hang.
    p.rect(24, 8, 10, 8, mix(wall, '#ffffff', 0.12));
    p.rect(90, 6, 7, 7, mix(wall, '#ffffff', 0.12));
  }
  // The ceiling's shadow and the baseboard.
  p.rect(0, 0, ROOM_W, 1, mix(wall, '#000000', 0.3));
  p.rect(0, 1, ROOM_W, 1, mix(wall, '#000000', 0.15));
  p.rect(0, FLOOR_Y - 2, ROOM_W, 2, mix(wall, '#000000', 0.32));
  // The floor.
  const floor = style.floor;
  p.rect(0, FLOOR_Y, ROOM_W, ROOM_H - FLOOR_Y, floor.base);
  p.rect(0, FLOOR_Y, ROOM_W, 1, floor.light);
  for (let x = 7; x < ROOM_W; x += 14) p.px(x, FLOOR_Y + 1, floor.dark);
  for (let x = 0; x < ROOM_W; x += 14) p.px(x, FLOOR_Y + 2, floor.dark);
}

// The window on the back wall shows the same sky as outside. It's dressed
// as the room likes (style.window): curtains, curtains under a frilled
// valance, blinds, or nothing; `closed` draws them for the night.
function drawWindow(p, scene, closed, style) {
  const curtain = style.curtain;
  const x = 47, y = 6, w = 23, h = 14;
  const [top, bottom] = scene.skyColors;
  p.emissive(() => {
    p.alpha(clamp(0.35 + scene.light.day, 0.35, 1), () => {
      p.rect(x + 1, y + 1, w - 2, (h - 2) / 2, top);
      p.rect(x + 1, y + 1 + (h - 2) / 2, w - 2, (h - 2) / 2, bottom);
    });
    if (scene.weather.kind === 'rain') {
      for (let i = 0; i < 5; i++) {
        const ry = y + 1 + ((Math.floor(scene.t * 30) + i * 7) % (h - 3));
        p.rect(x + 2 + i * 4, ry, 1, 2, '#a9c4ee');
      }
    } else if (scene.weather.kind === 'snow') {
      for (let i = 0; i < 5; i++) p.px(x + 2 + i * 4, y + 1 + ((Math.floor(scene.t * 6) + i * 5) % (h - 2)), '#ffffff');
    }
  });
  const frame = '#efe8d8';
  p.rect(x, y, w, 1, frame); p.rect(x, y + h - 1, w, 1, frame);
  p.rect(x, y, 1, h, frame); p.rect(x + w - 1, y, 1, h, frame);
  p.rect(x + Math.floor(w / 2), y, 1, h, frame); p.rect(x, y + Math.floor(h / 2), w, 1, frame);
  p.rect(x - 1, y + h, w + 2, 1, '#d8cfbc'); // sill
  if (style.window === 'bare') return;
  if (style.window === 'blinds') {
    // Slats across the glass, open in the day and shut for the night.
    p.rect(x - 1, y - 1, w + 2, 1, '#8a8f99');
    for (let sy = y + 1; sy < y + h - 1; sy += closed ? 1 : 2) p.rect(x + 1, sy, w - 2, 1, closed ? '#c8ccd4' : '#d8dce4');
    return;
  }
  // Curtains on a rod: bunched at the sides, or drawn for the night.
  p.rect(x - 4, y - 2, w + 8, 1, '#6b5a48');
  const shade = mix(curtain, '#000000', 0.25);
  if (closed) {
    p.rect(x - 3, y - 1, w + 6, h + 2, curtain);
    for (let i = x - 1; i < x + w + 3; i += 3) p.rect(i, y - 1, 1, h + 2, shade);
  } else {
    p.rect(x - 3, y - 1, 3, h + 3, curtain); p.px(x - 2, y + 4, shade);
    p.rect(x + w, y - 1, 3, h + 3, curtain); p.px(x + w + 1, y + 4, shade);
  }
  if (style.window === 'frills') {
    p.rect(x - 3, y - 1, w + 6, 2, curtain);
    for (let i = x - 3; i < x + w + 3; i += 3) p.px(i + 1, y + 1, curtain);
  }
}

// The ceiling lamp, its bulb as bright as `level` (0…1).
function drawLamp(p, level) {
  p.rect(58, 0, 1, 3, '#3a3a46');
  p.rect(55, 3, 7, 2, '#3a3a46');
  p.rect(56, 3, 5, 1, '#55556a');
  p.emissive(() => p.rect(57, 5, 3, 1, mix('#6a6a72', '#fff2b8', level)));
}

// A wall sconce over the bed, for rooms lit cozily.
const SCONCE = { x: 36, y: 15 };
function drawSconce(p, level) {
  const { x, y } = SCONCE;
  p.rect(x, y + 3, 1, 2, '#5a4a3a');
  p.rect(x - 2, y, 5, 3, '#e8c890');
  p.emissive(() => p.rect(x - 1, y + 3, 3, 1, mix('#7a6a5a', '#ffd890', level)));
}

// A desk lamp, standing where other rooms keep the rubber duck: base, arm,
// and a shade leaning over the desk.
function drawDeskLamp(p, x, level) {
  p.rect(x - 1, 25, 4, 1, '#3a3a46');
  p.rect(x + 1, 20, 1, 5, '#4a4a56');
  p.px(x, 19, '#4a4a56');
  p.rect(x - 4, 17, 5, 2, '#2f6f5a');
  p.emissive(() => p.rect(x - 3, 19, 3, 1, mix('#6a6a72', '#fff0b8', level)));
}

// Where the duck, or the desk lamp in its place, stands on each desk.
const DUCK_X = { front: 86, back: 104 };

// The lamp's own light on what's around it, as bright as `level`: a cone
// down from the ceiling lamp, a halo around the sconce, a pool under the
// desk lamp.
function drawLampLight(p, tenant, level) {
  if (level < 0.02) return;
  switch (tenant.style.light) {
    case 'ceiling':
    case 'bright': {
      const color = tenant.style.light === 'bright' ? '#eef4ff' : '#ffe6a8';
      const spread = tenant.style.light === 'bright' ? 6 : 4;
      p.glow(0.08 * level, () => {
        for (let y = 6, w = 6; y < FLOOR_Y; y += 3, w += spread) p.rect(58 - w / 2, y, w, 3, color);
      });
      break;
    }
    case 'cozy':
      p.glow(0.09 * level, () => {
        for (const [w, h] of [[10, 6], [22, 14], [36, 24]]) p.rect(SCONCE.x - w / 2, SCONCE.y + 2 - h / 2, w, h, '#ffb860');
      });
      break;
    case 'desk': {
      const x = DUCK_X[tenant.style.desk] - 2;
      p.glow(0.16 * level, () => {
        for (let y = 20, w = 4; y < 27; y++, w += 2) p.rect(x - w / 2, y, w, 1, '#ffd890');
      });
      p.glow(0.05 * level, () => p.rect(x - 16, 14, 32, 14, '#ffc870'));
      break;
    }
  }
}

// The light a screen casts on the agent (Tenant.screenLight), plainer the
// brighter the day. The TV stands in the room's missing front wall, so its
// light falls on the agent's face and the floor before the bed, flickering
// with the show; a phone lights the face over it.
function drawScreenLight(p, tenant, scene, t) {
  const light = tenant.screenLight;
  if (!light) return;
  const dark = 1 - 0.7 * scene.light.day;
  const x = Math.round(tenant.x), top = tenant.headY(); // the top of its body
  if (light.kind === 'tv') {
    const level = dark * (0.85 + 0.15 * Math.sin(t * 13) * Math.sin(t * 5.1));
    p.glow(0.07 * level, () => {
      p.rect(x - 22, top - 4, 44, ROOM_H - top + 4, light.color);
      p.rect(x - 14, top, 28, ROOM_H - top, light.color);
    });
    p.glow(0.12 * level, () => p.rect(x - 8, top, 16, BED_Y - top + 6, light.color));
  } else {
    p.glow(0.14 * dark, () => {
      p.rect(x + 1, top, 10, 8, '#a8c8ff');
      p.rect(x + 4, top + 1, 6, 5, '#a8c8ff');
    });
  }
}

// A striped tub of popcorn on the bed, beside an agent watching TV.
function drawPopcorn(p) {
  const x = 25, y = BED_Y - 4;
  p.rect(x + 1, y, 4, 1, '#fff4d6'); p.px(x + 2, y - 1, '#fff4d6'); p.px(x + 4, y, '#f2d27a');
  p.rect(x, y + 1, 6, 2, '#e04848'); p.rect(x + 1, y + 3, 4, 1, '#e04848');
  for (const sx of [x + 1, x + 3]) p.rect(sx, y + 1, 1, 2, '#fbf7ee');
  p.px(x + 2, y + 3, '#fbf7ee');
}

// A trophy for each finished job.
function drawShelf(p, count) {
  p.rect(1, 10, 14, 1, WOOD_DARK);
  p.px(2, 11, WOOD_DARK); p.px(13, 11, WOOD_DARK);
  const shown = Math.min(count, 3);
  for (let i = 0; i < shown; i++) {
    const x = 2 + i * 4;
    p.rect(x, 6, 3, 2, '#f5c542'); p.px(x + 1, 8, '#d4a52a'); p.rect(x, 9, 3, 1, '#8a6a2a');
    p.px(x, 6, '#fff0a8');
  }
  if (count > 3) p.text(String(count), 15, 5, '#8a6a2a');
}

function drawDoor(p, open, beacon) {
  const x = 2, y = 12, w = 12, h = FLOOR_Y - 12;
  p.rect(x - 1, y - 1, w + 2, h + 1, '#5a3d27');
  if (open) {
    p.rect(x, y, w, h, '#1d1622');
    p.emissive(() => p.alpha(0.35, () => p.rect(x + 1, y + 1, w - 2, h - 1, '#ffe6a8')));
    p.rect(x + w - 2, y, 2, h, '#9c6b43');
  } else {
    p.rect(x, y, w, h, '#9c6b43');
    p.rect(x + 2, y + 2, w - 4, 7, '#8a5d38'); p.rect(x + 2, y + 12, w - 4, 10, '#8a5d38');
    p.rect(x + 3, y + 3, w - 6, 5, '#b8d4e0'); // a little window in the door
    p.px(x + w - 3, y + 13, '#f5c542');
  }
  // A lamp over the door glows while the tenant waits on the user.
  if (beacon) {
    p.emissive(() => {
      p.rect(x + 4, y - 3, 4, 2, '#ffb020');
      p.px(x + 5, y - 4, '#ffd27a');
    });
    p.glow(0.2, () => p.rect(x - 2, y - 6, w + 4, 8, '#ffb020'));
  }
}

function drawBed(p, style, inBed) {
  p.rect(16, 24, 3, FLOOR_Y - 24, WOOD_DARK); // headboard
  p.rect(16, 24, 3, 1, WOOD_LIGHT);
  p.rect(16, 33, 29, 2, WOOD);
  p.rect(43, 30, 2, 5, WOOD_DARK); // footboard
  p.rect(17, 35, 1, 2, WOOD_DARK); p.rect(43, 35, 1, 2, WOOD_DARK);
  p.rect(19, BED_Y, 24, 2, '#f1ece2');
  p.rect(19, BED_Y - 2, 6, 2, '#fbf7ee');
  if (!inBed) drawBlanket(p, style);
}

function drawBlanket(p, style) {
  const fold = mix(style.blanket, '#ffffff', 0.25);
  p.rect(23, BED_Y - 1, 20, 4, style.blanket);
  p.rect(23, BED_Y - 1, 2, 4, fold);
  p.rect(23, BED_Y + 2, 20, 1, mix(style.blanket, '#000000', 0.25));
}

function drawDumbbell(p) {
  p.rect(64, 35, 5, 1, '#7a7f8a');
  p.rect(63, 34, 1, 3, '#3a3d45'); p.rect(69, 34, 1, 3, '#3a3d45');
}

function drawBin(p, errors, key) {
  p.rect(45, 31, 5, 6, '#6f7682');
  p.rect(44, 31, 7, 1, '#8a919c');
  p.rect(46, 32, 1, 4, '#5a606a');
  // Crumpled pages from failed runs pile up around it.
  const r = rng(hash(key) ^ 0xbeef);
  for (let i = 0; i < Math.min(errors, 7); i++) {
    const x = 40 + r.int(0, 14), y = 34 + r.int(0, 1);
    if (x >= 44 && x <= 50) continue;
    p.rect(x, y + 1, 2, 2, '#f1ece2'); p.px(x, y + 1, '#d0c8b8');
  }
}

// The plant grows a stage each time it's watered (see Tenant.plant). It's
// drawn standing on the floor in the right corner, and moved from there to
// where the room keeps it (Tenant.plantSpot).
const PLANT_AT = PLANT_SPOTS.floor;
function drawPlant(p, kind, stage, t) {
  const x = 111, sway = Math.sin(t * 0.8) > 0.6 ? 1 : 0;
  p.rect(x, 32, 6, 5, '#c0603a');
  p.rect(x - 1, 31, 8, 1, '#d47a50');
  const green = '#3f9a4a', light = '#5cc46a';
  if (kind === 'cactus') {
    const h = 2 + stage;
    p.rect(x + 2, 31 - h, 2, h, green); p.px(x + 2, 31 - h, light);
    if (stage > 3) { p.rect(x + 4, 31 - h + 3, 2, 1, green); p.px(x + 5, 31 - h + 2, green); }
    if (stage > 5) p.px(x + 3, 30 - h, '#ff6fa8');
  } else if (kind === 'flower') {
    const h = 2 + stage;
    p.rect(x + 3, 31 - h, 1, h, green);
    p.px(x + 2, 29, light); p.px(x + 4, 28, light);
    if (stage > 3) {
      const fx = x + 3 + sway, fy = 30 - h;
      p.px(fx - 1, fy, '#ff6fa8'); p.px(fx + 1, fy, '#ff6fa8'); p.px(fx, fy - 1, '#ff6fa8'); p.px(fx, fy + 1, '#ff6fa8');
      p.px(fx, fy, '#ffd166');
    }
  } else {
    for (let i = 0; i < stage; i++) {
      const lx = x + 3 + (i % 2 ? -1 - (i >> 1) : 1 + (i >> 1)), ly = 30 - Math.min(i, 5);
      p.rect(Math.min(x + 3, lx), ly, Math.abs(lx - (x + 3)) + 1, 1, i % 2 ? green : light);
      p.px(lx + (i === stage - 1 ? sway : 0), ly - 1, light);
    }
  }
}

// An office chair seen from the front, its back behind whoever sits in it
// and its seat at `seat`.
function drawChairFront(p, cx, seat) {
  p.rect(cx - 5, seat - 11, 11, 10, '#2f323e');
  p.rect(cx - 5, seat - 11, 11, 1, '#4a4e5e');
  p.rect(cx - 6, seat, 13, 2, '#3a3d4a');
  p.rect(cx, seat + 2, 1, FLOOR_Y - seat - 4, '#2a2c36');
  p.rect(cx - 4, 35, 9, 1, '#2a2c36');
  p.px(cx - 4, 36, '#1a1a20'); p.px(cx + 4, 36, '#1a1a20');
}

// An office chair seen from behind, in front of whoever sits in it.
function drawChairBack(p, cx) {
  p.rect(cx - 5, 27, 11, 5, '#2f323e');
  p.rect(cx - 5, 27, 11, 1, '#4a4e5e');
  p.rect(cx, 32, 1, 3, '#2a2c36');
  p.rect(cx - 4, 35, 9, 1, '#2a2c36');
  p.px(cx - 4, 36, '#1a1a20'); p.px(cx + 4, 36, '#1a1a20');
}

function drawDeskTop(p, x, w) {
  p.rect(x, 26, w, 2, WOOD_DARK);
  p.rect(x, 26, w, 1, WOOD);
}

function drawKeyboard(p, x, y) {
  p.rect(x, y, 9, 1, '#d8d4cc');
  for (let i = x + 1; i < x + 8; i += 2) p.px(i, y, '#a8a49c');
}

// The mug, unless in hand, steaming while its owner works.
function drawMug(p, x, tenant, props, t) {
  if (props.mugHeld) return;
  p.rect(x, 23, 3, 3, '#f1ece2'); p.px(x + 3, 24, '#f1ece2'); p.px(x + 1, 23, '#5b3a29');
  if (tenant.state === 'working' && Math.floor(t * 2) % 3 === 0) p.emissive(() => p.alpha(0.6, () => p.px(x + 1, 21 + (Math.floor(t * 3) % 2), '#ffffff')));
}

// The rubber duck — or, in a room lit by a desk lamp, the lamp.
function drawDuckOrLamp(p, tenant, props, t) {
  const x = DUCK_X[tenant.style.desk];
  if (tenant.style.light === 'desk') drawDeskLamp(p, x, tenant.lampLevel);
  else drawDuck(p, x, props, t);
}

// The rubber duck, who listens.
function drawDuck(p, x, props, t) {
  const bob = props.duckTalk && Math.floor(t * 4) % 2 ? -1 : 0;
  p.rect(x, 23 + bob, 3, 2, '#ffd23f'); p.rect(x + 1, 22 + bob, 2, 1, '#ffd23f');
  p.px(x + 3, 22 + bob, '#f08a24'); p.px(x + 2, 22 + bob, '#1c1c1c');
}

// A monitor on its stand, its top-left at (x, y), standing on the desk.
function drawMonitor(p, tenant, x, y, t) {
  p.rect(x + 6, y + 10, 3, 3, '#3a3a46');
  p.rect(x + 4, y + 12, 7, 1, '#3a3a46');
  p.rect(x, y, 15, 10, '#2a2a34');
  p.rect(x, y, 15, 1, '#44444f');
  drawScreen(p, tenant, x + 1, y + 1, t);
}

// The desk, by how the room arranges it (Tenant.desk), and the chair in its
// place — parked, or pulled up with the agent in it (Tenant.chairX). `behind`
// draws what stands behind the agent, `front` what stands before it.
function drawDesk(p, tenant, props, t, behind) {
  const layout = tenant.style.desk, cx = Math.round(tenant.chairX);
  if (layout === 'front') {
    // The agent sits facing us over a laptop, so we see the desk from
    // behind: open underneath, its drawers' plain back on our left.
    if (behind) return drawChairFront(p, cx, Math.round(tenant.seatY));
    drawDeskFrame(p, 78, 110, 'left', false);
    drawMug(p, 80, tenant, props, t);
    drawDuckOrLamp(p, tenant, props, t);
    p.rect(94, 23, 11, 3, '#9aa0aa');
    p.rect(94, 23, 11, 1, '#b8bec8');
    p.px(99, 24, '#e8ecf2');
    p.rect(93, 25, 13, 1, '#7a808a');
    if (props.phonesOnDesk) drawHeadphones(p, tenant.desk.phones.x, tenant.desk.phones.y);
    const glow = SCREEN_GLOW[tenant.screen];
    if (glow && tenant.roll >= 1) p.glow(0.18, () => p.rect(92, 18, 15, 5, glow));
  } else {
    // The agent sits with its back to us, so we see the desk's front: its
    // drawers on our right, the monitor over the open end where it sits.
    if (behind) {
      drawDeskFrame(p, 78, 110, 'right', true);
      drawKeyboard(p, 84, 25);
      drawMug(p, 99, tenant, props, t);
      drawDuckOrLamp(p, tenant, props, t);
      drawMonitor(p, tenant, 81, 13, t);
      if (props.phonesOnDesk) drawHeadphones(p, tenant.desk.phones.x, tenant.desk.phones.y);
      return;
    }
    drawChairBack(p, cx);
  }
}

// A desk from x0 to x1: its top, a leg at the open end where the agent sits,
// and a pedestal of drawers at the other end (`pedestal`: 'left' or 'right',
// as the viewer sees it). From the front (`fronts`) the drawers show their
// handles; from behind, the pedestal is a plain panel.
function drawDeskFrame(p, x0, x1, pedestal, fronts) {
  drawDeskTop(p, x0, x1 - x0);
  const pw = 12;
  const px = pedestal === 'right' ? x1 - 1 - pw : x0 + 1;
  const leg = pedestal === 'right' ? x0 + 1 : x1 - 3;
  p.rect(leg, 28, 2, FLOOR_Y - 28, WOOD_DARK);
  p.rect(px, 28, pw, FLOOR_Y - 28, fronts ? WOOD : mix(WOOD, '#000000', 0.15));
  p.rect(px, 28, pw, 1, WOOD_DARK);
  if (fronts) {
    for (const y of [31, 34]) p.rect(px, y, pw, 1, WOOD_DARK);
    for (const y of [29, 32, 35]) p.rect(px + pw / 2 - 1, y, 2, 1, '#e8d8a8');
  } else {
    p.rect(px, 28, 1, FLOOR_Y - 28, WOOD_DARK);
    p.rect(px + pw - 1, 28, 1, FLOOR_Y - 28, WOOD_DARK);
  }
}

// The light each kind of screen casts around it (Tenant.screen).
const SCREEN_GLOW = {
  code: '#5ad18a', spin: '#6f9fff', ask: '#ffb020', error: '#ff4a4a', check: '#7ee081', game: '#9a9aff', saver: '#3a7fd0',
};

// The screen, 13×8, by what the tenant is up to (Tenant.screen).
function drawScreen(p, tenant, x, y, t) {
  const mode = tenant.screen;
  const W = 13, H = 8;
  p.emissive(() => {
    switch (mode) {
      case 'off':
        p.rect(x, y, W, H, '#14161e');
        p.px(x + 2, y + 1, '#2a2e3a'); p.px(x + 3, y + 1, '#22252f');
        break;
      case 'code': {
        p.rect(x, y, W, H, '#0e1a14');
        tenant.code.forEach((line, i) => p.rect(x + 1 + line.indent, y + 1 + i * 2, line.len, 1, line.color));
        const last = tenant.code[tenant.code.length - 1];
        const cy = y + 1 + Math.max(0, tenant.code.length - 1) * 2;
        p.px(x + 2 + (last ? last.indent + last.len : 0), cy, '#f4f1e8');
        break;
      }
      case 'spin': {
        p.rect(x, y, W, H, '#101828');
        const cx = x + 6, cy = y + 3, frame = Math.floor(t * 8) % 8;
        const ring = [[0, -2], [1, -1], [2, 0], [1, 1], [0, 2], [-1, 1], [-2, 0], [-1, -1]];
        ring.forEach(([dx, dy], i) => p.px(cx + dx, cy + dy, (i - frame + 8) % 8 < 3 ? '#9fc2ff' : '#2a3a5a'));
        break;
      }
      case 'ask': {
        p.rect(x, y, W, H, '#3a2a08');
        const ch = tenant.data.kind === 'permission' ? '!' : tenant.data.kind === 'auth' ? '*' : '?';
        p.text(ch, x + 5, y + 1, '#ffd27a');
        break;
      }
      case 'error': {
        p.rect(x, y, W, H, '#6a1414');
        p.text('ERR', x + 1, y + 1, '#ffd0d0');
        break;
      }
      case 'check':
        p.rect(x, y, W, H, '#0f2a16');
        p.sprite(['000000001', '000000010', '100000100', '010001000', '001010000', '000100000'], x + 2, y + 1, { 1: '#7ee081' });
        break;
      case 'game': {
        // Pong against itself.
        p.rect(x, y, W, H, '#0b0b14');
        const bx = Math.round((Math.abs(((t * 9) % 18) - 9) / 9) * (W - 4)) + 2;
        const by = Math.round((Math.abs(((t * 5.3) % 12) - 6) / 6) * (H - 1));
        p.rect(x, y + clamp(by - 1, 0, H - 3), 1, 3, '#f4f1e8');
        p.rect(x + W - 1, y + clamp(by - 1 + (Math.sin(t * 3) > 0 ? 1 : -1), 0, H - 3), 1, 3, '#f4f1e8');
        p.px(x + bx, y + by, '#ffd166');
        p.px(x + 6, y + 1, '#33334a'); p.px(x + 6, y + 4, '#33334a'); p.px(x + 6, y + 7, '#33334a');
        break;
      }
      default: { // screensaver: a fish tank
        p.rect(x, y, W, H, '#0a2440');
        const fx = Math.round(((t * 3 + hash(tenant.key) % 13) % (W + 6)) - 3);
        const fy = y + 3 + Math.round(Math.sin(t * 0.8));
        p.rect(x + fx, fy, 2, 1, '#ff9f43'); p.px(x + fx - 1, fy - (Math.floor(t * 3) % 2), '#ff9f43');
        p.px(x + 9, y + 6 - (Math.floor(t * 2) % 5), '#7fc4ff');
        p.rect(x, y + H - 1, W, 1, '#c8b27a');
      }
    }
    // A progress bar along the bottom while a working program reports one.
    const progress = tenant.data.progress;
    if (tenant.state === 'working' && progress >= 0 && mode !== 'off') {
      p.rect(x, y + H - 1, W, 1, '#1a2a20');
      p.rect(x, y + H - 1, Math.round((W * clamp(progress, 0, 100)) / 100), 1, '#7ee081');
    }
  });
  const glow = SCREEN_GLOW[mode];
  if (glow) p.glow(0.1, () => { p.rect(x - 3, y - 2, W + 6, H + 6, glow); p.rect(x - 6, y + 2, W + 12, H + 8, glow); });
}

// An empty room: boxes, a sign, a cobweb.
function drawVacancy(p) {
  // A neon sign, motel style, on a dark board hung from the ceiling — the
  // empty room's lamp is off, so the tubes are what lights it. Drawn like the
  // roof's sign (Roof.drawSign).
  const neon = '#ff4a3a';
  p.rect(33, 0, 1, 7, '#3a3a40'); p.rect(53, 0, 1, 7, '#3a3a40');
  p.rect(29, 6, 29, 11, '#2a2630');
  p.rect(29, 6, 29, 1, '#3a3640');
  p.emissive(() => {
    p.rect(30, 7, 27, 1, neon); p.rect(30, 15, 27, 1, neon);
    p.rect(30, 7, 1, 9, neon); p.rect(56, 7, 1, 9, neon);
    p.text('VACANT', 32, 9, neon);
  });
  p.glow(0.16, () => p.rect(26, 3, 35, 17, neon));
  p.rect(84, 27, 12, 10, '#b8865a'); p.rect(84, 30, 12, 1, '#9a6d45');
  p.rect(97, 30, 9, 7, '#c4935f'); p.rect(100, 30, 3, 7, '#d8b088');
  p.rect(87, 22, 8, 5, '#c4935f'); p.rect(90, 22, 2, 5, '#d8b088');
  const web = '#e8e8f0';
  p.px(ROOM_W - 2, 2, web); p.px(ROOM_W - 3, 3, web); p.px(ROOM_W - 4, 2, web); p.px(ROOM_W - 2, 4, web);
  p.px(ROOM_W - 5, 4, web); p.px(ROOM_W - 3, 5, web);
}
