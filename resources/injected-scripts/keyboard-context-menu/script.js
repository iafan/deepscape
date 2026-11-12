// Keyboard-opened context menu. See Deepscape/KeyboardContextMenu.swift for the header and
// KeyboardContextMenuController for the native side. Runs in the isolated
// `DeepscapeKeyboardContextMenu` world, in every frame, at document start.
(function () {
  // Until when the next right-click is Deepscape's own (Date.now() ms). Native arms every frame
  // just before it sends the click; only the frame the click lands in consumes the arm, so it
  // also expires on its own, leaving a later real right-click in another frame to the page.
  var armedUntil = 0;

  window.__dsArmContextMenu = function () { armedUntil = Date.now() + 1000; };

  // Keeps the armed click's events from the page's handlers, so a page that draws its own
  // context menu (cancelling `contextmenu`, or acting on a right-button press) can't replace
  // the browser's. Propagation is stopped but the default isn't prevented, so WebKit still
  // opens its menu. Registered on window in the capture phase at document start, so it runs
  // before any listener a page script adds.
  function intercept(e) {
    if (Date.now() >= armedUntil) return;
    if (e.type !== 'contextmenu' && e.button !== 2) return;
    e.stopImmediatePropagation();
    if (e.type === 'contextmenu') armedUntil = 0;
  }
  ['pointerdown', 'mousedown', 'contextmenu'].forEach(function (type) {
    window.addEventListener(type, intercept, true);
  });

  try { window.webkit.messageHandlers.keyboardContextMenu.postMessage('register'); } catch (e) {}
})();
