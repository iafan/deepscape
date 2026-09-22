// Media-wake bridge. See Deepscape/MediaWakeBridge.swift for the header and the native handler.
// Loaded from the bundle via JSPreprocessor (no debug regions).
(function() {
  var mh = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.mediaWake;
  if (!mh) return;
  // Report on/off, coalesced so we only post on a transition.
  var last = false;
  function report(active) {
    if (last === active) return;
    last = active;
    try { mh.postMessage({ kind: 'video', active: active }); } catch (e) {}
  }

  // Keep the screen awake for a visible tab actually playing unmuted video (YouTube, Netflix,
  // …), the way a browser does. Muted/background hero videos are excluded.
  var playing = new Set();
  function counts(el) {
    return el instanceof HTMLVideoElement && !el.paused && !el.ended
        && !el.muted && el.readyState >= 2
        && (el.videoWidth > 0 || !!el.srcObject);
  }
  function reeval(el) {
    if (counts(el)) playing.add(el); else playing.delete(el);
    report(playing.size > 0);
  }
  // Media events don't bubble, so listen in the capture phase at the document.
  ['playing', 'play', 'pause', 'ended', 'emptied', 'volumechange', 'loadedmetadata'].forEach(function(ev) {
    document.addEventListener(ev, function(e) {
      if (e.target instanceof HTMLVideoElement) reeval(e.target);
    }, true);
  });
  // A hidden tab's video isn't keeping the visible screen awake.
  document.addEventListener('visibilitychange', function() {
    if (document.visibilityState === 'hidden') { playing.clear(); report(false); }
  });
})();
