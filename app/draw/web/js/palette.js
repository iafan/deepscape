// The pen's colors, picked with the keys 1, 2, … in this order. A stroke stores its color's
// number. The ink takes the variant that reads on the paper; the others are midtones that read
// on light and dark paper alike, and so on any screenshot.
export const palette = [
  { name: 'Ink', light: '#1f2328', dark: '#e8e8e6' },
  { name: 'Red', light: '#d6453d' },
  { name: 'Orange', light: '#dd8518' },
  { name: 'Green', light: '#2f9e5b' },
  { name: 'Blue', light: '#2f74d0' },
  { name: 'Purple', light: '#8a56c9' },
];

/** The palette number, from 0, of the color that shows the selection. */
export const selectionColor = 4;

const darkScheme = matchMedia('(prefers-color-scheme: dark)');
// Deepscape's theme (deepscape://theme.css) goes by this attribute, or else by the tab.
const root = document.documentElement;

/** The paper in view, 'light' or 'dark'. */
export function shownPaper() {
  return root.dataset.theme ?? (darkScheme.matches ? 'dark' : 'light');
}

/** Shows 'light' or 'dark' paper, or with null the one of the tab's theme. */
export function showPaper(paper) {
  if (paper) root.dataset.theme = paper;
  else delete root.dataset.theme;
}

/** The CSS color to show color number `index` (from 0) in, on the paper in view. */
export function shownColor(index) {
  return palette[index][shownPaper()] ?? palette[index].light;
}

/** The ink of the other paper, which stands out against this one's ink. */
export function contrastColor() {
  return palette[0][shownPaper() === 'dark' ? 'light' : 'dark'];
}

export function onSchemeChange(callback) {
  darkScheme.addEventListener('change', callback);
}
