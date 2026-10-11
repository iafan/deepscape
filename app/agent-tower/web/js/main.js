// Agent Tower: a pixel-art building where each Deepscape tab whose program
// reports its status (OSC 7501) gets a floor, and its agent works, waits on
// the user, celebrates, sulks, sleeps and works out there.
//
// The tenants arrive embedded in the page (`window.TOWER.tenants`), then as
// `{ type: 'tenants', tenants }` messages with the whole tower whenever it
// changes; settings as `{ type: 'settings', settings, query }`. The scene is
// drawn on a canvas a few device pixels per art pixel, at a retro frame rate.
import { Painter, Layer } from './pixel.js';
import { layout, ROOM_W, ROOM_H, FLOOR_H, WALL } from './layout.js';
import { lightAt, outdoorTint, weatherAt, skyColors, paintSky, paintSkyline, drawCityGlow, Sky } from './sky.js';
import { paintFacade, drawSlab, Roof, nameOf } from './building.js';
import { Street } from './street.js';
import { drawRoom } from './room.js';
import { Tenant } from './agent.js';
import { Cat } from './cat.js';
import { Demo } from './demo.js';
import { Slides } from './slide.js';
import { Captions } from './captions.js';

const FPS = 15;
const wallpaperMode = !!(window.deepscape && window.deepscape.wallpaperMode);

const canvas = document.getElementById('scene');
const ctx = canvas.getContext('2d');
const painter = new Painter(ctx);
const captions = new Captions(document.getElementById('captions'));
const hint = document.getElementById('hint');
const card = document.getElementById('card');
const darkScheme = matchMedia('(prefers-color-scheme: dark)');

let settings = window.TOWER.settings;
let real = window.TOWER.tenants || [];
let demo = settings.demo ? new Demo() : null;

// Tenants in floor order, bottom up. One that moves out keeps its floor
// until it has walked out the door.
const tenants = [];
let clock = 0; // animation time, seconds
const cat = new Cat(0);
const sky = new Sky();
const roof = new Roof();
const street = new Street();
const skyLayer = new Layer(), skylineLayer = new Layer(), facadeLayer = new Layer();
const slides = new Slides();

function sync(arriving) {
  const list = demo ? [...real, ...demo.list()] : real;
  const keys = new Set(list.map(d => d.key));
  for (const data of list) {
    const tenant = tenants.find(tn => tn.key === data.key);
    if (tenant) tenant.update(data);
    else tenants.push(new Tenant(data, clock, { arriving }));
  }
  for (const tenant of tenants) if (!keys.has(tenant.key)) tenant.leave(clock);
}
sync(false);

addEventListener('message', e => {
  // Deepscape posts into this window itself; ignore anything else.
  if (e.source !== window || !e.data) return;
  if (e.data.type === 'tenants') {
    real = e.data.tenants || [];
    sync(true);
  } else if (e.data.type === 'settings') {
    settings = e.data.settings;
    if (settings.demo && !demo) demo = new Demo({ staggered: true });
    if (!settings.demo) demo = null;
    sync(true);
    history.replaceState(null, '', `?${e.data.query}`);
  }
});

// --- Layout --------------------------------------------------------------

let L = null, viewKey = '', floors = -1;

function insets() {
  const i = wallpaperMode && window.deepscape.wallpaperInsets;
  return i ? { top: i.top || 0, right: i.right || 0, bottom: i.bottom || 0, left: i.left || 0 } : { top: 0, right: 0, bottom: 0, left: 0 };
}

function relayout() {
  const cssW = document.documentElement.clientWidth, cssH = document.documentElement.clientHeight;
  const dpr = window.devicePixelRatio || 1, ins = insets();
  const view = [cssW, cssH, dpr, ins.top, ins.right, ins.bottom, ins.left].join(',');
  if (view === viewKey && tenants.length === floors) return;
  // Only a floor coming or going glides; a resized page just lays out anew.
  const before = view === viewKey ? L : null;
  viewKey = view;
  floors = tenants.length;
  L = layout(floors, cssW, cssH, ins, dpr);
  slides.plan(before, L, tenants.map(tn => tn.key));
  // A building losing its top row drops the roof from under the pigeons.
  if (before && L.rows < before.rows) roof.scare();
  canvas.width = L.w;
  canvas.height = L.h;
  canvas.style.width = `${L.w * L.cssScale}px`;
  canvas.style.height = `${L.h * L.cssScale}px`;
  ctx.imageSmoothingEnabled = false;
  captions.resize(cssW, cssH, dpr);
}

// --- Drawing -------------------------------------------------------------

