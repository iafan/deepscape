// Runs one scene on the page: lays it out for the window, builds its SVG, and
// renders it as a pure function of the time of day (the wall clock, or the
// debug time dial).
//
// A scene registers itself with `Wallpaper.registerScene(name, scene)`:
//   title       page title
//   palette     keyframes for `makePalette`; components read the fields they
//               need (e.g. sky, ocean, cloud, land/mid/haze, glow, stars)
//   layout      ({ W, H, n }) => extra layout fields (e.g. horizon), where W is
//               the scene width in units, H the height and n how wide the
//               window is (0 = sidebar strip, 1 = wide screen)
//   components  () => [component, …] in paint order, back to front
//
// A component is `{ build(ctx), render(frame) }`:
//   build runs on load and on every resize, into a fresh SVG. ctx holds
//     `layout`, `defs`, `layer` (the component's own <g>, in paint order) and
//     `id(name)`, which makes element ids unique to the component.
//   render runs whenever the time changes. frame holds `minutes` (0…1440),
//     `h` (hour), `day` (0…1), `p` (the blended palette), `sun`, `moon`
//     (see `celestial`) and `layout`.
(() => {
  const WP = window.Wallpaper;
  const { H, el, clamp01, makePalette, celestial } = WP.util;

  WP.registerScene = (name, scene) => { WP.scenes[name] = scene; };

  // Starts the scene named by `?scene=`, or the first one registered.
  WP.start = () => {
    const requested = new URLSearchParams(location.search).get('scene');
    const scene = WP.scenes[requested] || Object.values(WP.scenes)[0];
    document.title = scene.title;
    const paletteAt = makePalette(scene.palette);
    const components = scene.components();
    const svg = document.getElementById('scene');
    let layout;

    function build() {
      const W = H * innerWidth / innerHeight;
      const n = clamp01((W / H - 0.15) / (1.4 - 0.15));
      layout = { W, H, n, ...scene.layout({ W, H, n }) };
      svg.setAttribute('viewBox', `0 0 ${W.toFixed(2)} ${H}`);
      svg.replaceChildren();
      const defs = el('defs', {}, svg);
      components.forEach((c, i) => c.build({ layout, defs, layer: el('g', {}, svg), id: name => `c${i}-${name}` }));
    }

    function render(minutes) {
      const h = (minutes % 1440) / 60;
      const frame = { minutes, h, day: minutes / 1440, p: paletteAt(h), layout, ...celestial(h, layout.W) };
      components.forEach(c => c.render && c.render(frame));
      document.body.style.background = frame.p.sky[0];
    }

    const timeLabel = minutes => {
      const hr = Math.floor(minutes / 60) % 24, mn = Math.floor(minutes % 60);
      return `${(hr % 12) || 12}:${String(mn).padStart(2, '0')} ${hr < 12 ? 'AM' : 'PM'}`;
    };

    // Debug control: follows the wall clock until the dial is moved.
    const liveBtn = document.getElementById('live'), timeEl = document.getElementById('time');
    let live = true, minutes = 0;
    function show(m) {
      minutes = m;
      const label = timeLabel(m);
      timeEl.textContent = label;
      dial.set(m, label);
      render(m);
    }
    const dial = WP.timeDial(document.getElementById('dial'), m => {
      live = false;
      liveBtn.setAttribute('aria-pressed', 'false');
      show(m);
    });
    const nowMinutes = () => { const d = new Date(); return d.getHours() * 60 + d.getMinutes(); };
    function tick() { show(live ? nowMinutes() : minutes); }
    liveBtn.addEventListener('click', () => { live = true; liveBtn.setAttribute('aria-pressed', 'true'); tick(); });
    let resizeFrame = 0;
    addEventListener('resize', () => {
      cancelAnimationFrame(resizeFrame);
      resizeFrame = requestAnimationFrame(() => { build(); render(minutes); });
    });
    build();
    tick();
    setInterval(tick, 30000);
  };
})();
