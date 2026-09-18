#!/usr/bin/env node
//
// sign-update.mjs — sign a release zip with Ed25519 and emit the update manifest (stable.json).
//
// Called by scripts/release.sh. Signs the raw zip bytes with the private key from
// ~/.deepscape-release/update-private-key.pem, and fills the manifest's build metadata from the
// just-generated Deepscape/BuildInfo.swift (so the advertised version exactly matches what's
// compiled into the shipped app) plus CFBundleShortVersionString from the built app's Info.plist.
//
// Usage:
//   node scripts/sign-update.mjs --zip <zip> --out <manifest.json> --url <public zip URL> \
//        --app <Deepscape.app> --buildinfo <BuildInfo.swift> [--notes <text>] [--key <pem>] \
//        [--jsonp <manifest.js>] [--callback <name>]
//
// --jsonp additionally writes a JSONP twin of the manifest: a plain script that
// calls window.<callback>(<the same JSON>). The marketing website loads it via a
// <script> tag to read the manifest cross-origin, since R2's public host sends
// no CORS headers and a browser `fetch` of manifest.json is therefore blocked.
//
import { readFileSync, writeFileSync, statSync } from "node:fs";
import { createPrivateKey, sign as cryptoSign } from "node:crypto";
import { execFileSync } from "node:child_process";
import { homedir } from "node:os";
import { join } from "node:path";

function arg(name, fallback = undefined) {
  const i = process.argv.indexOf(`--${name}`);
  if (i !== -1 && i + 1 < process.argv.length) return process.argv[i + 1];
  return fallback;
}

const zipPath = arg("zip");
const outPath = arg("out");
const zipURL = arg("url");
const appPath = arg("app");
const buildInfoPath = arg("buildinfo");
const notes = arg("notes", "");
const keyPath = arg("key", join(homedir(), ".deepscape-release", "update-private-key.pem"));
const jsonpPath = arg("jsonp");
const jsonpCallback = arg("callback", "__deepscapeManifest");

for (const [flag, val] of [["--zip", zipPath], ["--out", outPath], ["--url", zipURL], ["--app", appPath], ["--buildinfo", buildInfoPath]]) {
  if (!val) {
    console.error(`sign-update: missing ${flag}`);
    process.exit(1);
  }
}

// --- Parse BuildInfo.swift (the exact values compiled into the app) ---
const buildInfo = readFileSync(buildInfoPath, "utf8");
const str = (k) => (buildInfo.match(new RegExp(`static let ${k} = "([^"]*)"`)) || [])[1] ?? "";
const bool = (k) => /= true\b/.test((buildInfo.match(new RegExp(`static let ${k} = (\\w+)`)) || [])[0] ?? "");

const build = parseInt(str("build"), 10);
const commitSHA = str("commitSHA");
const buildTime = str("buildTime");
const hasUncommittedChanges = bool("isDirty");

if (!Number.isFinite(build)) {
  console.error("sign-update: could not parse build from BuildInfo.swift");
  process.exit(1);
}

// --- shortVersion from the built app's Info.plist ---
const shortVersion = execFileSync("/usr/libexec/PlistBuddy", [
  "-c", "Print :CFBundleShortVersionString",
  join(appPath, "Contents", "Info.plist"),
]).toString().trim();

// --- Sign the raw zip bytes ---
const zipBytes = readFileSync(zipPath);
const privateKey = createPrivateKey(readFileSync(keyPath));
const signature = cryptoSign(null, zipBytes, privateKey).toString("base64"); // 64-byte Ed25519 sig

// --- Emit the manifest (omit hasUncommittedChanges when false) ---
const manifest = {
  build,
  shortVersion,
  commitSHA,
  buildTime,
  ...(hasUncommittedChanges ? { hasUncommittedChanges: true } : {}),
  zipURL,
  signature,
  size: statSync(zipPath).size,
  pubDate: new Date().toISOString(),
  ...(notes ? { notes } : {}),
};

const json = JSON.stringify(manifest, null, 2);
writeFileSync(outPath, json + "\n");
console.log(`✅ Wrote ${outPath} (build ${build}, ${shortVersion}, ${(manifest.size / 1e6).toFixed(1)} MB)`);

// JSONP twin for the website (same data, wrapped in a callback invocation).
if (jsonpPath) {
  writeFileSync(jsonpPath, `window.${jsonpCallback}(${json});\n`);
  console.log(`✅ Wrote ${jsonpPath} (JSONP → window.${jsonpCallback})`);
}
