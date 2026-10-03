// Runs in the radio's owned pane on YouTube pages, in the app's isolated world:
// `deepscape` is the pane runtime, not the page's. It reports whether the
// station is playing (as events, and to the page's `state` call), and drops the
// video to its lowest quality — the pane is a radio, nobody watches it.

const media = () => document.querySelector('video, audio');

// 'playing', 'paused', or 'loading' while there's no media yet or it buffers.
function stateOf(m) {
  if (!m) return 'loading';
  if (m.paused || m.ended) return 'paused';
  return m.readyState > 2 ? 'playing' : 'loading';
}

// Media events don't bubble, so listen in the capture phase.
const reports = { playing: 'playing', waiting: 'loading', pause: 'paused', ended: 'paused' };
for (const [type, state] of Object.entries(reports)) {
  document.addEventListener(type, () => deepscape.post({ type: 'state', state }), true);
}

deepscape.handle('state', () => ({ state: stateOf(media()) }));

// Lowest quality, picked through the player's settings menu — the one control
// YouTube honors for the session. Once per page load, after playback starts,
// so the menu exists.
let qualitySet = false;
document.addEventListener('playing', () => {
  if (qualitySet) return;
  qualitySet = true;
  setTimeout(selectLowestQuality, 2000);
}, true);

function selectLowestQuality() {
  const settings = document.querySelector('.ytp-settings-button');
  if (!settings) return;
  const wasOpen = settings.classList.contains('ytp-settings-button-open');
  if (!wasOpen) settings.click();
  setTimeout(() => {
    const menu = document.querySelector('.ytp-settings-menu');
    const items = menu ? [...menu.querySelectorAll('.ytp-menuitem')] : [];
    const quality = items.find((item) => /quality/i.test(item.textContent || ''));
    if (!quality) return close();
    quality.click();
    setTimeout(() => {
      const options = [...document.querySelectorAll('.ytp-settings-menu .ytp-menuitem')]
        .map((item) => ({ item, height: parseInt((item.textContent || '').match(/(\d+)p/i)?.[1], 10) }))
        .filter((o) => o.height > 0)
        .sort((a, b) => a.height - b.height);
      if (options.length) options[0].item.click();
      setTimeout(close, 500);
    }, 300);
  }, 400);

  function close() {
    if (settings.classList.contains('ytp-settings-button-open')) settings.click();
  }
}
