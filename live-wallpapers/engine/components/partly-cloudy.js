// A partly cloudy sky, shared by scenes that want the same weather (Old
// Town, Tropical Island): `edgeCirrus` for the high streaks, drawn behind
// everything else in the sky, and `partlyCloudy` for the clouds, drawn
// after anything the scene puts between them (meteors, contrails). Their
// sizes follow the layout's detail scale `s`.
(() => {
  const WP = window.Wallpaper;
  const C = WP.components;

  // High cirrus: long tufts reaching into view from beyond both side edges,
  // their heads out of sight; those from the right trail left (turned half
  // round, so their curl reads the other way).
  C.edgeCirrus = () =>
    C.cirrus({ tufts: [
      { x: -0.06, above: 440, length: 520, angle: -10,  curl: 0.1,   fan: 0.3,  strands: 70, seed: 301, opacity: 0.5 },
      { x: -0.04, above: 360, length: 420, angle: -4,   curl: -0.05, fan: 0.25, strands: 60, seed: 303, opacity: 0.45 },
      { x: -0.08, above: 500, length: 460, angle: -18,  curl: 0.18,  fan: 0.4,  strands: 55, seed: 307, opacity: 0.4 },
      { x: 1.06,  above: 470, length: 540, angle: 188,  curl: -0.12, fan: 0.3,  strands: 70, seed: 309, opacity: 0.5 },
      { x: 1.04,  above: 390, length: 400, angle: 184,  curl: 0.06,  fan: 0.3,  strands: 55, seed: 311, opacity: 0.45 },
      { x: 1.08,  above: 320, length: 360, angle: 181,  curl: -0.04, fan: 0.25, strands: 45, seed: 313, opacity: 0.4 },
    ] });

  C.partlyCloudy = () => [
    // Partly cloudy: big banks low over the horizon, and higher up clouds
    // growing as they climb the sky toward the viewer, the highest nearly
    // overhead and seen from underneath.
    C.clouds({ clouds: [
      { phase: 0.02, laps: 1, above: 80,  size: 1.6,  seed: 33,  opacity: 0.85 },
      { phase: 0.31, laps: 1, above: 120, size: 1.4,  seed: 47,  opacity: 0.85 },
      { phase: 0.64, laps: 1, above: 60,  size: 1.5,  seed: 58,  opacity: 0.8 },
    ] }),
    C.overheadClouds({ clouds: [
      { phase: 0.12, laps: 2, above: 200, size: 1.9,  seed: 61 },
      { phase: 0.47, laps: 2, above: 180, size: 1.8,  seed: 72 },
      { phase: 0.83, laps: 2, above: 250, size: 2.0,  seed: 84 },
      { phase: 0.22, laps: 3, above: 320, size: 2.25, seed: 95 },
      { phase: 0.58, laps: 3, above: 360, size: 2.3,  seed: 103 },
      { phase: 0.91, laps: 3, above: 300, size: 2.15, seed: 117 },
      { phase: 0.39, laps: 2, above: 430, size: 2.5,  seed: 129 },
      { phase: 0.74, laps: 1, above: 470, size: 2.55, seed: 131 },
      { phase: 0.05, laps: 2, above: 520, size: 2.65, seed: 143 },
      { phase: 0.52, laps: 3, above: 560, size: 2.75, seed: 157 },
    ] }),
    // Low banks toward the horizon in rows that sink, shrink, crowd
    // together and drift slower with distance, like a cloud deck seen in
    // perspective: the top row a little smaller than the big clouds about
    // 100 units up, each row below smaller still; the lowest sit down
    // at the horizon, half hidden behind whatever the scene sets there.
    C.clouds({ clouds: [
      { phase: 0.00, laps: 2, above: 87, size: 1.28, seed: 161, opacity: 0.85 },
      { phase: 0.46, laps: 2, above: 91, size: 1.36, seed: 167, opacity: 0.85 },
      { phase: 0.91, laps: 2, above: 88, size: 1.06, seed: 173, opacity: 0.85 },
      { phase: 0.28, laps: 2, above: 64, size: 0.87, seed: 179, opacity: 0.76 },
      { phase: 0.62, laps: 2, above: 61, size: 0.93, seed: 185, opacity: 0.76 },
      { phase: 0.96, laps: 2, above: 65, size: 0.98, seed: 191, opacity: 0.76 },
      { phase: 0.30, laps: 2, above: 62, size: 1.04, seed: 197, opacity: 0.76 },
      { phase: 0.52, laps: 1, above: 37, size: 0.60, seed: 203, opacity: 0.68 },
      { phase: 0.79, laps: 1, above: 41, size: 0.64, seed: 209, opacity: 0.68 },
      { phase: 0.07, laps: 1, above: 38, size: 0.69, seed: 215, opacity: 0.68 },
      { phase: 0.34, laps: 1, above: 42, size: 0.72, seed: 221, opacity: 0.68 },
      { phase: 0.61, laps: 1, above: 39, size: 0.77, seed: 227, opacity: 0.68 },
      { phase: 0.74, laps: 1, above: 27, size: 0.42, seed: 233, opacity: 0.63 },
      { phase: 0.97, laps: 1, above: 24, size: 0.45, seed: 239, opacity: 0.63 },
      { phase: 0.20, laps: 1, above: 21, size: 0.48, seed: 245, opacity: 0.63 },
      { phase: 0.43, laps: 1, above: 25, size: 0.51, seed: 251, opacity: 0.63 },
      { phase: 0.65, laps: 1, above: 22, size: 0.54, seed: 257, opacity: 0.63 },
      { phase: 0.88, laps: 1, above: 26, size: 0.42, seed: 263, opacity: 0.63 },
      { phase: 0.95, laps: 1, above: 11, size: 0.28, seed: 269, opacity: 0.59 },
      { phase: 0.15, laps: 1, above: 15, size: 0.30, seed: 275, opacity: 0.59 },
      { phase: 0.34, laps: 1, above: 12, size: 0.32, seed: 281, opacity: 0.59 },
      { phase: 0.54, laps: 1, above: 9, size: 0.33, seed: 287, opacity: 0.59 },
      { phase: 0.73, laps: 1, above: 13, size: 0.26, seed: 293, opacity: 0.59 },
      { phase: 0.93, laps: 1, above: 10, size: 0.28, seed: 299, opacity: 0.59 },
      { phase: 0.13, laps: 1, above: 14, size: 0.30, seed: 305, opacity: 0.59 },
    ] }),
  ];
})();
