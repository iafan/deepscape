// Fills the preview page. On its own it shows the sample twice, in the app's current light and
// dark themes. Framed by the theme editor (`?editor`) it shows one, in a stylesheet the editor
// sends, and reports clicks for the editor's menu.
//
// Messages from the editor: { type: 'theme', css }.
// Messages to it: { type: 'ready' }, { type: 'inspect', items, x, y }, { type: 'dismiss' }.

import { describe } from './style-map.js';

const sample = document.getElementById('sample');

function addPane(theme, title) {
  const pane = document.createElement('div');
  pane.className = 'pane';
  pane.dataset.theme = theme;
  pane.style.background = 'var(--deepscape-bg)';
  pane.append(document.importNode(sample.content, true));
  pane.querySelector('h1').textContent = title;
  document.body.append(pane);
  return pane;
}

if (new URLSearchParams(location.search).has('editor') && window.parent !== window) {
  frameForEditor();
} else {
  addPane('light', 'Light theme');
  addPane('dark', 'Dark theme');
}

function frameForEditor() {
  // The sent stylesheet gives light and dark the same colors, so either would do here.
  const pane = addPane('light', 'Heading');
  pane.classList.add('inspecting');
  // Hidden until the first stylesheet arrives, so the app's own theme never flashes by.
  pane.style.visibility = 'hidden';

  const send = (message) => window.parent.postMessage(message, '*');
  const style = document.createElement('style');

  window.addEventListener('message', (e) => {
    if (e.source !== window.parent || e.data?.type !== 'theme') return;
    style.textContent = e.data.css;
    // Last in the head, where it wins over theme.css, including a copy refreshed later.
    document.head.append(style);
    pane.style.visibility = '';
  });

  let outlined = null;
  const outline = (el) => {
    if (el === outlined) return;
    outlined?.classList.remove('inspected');
    outlined = el;
    outlined?.classList.add('inspected');
  };
  pane.addEventListener('mousemove', (e) => {
    const { element } = describe(e.target, pane);
    outline(element === pane ? null : element);
  });
  pane.addEventListener('mouseleave', () => outline(null));

  document.addEventListener('click', (e) => {
    // A drag that selected text isn't a request for the menu.
    if (!window.getSelection().isCollapsed) return;
    const { items } = describe(pane.contains(e.target) ? e.target : pane, pane);
    send({ type: 'inspect', items, x: e.clientX, y: e.clientY });
  });
  document.addEventListener('scroll', () => send({ type: 'dismiss' }), { passive: true });
  document.addEventListener('keydown', (e) => {
    if (e.key === 'Escape') send({ type: 'dismiss' });
  });
  send({ type: 'ready' });
}
