#!/usr/bin/env node
//
// symbolicate.mjs — resolve Deepscape's frames in a macOS crash report (.ips), a hang report or
// spindump, or ~/.deepscape/exit-trace.log (written by `ExitTrace` in the hang report's format).
//
// The shipped app is stripped, so its frames have no names: a text report's read
// `??? (Deepscape + 8128) [0x1025edfc0]`, and a crash report's hold only an offset. Each
// release's dSYMs are kept by scripts/release.sh under ~/.deepscape-release/dsyms/<build>/; this
// finds the one whose UUID matches the binary in the report (from the report's Binary Images)
// and runs atos on every unresolved frame of that binary. libghostty is linked statically, so its
// frames resolve through the same dSYM.
//
// Usage:
//   node scripts/symbolicate.mjs <report> [> out.txt]
//
// A text report prints as it was, less the process sections without a resolvable binary, with
// frames rewritten to `<symbol> (Deepscape + 8128) [0x1025edfc0]`. A crash report is JSON, so it
// prints as readable text: what went wrong, then each thread's frames, the crashed thread first.
// Override the dSYM store with DSYM_STORE.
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
  console.error("usage: node scripts/symbolicate.mjs <report>");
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

// The symbols at `addrs` (hex strings) in the binary `img` ({ name, uuid, load }), by address.
function resolve(img, addrs) {
  const dsym = dsyms.get(img.uuid);
  const symbols = execFileSync("atos", ["-o", dsym, "-arch", "arm64", "-l", img.load, ...addrs],
    { encoding: "utf8" }).trimEnd().split("\n");
  console.error(`${img.name} ${img.uuid}: resolved ${addrs.length} address(es) with ${dsym}`);
  return new Map(addrs.map((a, i) => [a, symbols[i].replace(` (in ${img.name})`, "")]));
}

// Prints a text report's process sections that hold a resolvable binary; returns whether any did.
// A spindump-format report repeats a Binary Images list per process, so each process section is
// resolved against its own load addresses.
function symbolicateText(report) {
  let printed = false;
  for (const section of report.split(/(?=^Process:\s)/m)) {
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
      const resolved = resolve(img, addrs);
      text = text.replace(frame, (match, addr) => match.replace("???", resolved.get(addr) ?? "???"));
    }
    process.stdout.write(text);
    printed = true;
  }
  return printed;
}

// The body of an .ips crash report, or null for any other file. An .ips file is a one-line JSON
// header followed by a JSON body; other kinds of .ips (no threads) aren't stack reports.
function parseCrashReport(report) {
  if (!report.startsWith("{")) return null;
  try {
    const body = JSON.parse(report.slice(report.indexOf("\n") + 1));
    return body.threads && body.usedImages ? body : null;
  } catch {
    return null;
  }
}

// Prints a crash report as text; returns whether a dSYM matched one of its binaries. It prints
// either way, since the exception and the system frames are readable without one.
function symbolicateCrash(crash) {
  const hex = (n) => `0x${n.toString(16)}`;
  const images = crash.usedImages.map((img) => ({
    name: img.name ?? "???", uuid: (img.uuid ?? "").toUpperCase(), base: img.base, load: hex(img.base),
  }));
  // The exception's backtrace is where an uncaught NSException was thrown; the crashed thread
  // only shows the abort() that followed.
  const thrown = crash.lastExceptionBacktrace ?? [];
  const stacks = [thrown, ...crash.threads.map((t) => t.frames ?? [])];

  // A frame below the top holds a return address, which can belong to the next source line or,
  // after a call that never returns, the next function; the byte before it is inside the call.
  const address = (frame, index) => hex(images[frame.imageIndex].base + frame.imageOffset - (index ? 1 : 0));
  const wanted = new Map();
  for (const stack of stacks) {
    stack.forEach((frame, i) => {
      const img = images[frame.imageIndex];
      if (!dsyms.has(img?.uuid)) return;
      if (!wanted.has(img)) wanted.set(img, new Set());
      wanted.get(img).add(address(frame, i));
    });
  }
  const resolved = new Map([...wanted].map(([img, addrs]) => [img, resolve(img, [...addrs])]));

  const describe = (frame, index) => {
    const img = images[frame.imageIndex];
    if (!img) return `??? [${hex(frame.imageOffset)}]`;
    const source = frame.sourceFile ? ` (${frame.sourceFile}:${frame.sourceLine ?? "?"})` : "";
    const symbol = resolved.get(img)?.get(address(frame, index))
      ?? (frame.symbol ? `${frame.symbol} + ${frame.symbolLocation ?? 0}${source}` : "???");
    return `${symbol} (${img.name} + ${frame.imageOffset}) [${hex(img.base + frame.imageOffset)}]`;
  };
  const print = (title, frames) => {
    console.log(`\n${title}`);
    frames.forEach((frame, i) => console.log(`${String(i).padEnd(4)}${describe(frame, i)}`));
  };

  const { exception = {}, termination = {}, osVersion = {} } = crash;
  console.log(`Process: ${crash.procName} [${crash.pid}]`);
  console.log(`Crashed: ${crash.captureTime}, ${osVersion.train ?? "macOS"} (${osVersion.build ?? "?"})`);
  const cause = [exception.type, exception.signal, exception.subtype ?? exception.codes];
  console.log(`Exception: ${cause.filter(Boolean).join(", ")}`);
  if (termination.indicator) console.log(`Termination: ${termination.indicator}`);
  // Messages left by the libraries involved, such as a Swift fatalError's text.
  for (const [library, lines] of Object.entries(crash.asi ?? {})) {
    for (const line of lines) console.log(`${library}: ${line}`);
  }

  if (thrown.length) print("Exception thrown at:", thrown);
  const threads = crash.threads.map((thread, i) => ({ thread, i, crashed: i === crash.faultingThread }));
  threads.sort((a, b) => b.crashed - a.crashed);
  for (const { thread, i, crashed } of threads) {
    const label = thread.queue ?? thread.name;
    let title = `Thread ${i}${crashed ? " crashed" : ""}${label ? ` (${label})` : ""}:`;
    // A stack overflow's report leaves out the middle of the recursion.
    for (const { hottestElided, coldestElided, depth } of thread.recursionInfoArray ?? []) {
      title += `\n    recursion ${depth} levels deep; `
        + `frames ${hottestElided}-${coldestElided} of ${thread.originalLength} left out`;
    }
    print(title, thread.frames ?? []);
  }

  console.log("\nBinary Images:");
  const used = new Set(stacks.flat().map((frame) => images[frame.imageIndex]).filter(Boolean));
  for (const img of used) console.log(`${img.load}  ${img.name}  <${img.uuid}>`);
  return resolved.size > 0;
}

const report = readFileSync(reportPath, "utf8");
const dsyms = indexDsyms();
const crash = parseCrashReport(report);
if (!(crash ? symbolicateCrash(crash) : symbolicateText(report))) {
  console.error(`No binary in ${reportPath} matches a dSYM in ${store} or build/ (${dsyms.size} indexed).`);
  // Not process.exit(), which can cut off a crash report still being written to a pipe.
  process.exitCode = 1;
}
