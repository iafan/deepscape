#!/usr/bin/env node
//
// docs-toc.mjs — keep the documentation's reading order in sync with docs/toc.txt.
//
// docs/toc.txt lists every page under docs/user/ and docs/webapi/ in reading order, one path per
// line (relative to docs/), indented to show nesting. Each unindented entry starts its own
// sequence. This script:
//
//   1. reports pages that exist but aren't listed in the TOC,
//   2. reports TOC entries whose file doesn't exist,
//   3. makes the last paragraph of every listed page a "Next:" line linking to the following page
//      of its sequence — titled by that page's first "# " heading — and removes it from the last
//      page of a sequence.
//
// Run it after adding, removing, renaming or reordering pages. It exits with status 1 when the TOC
// and the files disagree, or, with --check, when any "Next:" line would change; nothing is written
// in --check mode.
//
// Usage (from anywhere):
//   node scripts/docs-toc.mjs [--check]
//
import { readFileSync, writeFileSync, readdirSync, existsSync, statSync } from "node:fs";
import { dirname, join, relative, posix } from "node:path";
import { fileURLToPath } from "node:url";

const docs = join(dirname(fileURLToPath(import.meta.url)), "..", "docs");
const tocPath = join(docs, "toc.txt");
// The folders whose pages must all appear in the TOC.
const scannedDirs = ["user", "webapi"];
const check = process.argv.includes("--check");

// A "Next:" paragraph as this script writes it; matched at the very end of a page so a link a page
// mentions in passing is never touched.
const nextParagraph = /\n+Next: \[[^\]\n]*\]\([^)\n]*\)\s*$/;

/** The TOC's sequences: each an ordered list of paths (relative to docs/, forward slashes). */
function readToc() {
  const sequences = [];
  for (const raw of readFileSync(tocPath, "utf8").split("\n")) {
    const line = raw.replace(/\s+$/, "");
    if (!line.trim() || line.trimStart().startsWith("#")) continue;
    const path = line.trim();
    if (line === path) sequences.push([]); // unindented: a new sequence
    if (sequences.length === 0) throw new Error(`toc.txt: "${path}" is indented before any top-level entry`);
    sequences.at(-1).push(path);
  }
  return sequences;
}

/** Every .md file under the scanned folders, as paths relative to docs/. */
function pagesOnDisk() {
  const found = [];
  const walk = (dir) => {
    for (const name of readdirSync(dir)) {
      const full = join(dir, name);
      if (statSync(full).isDirectory()) walk(full);
      else if (name.endsWith(".md")) found.push(relative(docs, full).split("\\").join("/"));
    }
  };
  for (const d of scannedDirs) if (existsSync(join(docs, d))) walk(join(docs, d));
  return found;
}

/** A page's title: its first level-1 heading. */
function titleOf(path) {
  const match = readFileSync(join(docs, path), "utf8").match(/^# (.+)$/m);
  if (!match) throw new Error(`${path}: no "# " heading to use as its title`);
  return match[1].trim();
}

const sequences = readToc();
const listed = sequences.flat();
let problems = 0;

const duplicates = listed.filter((p, i) => listed.indexOf(p) !== i);
for (const p of new Set(duplicates)) {
  console.error(`listed more than once in toc.txt: ${p}`);
  problems++;
}
for (const p of listed.filter((p) => !existsSync(join(docs, p)))) {
  console.error(`in toc.txt but missing on disk: ${p}`);
  problems++;
}
for (const p of pagesOnDisk().filter((p) => !listed.includes(p))) {
  console.error(`not listed in toc.txt: ${p}`);
  problems++;
}

let changed = 0;
for (const sequence of sequences) {
  const existing = sequence.filter((p) => existsSync(join(docs, p)));
  existing.forEach((path, i) => {
    const next = existing[i + 1];
    const text = readFileSync(join(docs, path), "utf8");
    const body = text.replace(nextParagraph, "").replace(/\s+$/, "");
    const link = next && posix.relative(posix.dirname(path), next);
    const updated = next ? `${body}\n\nNext: [${titleOf(next)}](${link})\n` : `${body}\n`;
    if (updated === text) return;
    changed++;
    if (check) {
      console.error(`"Next:" line out of date: ${path}`);
    } else {
      writeFileSync(join(docs, path), updated);
      console.log(`updated: ${path}`);
    }
  });
}

if (!check) console.log(`${changed} page(s) updated, ${listed.length} listed.`);
if (problems > 0 || (check && changed > 0)) process.exit(1);
