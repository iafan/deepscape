#!/usr/bin/env node
//
// update-adblock-lists.mjs — download the current uBlock Origin / EasyList filter lists into
// ~/.deepscape/adblock-rules/, which AdBlockManager watches and recompiles on change.
//
// The uBO, EasyList and RU AdList sources are the ones uBlock Origin itself fetches
// (gorhill/uBlock assets/assets.json); Peter Lowe's list comes from its own site, and URLhaus
// is the plain-domain variant. The uBO lists are its built `.min.txt` files: the raw uAssets
// sources pull most of their rules in through `!#include` directives, which FilterRuleParser
// does not follow, so a raw filters.txt silently loses filters-general and every
// filters-20xx file.
//
// Every list is downloaded and checked before any file is written, so a failed or bogus
// download (an HTML error page, an unresolved include) leaves the installed set untouched.
// Each file is written as `<name>.part` and renamed into place; the `.part` suffix keeps a
// half-written file out of AdBlockManager's `*.txt` scan. Files in the folder that aren't
// listed below are left alone.
//
// Usage (from anywhere):
//   node scripts/update-adblock-lists.mjs [--dir <path>] [--dry-run]
//
// See docs/user/browser/ad-blocking.md.
//
import { mkdirSync, renameSync, statSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";

const uAssets = "https://ublockorigin.github.io/uAssets";

const lists = {
  "ublock-filters.txt": `${uAssets}/filters/filters.min.txt`,
  "ublock-badware.txt": `${uAssets}/filters/badware.min.txt`,
  "ublock-privacy.txt": `${uAssets}/filters/privacy.min.txt`,
  "ublock-quick-fixes.txt": `${uAssets}/filters/quick-fixes.min.txt`,
  "ublock-unbreak.txt": `${uAssets}/filters/unbreak.min.txt`,
  "easylist.txt": `${uAssets}/thirdparties/easylist.txt`,
  "easyprivacy.txt": `${uAssets}/thirdparties/easyprivacy.txt`,
  "peter-lowe.txt":
    "https://pgl.yoyo.org/adservers/serverlist.php?hostformat=adblockplus&showintro=1&mimetype=plaintext",
  "urlhaus-malicious.txt": "https://malware-filter.gitlab.io/malware-filter/urlhaus-filter-online.txt",
  "ruadlist.txt": "https://raw.githubusercontent.com/dimisa-RUAdList/RUAdListCDN/main/lists/ruadlist.ubo.min.txt",
};

const args = process.argv.slice(2);
const dryRun = args.includes("--dry-run");
const dirIndex = args.indexOf("--dir");
const dir = dirIndex >= 0 ? args[dirIndex + 1] : join(homedir(), ".deepscape", "adblock-rules");
if (!dir) {
  console.error("usage: update-adblock-lists.mjs [--dir <path>] [--dry-run]");
  process.exit(2);
}

// Returns a reason the text isn't a usable filter list, or null when it is.
function problem(text) {
  if (text.length < 1000) return `only ${text.length} bytes`;
  if (/^\s*<(!doctype|html)/i.test(text)) return "got an HTML page";
  if (/^!#include /m.test(text)) return "has unresolved !#include directives";
  return null;
}

// The header date line; lists spell it `Last modified`, `Updated` or `Version`.
function stamp(text) {
  const m = text.slice(0, 2000).match(/^!\s*(?:Last modified|Updated|Version):\s*(.+)$/im);
  return m ? m[1].trim() : "no date";
}

async function download(name, url) {
  const res = await fetch(url, { signal: AbortSignal.timeout(60_000) });
  if (!res.ok) throw new Error(`${name}: HTTP ${res.status} from ${url}`);
  const text = await res.text();
  const why = problem(text);
  if (why) throw new Error(`${name}: ${why} (${url})`);
  return text;
}

const results = await Promise.allSettled(
  Object.entries(lists).map(async ([name, url]) => [name, await download(name, url)]),
);
const failures = results.filter((r) => r.status === "rejected");
if (failures.length) {
  for (const f of failures) console.error(`FAIL ${f.reason.message}`);
  console.error(`\n${failures.length} list(s) failed — nothing was written.`);
  process.exit(1);
}

if (!dryRun) mkdirSync(dir, { recursive: true });
for (const { value: [name, text] } of results) {
  const path = join(dir, name);
  let before = "new";
  try {
    before = `${(statSync(path).size / 1024).toFixed(0)} KB`;
  } catch {}
  const lines = text.split("\n").length;
  const after = `${(Buffer.byteLength(text) / 1024).toFixed(0)} KB`;
  console.log(`${name.padEnd(24)} ${before.padStart(8)} → ${after.padStart(8)}  ${String(lines).padStart(6)} lines  ${stamp(text)}`);
  if (!dryRun) {
    writeFileSync(`${path}.part`, text);
    renameSync(`${path}.part`, path);
  }
}
console.log(dryRun ? "\nDry run — nothing written." : `\nUpdated ${results.length} list(s) in ${dir}`);
