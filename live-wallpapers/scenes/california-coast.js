// California coast, looking south: east (sunrise) is on the left behind the
// coastal range, west (sunset) is on the right over the Pacific. Headlands
// recede toward the horizon, so nearer ones sit lower and reach further out.
//
// Each headland is anchored at its seaward tip, so a narrow window trims its
// inland end off the left edge instead of squeezing it. The sun and moon are
// never drawn — only their light on the horizon, water and ridges — and clouds
// stay low, so UI can sit over the sky.
(() => {
  const WP = window.Wallpaper;
  const { el, lerp, rockPath } = WP.util;
  const C = WP.components;

  // Keyframes (hour of day → colors). sky: top/mid/horizon; haze: atmosphere
  // tint for far land; mid/land: mid-depth and nearest land; glow: horizon glow
  // color with glowA intensity; stars: night visibility.
  const PALETTE = [
    { h: 0,    sky: ['#050918', '#0d1433', '#1a234c'], haze: '#262e5a', mid: '#141a3a', land: '#05060f', ocean: ['#19224c', '#050918'], cloud: ['#1d2550', '#141b3e'], glow: '#3a3f7a', glowA: 0,    stars: 1   },
    { h: 4.5,  sky: ['#060a1c', '#111838', '#232b58'], haze: '#2c3462', mid: '#171d40', land: '#060711', ocean: ['#1e2753', '#060a1a'], cloud: ['#232b56', '#171d42'], glow: '#4a4a8a', glowA: 0.1,  stars: 1   },
    { h: 5.6,  sky: ['#18204e', '#3b3c76', '#9a6e9c'], haze: '#6a5a8e', mid: '#383267', land: '#110e25', ocean: ['#5a5388', '#121430'], cloud: ['#6a5f94', '#4a4478'], glow: '#e48aa0', glowA: 0.45, stars: 0.4 },
    { h: 6.6,  sky: ['#3a4a8c', '#c47a9c', '#ffb487'], haze: '#c090b0', mid: '#6a5690', land: '#1c1733', ocean: ['#e0a0a0', '#2a2a55'], cloud: ['#ffc7b0', '#e28fa6'], glow: '#ffcf86', glowA: 0.95, stars: 0   },
    { h: 8,    sky: ['#5d9bd6', '#a2c8e6', '#f3e2cc'], haze: '#afc2d6', mid: '#6e86a6', land: '#27324a', ocean: ['#86b6d2', '#1f4d73'], cloud: ['#ffffff', '#e8edf5'], glow: '#fff0c8', glowA: 0.4,  stars: 0   },
    { h: 12,   sky: ['#3d8cd8', '#7cb9ea', '#d2e8f6'], haze: '#a2c4dc', mid: '#5e86a8', land: '#213346', ocean: ['#5ea8d2', '#124872'], cloud: ['#ffffff', '#e4eef8'], glow: '#ffffff', glowA: 0.3,  stars: 0   },
    { h: 16,   sky: ['#4a88cf', '#90bee4', '#f2dbb6'], haze: '#b6bfce', mid: '#6f7e9e', land: '#2a2d45', ocean: ['#72a8c8', '#1c4367'], cloud: ['#fff6e8', '#f0dccc'], glow: '#ffe2a8', glowA: 0.45, stars: 0   },
    { h: 18.6, sky: ['#4a4c94', '#e27c78', '#ffc27a'], haze: '#c98ca0', mid: '#7a5a8e', land: '#241a38', ocean: ['#f0a086', '#2e2957'], cloud: ['#ffc0a0', '#e6809a'], glow: '#ffc070', glowA: 1,    stars: 0   },
    { h: 19.6, sky: ['#1d2357', '#6c4987', '#e2828a'], haze: '#7e5a8e', mid: '#43365e', land: '#140f25', ocean: ['#8c6090', '#181737'], cloud: ['#b0708e', '#6a4a7c'], glow: '#f08a80', glowA: 0.55, stars: 0.3 },
    { h: 20.6, sky: ['#0c1132', '#22295b', '#463b72'], haze: '#383668', mid: '#212347', land: '#0a0a19', ocean: ['#2c3262', '#0b0e24'], cloud: ['#2e3262', '#1e2350'], glow: '#6a5a9a', glowA: 0.12, stars: 0.85 },
    { h: 22,   sky: ['#050918', '#0d1433', '#1a234c'], haze: '#262e5a', mid: '#141a3a', land: '#05060f', ocean: ['#19224c', '#050918'], cloud: ['#1d2550', '#141b3e'], glow: '#3a3f7a', glowA: 0,    stars: 1   },
  ];

  // Headlands, far to near (see `ridges` for the fields). The tip sits at
  // `tip` × width on a wide screen and `margin` units from the right edge on a
  // narrow one, so each still reaches open water in a sidebar strip.
  const HEADLANDS = [
    { depth: 0.96, water: 2,   h: 230, len: 1100, tip: 0.50, margin: 16, pk: 0.45, r0: 0.55, shelf: 0.2,  seed: 11, rough: 0.3 },
    { depth: 0.84, water: 6,   h: 170, len: 800,  tip: 0.62, margin: 52, pk: 0.22, r0: 0.75, shelf: 0.25, seed: 23, rough: 0.4 },
    { depth: 0.66, water: 30,  h: 130, len: 900,  tip: 0.72, margin: 34, pk: 0.05, r0: 1,    shelf: 0.6,  seed: 37, rough: 0.3, rocks: 2 },
    { depth: 0.48, water: 80,  h: 115, len: 700,  tip: 0.80, margin: 70, pk: 0.4,  r0: 0.45, shelf: 0.3,  seed: 41, rough: 0.5 },
    { depth: 0.28, water: 185, h: 95,  len: 1000, tip: 0.74, margin: 40, pk: 0.05, r0: 1,    shelf: 0.7,  seed: 53, rough: 0.3, rocks: 3 },
  ];

  // The viewer's own cliff: a scrubby plateau running off the bottom edge. Its
  // height follows the horizon so it clears the nearest headland's waterline.
  const viewpoint = ({ H, n, horizon }) => ({
    depth: 0, front: true, water: H - horizon, h: lerp(84, 230, n), len: 1100, tip: 0.46, margin: 40,
    pk: 0.55, r0: 0.92, shelf: 0.2, seed: 67, rough: 0.25, bushes: 1, foam: false, rim: 0.35,
  });

  // Wind-swept Monterey cypress, canopy streaming inland (left), as one path
  // around a trunk base at (0, 0). Trunk, limbs and canopy lobes are subpaths
  // that all wind clockwise, so under the nonzero fill rule their overlaps merge
  // into a single silhouette instead of leaving holes.
  const CYPRESS = [
    'M-4 2 C-6 -40 -16 -70 -40 -96 L-32 -100 C-10 -80 2 -52 6 2 Z',
    'M-12 -60 C-30 -70 -60 -76 -90 -80 L-88 -86 C-60 -82 -30 -78 -8 -68 Z',
    'M-24 -92 C-20 -104 -8 -110 4 -112 L4 -106 C-8 -104 -16 -98 -20 -90 Z',
    ...[[-70, -104, 90, 18], [-20, -116, 64, 16], [-112, -92, 48, 13], [-44, -131, 42, 11], [12, -100, 36, 10], [-150, -84, 26, 8]]
      .map(([cx, cy, rx, ry]) => `M${cx - rx} ${cy}A${rx} ${ry} 0 1 1 ${cx + rx} ${cy}A${rx} ${ry} 0 1 1 ${cx - rx} ${cy}Z`),
  ].join('');

  // Cypresses stand on the viewpoint plateau; a sea stack anchors the
  // bottom-right corner.
  function decorate({ spec, group, yAt, tipX, rand, layout: { W, H, n, s } }) {
    if (!spec.front) return;
    for (const [back, scale] of [[lerp(32, 320, n), s], [lerp(112, 520, n), s * 0.62]]) {
      const x = tipX - back;
      el('path', { d: CYPRESS, transform: `translate(${x.toFixed(1)} ${(yAt(x) + 3).toFixed(1)}) scale(${(scale * 0.95).toFixed(3)})` }, group);
    }
    const rw = lerp(46, 180, n);
    el('path', { d: rockPath(W - rw * 0.8, H + 4, rw, rw * 0.45, rand) }, group);
    el('path', { d: rockPath(W - rw * 1.25, H + 4, rw * 0.35, rw * 0.3, rand) }, group);
  }

  WP.registerScene('california-coast', {
    title: 'California Coast',
    sky: { latitude: 36, clarity: 0.35 },   // clarity: coastal haze and town light
    palette: PALETTE,
    layout: ({ n }) => ({
      horizon: lerp(700, 560, n),  // low in a tall strip so the sky above stays open
      s: lerp(0.5, 1, n),          // trees and clouds: smaller specimens where a full one wouldn't fit
    }),
    components: () => [
      C.sky(),
      C.stars(),
      C.milkyWay(),
      C.horizonGlow(),
      C.meteors({ times: [22.3, 23.8, 1.1, 2.6, 3.9, 4.7] }),
      C.contrails({ times: [7.3, 8.8, 10.2, 11.5, 13, 14.3, 15.7, 17, 18.2] }),
      // Drifting inland on the sea breeze.
      C.clouds({ clouds: [
        { phase: 0.05, laps: 3, above: 250, size: 0.9,  seed: 3,  opacity: 0.85 },
        { phase: 0.38, laps: 4, above: 320, size: 0.7,  seed: 8,  opacity: 0.75 },
        { phase: 0.62, laps: 5, above: 190, size: 0.6,  seed: 14, opacity: 0.8 },
        { phase: 0.83, laps: 3, above: 290, size: 0.5,  seed: 21, opacity: 0.7 },
        { phase: 0.21, laps: 4, above: 220, size: 0.75, seed: 29, opacity: 0.8 },
      ] }),
      C.water(),
      C.ridges({
        layers: layout => [...HEADLANDS, viewpoint(layout)],
        tipX: (spec, { W, n }) => lerp(W - spec.margin, spec.tip * W, n),
        decorate,
      }),
    ],
  });
})();
