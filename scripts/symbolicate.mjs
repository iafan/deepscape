#!/usr/bin/env node
//
// symbolicate.mjs — resolve Deepscape's `???` frames in a macOS hang report or spindump, or in
// ~/.deepscape/exit-trace.log (written by `ExitTrace` in the same format).
//
// The shipped app is stripped, so its frames read `??? (Deepscape + 8128) [0x1025edfc0]`. Each
// release's dSYMs are kept by scripts/release.sh under ~/.deepscape-release/dsyms/<build>/; this
// finds the one whose UUID matches the binary in the report (from the report's Binary Images)
// and runs atos on every unresolved frame of that binary. libghostty is linked statically, so its
// frames resolve through the same dSYM.
//
// Usage:
//   node scripts/symbolicate.mjs <report.txt> [> out.txt]
//
// Prints each process section that contained a resolvable binary, with frames rewritten to
// `<symbol> (Deepscape + 8128) [0x1025edfc0]`. Override the dSYM store with DSYM_STORE.
//
import { execFileSync } from "node:child_process";
import { existsSync, readdirSync, readFileSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const store = process.env.DSYM_STORE ?? join(homedir(), ".deepscape-release", "dsyms");

const reportPath = process.argv[2];
if (!reportPath) {
  console.error("usage: node scripts/symbolicate.mjs <report.txt>");
  process.exit(1);
}

// UUID → DWARF file, from every stored build plus the last local archive (build/ survives until
// the next release run).
function indexDsyms() {
  const dirs = [join(root, "build", "Deepscape.xcarchive", "dSYMs")];
  if (existsSync(store)) dirs.push(...readdirSync(store).map((b) => join(store, b)));
  const byUUID = new Map();
  for (const dir of dirs.filter(existsSync)) {
    for (const dsym of readdirSync(dir).filter((f) => f.endsWith(".dSYM"))) {
      const dwarfDir = join(dir, dsym, "Contents", "Resources", "DWARF");
      if (!existsSync(dwarfDir)) continue;
      for (const file of readdirSync(dwarfDir)) {
        const path = join(dwarfDir, file);
        const out = execFileSync("dwarfdump", ["--uuid", path], { encoding: "utf8" });
        for (const m of out.matchAll(/UUID: ([0-9A-F-]+)/g)) {
          if (!byUUID.has(m[1])) byUUID.set(m[1], path);
        }
      }
    }
  }
  return byUUID;
}

// A spindump-format report repeats a Binary Images list per process, so each process section is
// resolved against its own load addresses.
const sections = readFileSync(reportPath, "utf8").split(/(?=^Process:\s)/m);
const dsyms = indexDsyms();
let printed = 0;

for (const section of sections) {
  // `0x1025ec000 - 0x1038bffff  com.ittylab.Deepscape 1.0 (1)  <6EDCFD54-…>  /Applications/…/Deepscape`
  const images = [...section.matchAll(/^\s*\*?(0x[0-9a-f]+)\s+-\s+\S+\s+.*?<([0-9A-F-]{36})>\s+(\S.*)$/gm)]
    .map((m) => ({ load: m[1], uuid: m[2], name: m[3].trim().split("/").pop() }))
    .filter((img) => dsyms.has(img.uuid));
  if (!images.length) continue;

  let text = section;
  for (const img of images) {
    const frame = new RegExp(`\\?\\?\\? \\(${img.name} \\+ \\d+\\) \\[(0x[0-9a-f]+)\\]`, "g");
    const addrs = [...new Set([...text.matchAll(frame)].map((m) => m[1]))];
    if (!addrs.length) continue;
    const symbols = execFileSync("atos",
      ["-o", dsyms.get(img.uuid), "-arch", "arm64", "-l", img.load, ...addrs],
      { encoding: "utf8" }).trimEnd().split("\n");
    const resolved = new Map(addrs.map((a, i) => [a, symbols[i].replace(` (in ${img.name})`, "")]));
    text = text.replace(frame, (match, addr) => match.replace("???", resolved.get(addr) ?? "???"));
    console.error(`${img.name} ${img.uuid}: resolved ${addrs.length} address(es) with ${dsyms.get(img.uuid)}`);
  }
  process.stdout.write(text);
  printed++;
}

if (!printed) {
  console.error(`No binary in ${reportPath} matches a dSYM in ${store} or build/ (${dsyms.size} indexed).`);
  process.exit(1);
}