function frame(dt) {
  clock += dt;
  relayout();
  if (!L || L.w < 2 || L.h < 2) return;
  const now = new Date();
  const light = lightAt(now, settings.lighting, darkScheme.matches);
  const weather = weatherAt(now);
  const colors = skyColors(light, weather);
  const scene = { w: L.w, h: L.h, horizon: L.ground, ground: L.ground, light, weather, skyColors: colors, t: clock, now };
  const tint = outdoorTint(light, weather);
  const q = v => Math.round(v * 40);
  const lightKey = `${tint.map(q)}|${colors}`;

  // Behind everything: sky, its moving parts, the skyline.
  ctx.clearRect(0, 0, L.w, L.h);
  ctx.drawImage(skyLayer.render(`${L.w}x${L.ground}|${colors}`, L.w, L.h, p => paintSky(p, L.w, L.ground, colors)), 0, 0);
  painter.setTint(tint);
  sky.draw(painter, scene, dt);
  // The skyline is colored from the sky itself, so drawn untinted.
  ctx.drawImage(skylineLayer.render(`${L.w}x${L.ground}|${L.k}|${colors}`, L.w, L.h, p => paintSkyline(p, L.w, L.ground, colors, L.cssScale, light)), 0, 0);
  drawCityGlow(painter, L.w, L.ground, light);

  // The street's trees, then the building and its roof, which rides up or
  // down while a floor is being added or taken away.
  slides.tick(dt);
  const roofAt = slides.roof ? { ...L, by: L.by + Math.round(slides.roof) } : L;
  street.drawBack(painter, L, scene, dt);
  ctx.drawImage(facadeLayer.render(`${viewKey}|${floors}|${lightKey}|${roofAt.by}`, L.w, L.h, p => {
    p.setTint(tint);
    paintFacade(p, roofAt);
  }), 0, 0);
  painter.setTint(tint);
  roof.draw(painter, roofAt, scene, dt, tenants.length);

  // The rooms. Slot i holds the i-th tenant; the rest are vacant.
  cat.tick(dt, clock, L.rooms.length, i => {
    const tenant = tenants[i];
    return tenant && !tenant.gone && !tenant.seated ? tenant.desk.cat : null;
  });
  const said = [];
  for (const slot of L.rooms) {
    const tenant = tenants[slot.index];
    const here = cat.room === slot.index ? cat : null;
    if (tenant) tenant.tick(dt, { t: clock, light, cat: here });
    const { room, emerge } = slides.room(slot, tenant && tenant.key, L);
    const caption = tenant && !tenant.gone && tenant.caption;
    if (caption) said.push({ room, text: caption });
    const draw = () => {
      drawRoom(painter, room, tenant, here, scene);
      painter.setTint(tint);
      drawSlab(painter, room, tenant);
    };
    // A floor rising out of the one below shows only within its own slot.
    if (emerge) painter.clip(slot.x - WALL, slot.y, ROOM_W + WALL * 2, FLOOR_H, draw);
    else draw();
  }

  // The street in front, then rain or snow over everything but the rooms.
  street.drawGround(painter, L, scene, dt);
  sky.drawPrecipitation(painter, scene, dt, (x, y) => L.rooms.some(r => x >= r.x && x < r.x + ROOM_W && y >= r.y && y < r.y + ROOM_H));
  painter.setTint(null);
  captions.draw(L, said);

  // A tenant that has walked out gives up its floor.
  for (let i = tenants.length - 1; i >= 0; i--) if (tenants[i].gone) tenants.splice(i, 1);

  hint.hidden = wallpaperMode || tenants.length > 0;
}

// --- The loop ------------------------------------------------------------

let last = performance.now(), acc = 0, demoAcc = 0;
function loop(ts) {
  const dt = Math.min(0.25, (ts - last) / 1000);
  last = ts;
  acc += dt;
  if (demo && (demoAcc += dt) >= 1) {
    demoAcc = 0;
    if (demo.tick()) sync(true);
  }
  if (acc >= 1 / FPS) {
    frame(acc);
    acc = 0;
  }
  requestAnimationFrame(loop);
}
requestAnimationFrame(loop);

// --- The floor under the pointer -----------------------------------------

const STATES = {
  working: 'Working', blocked: 'Waiting for you', done: 'Done', error: 'Failed', idle: 'Idle',
};
const KINDS = { permission: 'permission to go ahead', question: 'an answer', auth: 'a sign-in' };

function ago(iso) {
  const s = Math.max(0, (Date.now() - Date.parse(iso)) / 1000);
  if (s < 60) return 'just now';
  if (s < 3600) return `for ${Math.round(s / 60)} min`;
  return `for ${Math.floor(s / 3600)} h ${Math.round((s % 3600) / 60)} min`;
}

function el(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

if (!wallpaperMode) {
  addEventListener('mousemove', e => {
    if (!L) return;
    const x = e.clientX / L.cssScale, y = e.clientY / L.cssScale;
    // A room or the sign on the slab under it.
    const room = L.rooms.find(r => x >= r.x && x < r.x + ROOM_W && y >= r.y && y < r.y + FLOOR_H);
    const tenant = room && tenants[room.index];
    if (!tenant || tenant.gone) { card.hidden = true; return; }
    const d = tenant.data;
    let status = STATES[d.state] || d.state;
    if (d.state === 'blocked' && KINDS[d.kind]) status += ` — needs ${KINDS[d.kind]}`;
    if (d.state === 'working' && d.progress >= 0) status += ` — ${d.progress}%`;
    // Built from text nodes: titles and messages come from terminal programs.
    const name = nameOf(d);
    const head = el('div');
    head.append(el('b', '', `${room.index + 1}F · ${name}`));
    const lines = [head];
    if (d.title && d.title !== name) lines.push(el('div', '', d.title));
    lines.push(el('div', '', `${status}, ${ago(d.since)}`));
    if (d.message) lines.push(el('div', '', d.message));
    const extras = [d.app && d.app !== name ? d.app : '', d.done ? `${d.done} done` : '', d.errors ? `${d.errors} failed` : ''].filter(Boolean);
    if (extras.length) lines.push(el('div', 'muted', extras.join(' · ')));
    card.replaceChildren(...lines);
    card.hidden = false;
    const pad = 14, w = card.offsetWidth, h = card.offsetHeight;
    card.style.left = `${Math.min(e.clientX + pad, innerWidth - w - 4)}px`;
    card.style.top = `${Math.min(e.clientY + pad, innerHeight - h - 4)}px`;
  });
  addEventListener('mouseleave', () => { card.hidden = true; });
}
