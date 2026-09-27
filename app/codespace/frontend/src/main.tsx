import "./find";
import { createRoot } from "react-dom/client";
import "./style.css";
import { App } from "./App";
import type { GraphData } from "./types";

async function loadAndRender(root: HTMLElement, loadUrl: string) {
  const resp = await fetch(loadUrl);
  if (!resp.ok) {
    root.innerHTML = `<div style="padding:20px;color:#f55">Failed to load graph data: ${resp.status}</div>`;
    return;
  }

  const data: GraphData = await resp.json();
  createRoot(root).render(<App data={data} />);
}

async function main() {
  const root = document.getElementById("app")!;

  // Derive load URL from current page URL: /{token}/{uuid}/ → /{token}/{uuid}/load
  const path = window.location.pathname.replace(/\/$/, "");
  const loadUrl = path + "/load";

  await loadAndRender(root, loadUrl);

  // Listen for file-change notifications from the plugin host.
  window.addEventListener("message", (e) => {
    // The tab's args changed: reload on them (see argsMessage in main.go).
    if (e.data && e.data.type === "args") {
      location.replace("?" + e.data.query);
      return;
    }
    if (e.data && e.data.type === "fetch" && e.data.url === "load") {
      loadAndRender(root, loadUrl);
    }
  });
}

main();
