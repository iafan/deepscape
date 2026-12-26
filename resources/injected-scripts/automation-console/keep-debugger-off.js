// Runs in the front end of an inspector connected to read a page's console (`AutomationPage+Console`),
// before the front end's own scripts. Those turn the debugger on, at the start and after each
// navigation, and then a `debugger` line in the site's code stops the page, with nobody to resume it.
(function () {
  if (window.__dsKeepsDebuggerOff !== undefined) return;
  var host = window.InspectorFrontendHost;
  if (!host) return;
  var send = host.sendMessageToBackend.bind(host);
  var filtered = function (message) {
    if (!/Debugger\.(enable|setPauseOn|pause|setBreakpoint)/.test(message)) send(message);
  };
  Object.defineProperty(host, "sendMessageToBackend", { value: filtered, configurable: true });
  // The reader waits for this, so a front end that couldn't be changed isn't used.
  window.__dsKeepsDebuggerOff = host.sendMessageToBackend === filtered;
})();
