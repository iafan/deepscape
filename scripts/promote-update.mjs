#!/usr/bin/env node
//
// promote-update.mjs — retarget an existing channel manifest at a new channel's zip URL.
//
// Called by scripts/promote.sh. Promotion republishes an already-signed build under a different
// channel, so nothing is rebuilt or re-signed: the Ed25519 signature covers the raw zip bytes, not
// the URL, and stays valid when the same zip is served from another folder. The only field that
// must change is `zipURL`, which has to point at wherever the zip is actually served (the promoted
// copy in the target channel's folder), because that channel prunes independently of the source.
//
// Usage:
//   node scripts/promote-update.mjs --in <source manifest.json> --out <manifest.json> \
//        --url <public zip URL in the target channel> [--jsonp <manifest.js>] [--callback <name>]
//
import { readFileSync, writeFileSync } from "node:fs";

function arg(name, fallback = undefined) {
  const i = process.argv.indexOf(`--${name}`);
  if (i !== -1 && i + 1 < process.argv.length) return process.argv[i + 1];
  return fallback;
}

const inPath = arg("in");
const outPath = arg("out");
const zipURL = arg("url");
const jsonpPath = arg("jsonp");
// Must match the callback sign-update.mjs emits, since the website loads either channel's twin the same way.
const jsonpCallback = arg("callback", "__deepscapeManifest");

for (const [flag, val] of [["--in", inPath], ["--out", outPath], ["--url", zipURL]]) {
  if (!val) {
    console.error(`promote-update: missing ${flag}`);
    process.exit(1);
  }
}

const manifest = JSON.parse(readFileSync(inPath, "utf8"));
if (!Number.isFinite(manifest.build)) {
  console.error("promote-update: source manifest has no numeric build");
  process.exit(1);
}

// Retarget the zip at the promoted copy; every other field (build, signature, size, commitSHA,
// buildTime, pubDate) describes the same artifact and is carried through verbatim.
manifest.zipURL = zipURL;

const json = JSON.stringify(manifest, null, 2);
writeFileSync(outPath, json + "\n");
console.log(`✅ Wrote ${outPath} (build ${manifest.build}, ${manifest.shortVersion})`);

if (jsonpPath) {
  writeFileSync(jsonpPath, `window.${jsonpCallback}(${json});\n`);
  console.log(`✅ Wrote ${jsonpPath} (JSONP → window.${jsonpCallback})`);
}
