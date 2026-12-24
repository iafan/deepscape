// The pen's colors, picked with the keys 1, 2, … in this order. A stroke stores its color's
// number, so it takes the variant that reads on the page's light or dark background.
export const palette = [
  { name: 'Ink', light: '#1f2328', dark: '#e8e8e6' },
  { name: 'Red', light: '#d6453d', dark: '#ff7a70' },
  { name: 'Orange', light: '#dd8518', dark: '#f5ae4b' },
  { name: 'Green', light: '#2f9e5b', dark: '#5fd08a' },
  { name: 'Blue', light: '#2f74d0', dark: '#6cabff' },
  { name: 'Purple', light: '#8a56c9', dark: '#b995f2' },
];

/** The palette number, from 0, of the color that shows the selection. */
export const selectionColor = 4;

const darkScheme = matchMedia('(prefers-color-scheme: dark)');

/**
 * Whether the page is dark: it follows the tab, except that `showOnLight` can hold it light,
 * through the attribute deepscape://theme.css goes by.
 */
function isDark() {
  return darkScheme.matches && document.documentElement.dataset.theme !== 'light';
}

/** Holds the page light or lets it follow the tab; the caller redraws what has colors. */
export function showOnLight(light) {
  if (light) document.documentElement.dataset.theme = 'light';
  else delete document.documentElement.dataset.theme;
}

/** The CSS color to show color number `index` (from 0) in, on the page's background. */
export function shownColor(index) {
  return palette[index][isDark() ? 'dark' : 'light'];
}

/** The ink of the other scheme, which stands out against this one's ink. */
export function contrastColor() {
  return palette[0][isDark() ? 'light' : 'dark'];
}

export function onSchemeChange(callback) {
  darkScheme.addEventListener('change', callback);
}
