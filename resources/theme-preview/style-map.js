// Which settings style each part of the preview: the entries of the theme editor's click menu.
// `scripts/check-theme-preview.mjs` checks that every color and typography setting is reachable.
//
// An item is { label, key }, `key` being a setting key without a light/dark suffix, or
// { separator: true }. An item with `familyFrom` names whichever font family the picker setting
// at that key selects, which only the editor knows.

const color = (label, name) => ({ label, key: `colors.${name}` });
const type = (label, name) => ({ label, key: `typography.${name}` });

const syntax = {
  kw: 'Keyword', str: 'String', cmt: 'Comment', fn: 'Function', var: 'Variable', typ: 'Type',
  con: 'Constant', num: 'Number', op: 'Operator', pun: 'Punctuation', prp: 'Property',
  atr: 'Attribute', tag: 'Tag', esc: 'Escape', rgx: 'Regex', ns: 'Namespace', blt: 'Builtin',
  par: 'Parameter', ctor: 'Constructor', lbl: 'Label',
};

// What colors an element itself, by selector. The element nearest to the click that matches one
// is the one described; of several matching the same element, the first.
export const colorRules = [
  ['.t-cursor', [color('Cursor text', 'terminalCursorText'), color('Cursor', 'terminalCursor')]],
  ['.match-active', [color('Match text', 'matchFg'), color('Current match', 'matchActiveBg')]],
  ['.match', [color('Match text', 'matchFg'), color('Match background', 'matchBg')]],
  ['.sel', [color('Selected text', 'selectionFg'), color('Selection background', 'selectionBg')]],
  ...Array.from({ length: 16 }, (_, i) => [`.ansi-${i}`, [color(`ANSI color ${i}`, `terminalAnsi${i}`)]]),
  ...Object.entries(syntax).map(([cls, name]) => [`.s-${cls}`, [color(name, `syntax${name}`)]]),
  ['.terminal', [color('Text color', 'fg')]],
  ['pre', [color('Text color', 'syntaxVariable')]],
  ['code', [color('Text color', 'inlineCodeFg'), color('Background', 'inlineCodeBg')]],
  ['a', [color('Link color', 'link')]],
  ['strong', [color('Text color', 'heading')]],
  ['h1', [color('Text color', 'heading')]],
  ['h2', [color('Text color', 'textSecondary')]],
  ['h3', [color('Text color', 'textSecondary')]],
  ['p', [color('Text color', 'fg')]],
];

// What the element stands on.
export const surfaceRules = [
  ['.terminal', [color('Terminal background', 'bg')]],
  ['pre', [color('Code background', 'codeBg'), color('Code border', 'codeBorder')]],
];
export const pageSurface = [color('Page background', 'bg')];

function block(name, baseSize) {
  return [
    type('Font', `${name}Font`),
    { label: 'Font family', familyFrom: `typography.${name}Font` },
    type('Base font size', baseSize),
    type('Size', `${name}Size`),
    type('Line height', `${name}LineHeight`),
    type('Weight', `${name}Weight`),
    type('Margin above', `${name}MarginTop`),
    type('Margin below', `${name}MarginBottom`),
  ];
}

export const typographyRules = [
  ['.terminal', [
    type('Font family', 'fontMono'),
    type('Font size', 'terminalFontSize'),
    type('Weight', 'terminalFontWeight'),
    type('Line height', 'terminalLineHeight'),
  ]],
  ['pre', block('code', 'fontSizeMono')],
  // Inline code takes its weight, line height and margins from the text around it.
  ['code', block('code', 'fontSizeMono').slice(0, 4)],
  ['h1', block('heading', 'fontSizeAccent')],
  ['h2', block('subheading', 'fontSizeAccent')],
  ['h3', block('subheading', 'fontSizeAccent')],
  ['p', block('paragraph', 'fontSizeRegular')],
];

// The element a click on `target` is about, and its menu items.
export function describe(target, pane) {
  const nearest = (rules) => {
    for (let el = target; el && el !== pane; el = el.parentElement) {
      const rule = rules.find(([selector]) => el.matches(selector));
      if (rule) return { element: el, items: rule[1] };
    }
    return null;
  };
  const colors = nearest(colorRules);
  if (!colors) return { element: pane, items: [color('Text color', 'fg'), ...pageSurface] };
  const surface = nearest(surfaceRules)?.items ?? pageSurface;
  const typography = nearest(typographyRules)?.items ?? [];
  return {
    element: colors.element,
    items: [...colors.items, ...surface, ...(typography.length ? [{ separator: true }] : []), ...typography],
  };
}
