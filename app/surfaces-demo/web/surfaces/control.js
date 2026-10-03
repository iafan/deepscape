// Runs in the app's owned panes on the hosts the manifest matches, in an
// isolated world: `deepscape` is the pane runtime, not the page's.

deepscape.handle('title', () => document.title);

deepscape.handle('text', ({ limit } = {}) => (document.body ? document.body.innerText : '').slice(0, limit || 200));

const media = () => document.querySelector('video, audio');

deepscape.handle('play', async () => {
  const m = media();
  if (!m) throw new Error('No media on this page');
  await m.play();
  return { paused: m.paused };
});

deepscape.handle('pause', () => {
  const m = media();
  if (!m) throw new Error('No media on this page');
  m.pause();
  return { paused: m.paused };
});

// Media events don't bubble, so listen in the capture phase.
for (const type of ['play', 'pause', 'ended']) {
  document.addEventListener(type, (e) => deepscape.post({ type: 'media', event: type, src: e.target.currentSrc }), true);
}

document.addEventListener('DOMContentLoaded', () => deepscape.post({ type: 'ready', title: document.title }));
