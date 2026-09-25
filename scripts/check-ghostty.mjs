#!/usr/bin/env node
//
// check-ghostty.mjs — fetch upstream libghostty and report whether it brings anything worth
// rebuilding GhosttyKit.xcframework for. Driven by the check-libghostty skill, which turns
// this report into a verdict.
//
// Two ranges are reported:
//   - new since last check (refs/deepscape/checked..origin/main): commit list, relevant files,
//     and full C-API hunks, so each check reviews only what arrived since the previous one;
//   - since the built commit (built..origin/main): relevant-file stat and flags only, so a
//     change reviewed earlier but not yet built still counts towards the rebuild verdict.
// Both markers are local refs inside the gitignored checkout. refs/deepscape/built is the commit
// the installed framework came from, recorded by build-ghostty.mjs; HEAD stands in until the
// first build records it. refs/deepscape/checked is initialized at the built commit and moves
// to origin/main at the end of every run (skip with --no-mark).
//
// --since <rev> replaces the last-checked marker with <rev> for a one-off summary. <rev> is a
// name under refs/deepscape/ (`--since built`) or any git revision. It leaves the marker alone:
// moving it would mark as reviewed any commits between the marker and <rev>.
//
// Usage (from anywhere):
//   node scripts/check-ghostty.mjs [--no-fetch] [--no-mark] [--since <rev>]
//
// See docs/internal/building-ghostty-framework.md.
//
import { execFileSync } from "node:child_process";
import { existsSync, mkdtempSync, readdirSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const ghostty = join(root, "ghostty");
const ext = join(root, "ghostty-ext");
const patchesDir = join(ext, "patches");
const refPrefix = "refs/deepscape/";
const checkedRef = `${refPrefix}checked`;
const builtRef = `${refPrefix}built`;

// Paths that never reach the macOS binary. A denylist on purpose: an unfamiliar new path shows
// up as relevant instead of being silently dropped. `**/*.md` needs a directory component, so
// root-level Markdown gets its own `*.md` entry.
const irrelevant = [
  ".github/**", "src/apprt/gtk/**", "src/apprt/gtk-ng/**", "src/renderer/opengl/**",
  "src/renderer/OpenGL.zig", "pkg/opengl/**", "vendor/glad/**",
  "po/**", "dist/**", "flatpak/**", "snap/**", "website/**",
  "**/*.blp", "**/*.md", "*.md",
];
const apiPaths = ["include/**", "src/apprt/embedded.zig"];
const shellPaths = ["src/shell-integration/**"];

const args = process.argv.slice(2);
const sinceIndex = args.indexOf("--since");
const since = sinceIndex === -1 ? null : args[sinceIndex + 1];
if (sinceIndex !== -1 && (!since || since.startsWith("--"))) {
  console.error("--since needs a revision (refs/deepscape/ name, sha, tag or ref).");
  process.exit(1);
}

function git(...a) {
  return execFileSync("git", a, {
    cwd: ghostty, encoding: "utf8", maxBuffer: 64 << 20, stdio: ["ignore", "pipe", "pipe"],
  }).trim();
}

function tryGit(...a) {
  try { return git(...a); } catch { return null; }
}

// Upstream files the overlay depends on, from the bullet list under "## Upstream dependencies"
// in ghostty-ext/README.md — that list is the single source of truth.
function overlayDeps() {
  const readme = readFileSync(join(ext, "README.md"), "utf8");
  const section = readme.split(/^## Upstream dependencies\s*$/m)[1]?.split(/^## /m)[0] ?? "";
  return [...section.matchAll(/^- `([^`]+)`/gm)].map((m) => m[1]);
}

function stat(range, paths) {
  return git("diff", "--stat", range, "--", ...paths);
}

function relevantStat(range) {
  return stat(range, [".", ...irrelevant.map((p) => `:(exclude)${p}`)]);
}

function section(title, body) {
  console.log(`## ${title}\n${body || "(none)"}\n`);
}

// The range under review gets commits and full C-API hunks; the cumulative range only needs
// stats, since its commits were listed by earlier checks.
function reportRange(range, deps, { full }) {
  if (full) section("Commits", git("log", "--oneline", range));
  section("Relevant files", relevantStat(range));
  const api = full ? git("diff", range, "--", ...apiPaths) : stat(range, apiPaths);
  section("C API / embed layer", api);
  section("Shell integration", stat(range, shellPaths));
  section("Overlay dependencies", stat(range, deps));
}

// Each patch must apply to origin/main; checked in a throwaway worktree so the checkout stays
// untouched.
function patchCheck() {
  const patches = readdirSync(patchesDir).filter((f) => f.endsWith(".patch")).sort();
  const dir = mkdtempSync(join(tmpdir(), "ghostty-overlay-check-"));
  git("worktree", "add", "--detach", dir, "origin/main");
  try {
    return patches.map((p) => {
      try {
        execFileSync("git", ["apply", "--check", join(patchesDir, p)], { cwd: dir, stdio: "pipe" });
        return `OK: ${p}`;
      } catch (e) {
        return `FAILS: ${p}\n${e.stderr}`;
      }
    }).join("\n");
  } finally {
    git("worktree", "remove", "--force", dir);
    rmSync(dir, { recursive: true, force: true });
  }
}

if (!existsSync(ghostty)) {
  console.error("ghostty/ not found — clone it first (see docs/internal/building-ghostty-framework.md).");
  process.exit(1);
}

if (!args.includes("--no-fetch")) git("fetch", "--quiet", "origin");

const short = (rev) => git("rev-parse", "--short", rev);
const commitOf = (rev) => tryGit("rev-parse", "--verify", "--quiet", `${rev}^{commit}`);
const recordedBuilt = commitOf(builtRef);
const built = short(recordedBuilt ?? "HEAD");
const remote = short("origin/main");
const behind = Number(git("rev-list", "--count", `${built}..origin/main`));
const isAncestor = (a, b) => tryGit("merge-base", "--is-ancestor", a, b) !== null;
if (!recordedBuilt) {
  console.log(`(${builtRef} not recorded yet — using HEAD as the built commit)\n`);
}

// A refs/deepscape/ name wins over a same-named branch or tag, so `--since built` always means
// the recorded build. The base must be on origin/main's history, or the range would also count
// commits upstream never had.
function sinceBase() {
  const rev = commitOf(refPrefix + since) ?? commitOf(since);
  if (!rev || !isAncestor(rev, "origin/main")) {
    console.error(`--since ${since}: not a commit on origin/main's history.`);
    process.exit(1);
  }
  return short(rev);
}

// The checked marker must lie between the built commit and origin/main: an upstream force-push
// can orphan it, and a rebuild past it makes it stale. A missing or invalid marker restarts at
// the built commit, so the first check reviews everything the installed framework lacks.
function checkedBase() {
  const checked = commitOf(checkedRef);
  if (!checked) {
    git("update-ref", checkedRef, built);
    console.log(`(initialized ${checkedRef} at the built commit)\n`);
  } else if (!isAncestor(checked, "origin/main") || !isAncestor(built, checked)) {
    git("update-ref", checkedRef, built);
    console.log(`(${checkedRef} was not between the built commit and origin/main — reset)\n`);
  }
  return short(checkedRef);
}

const base = since ? sinceBase() : checkedBase();
const newCount = Number(git("rev-list", "--count", `${base}..origin/main`));
// A symbolic --since (`built`, a tag) also shows the sha it resolved to.
const baseLabel = !since ? "since last check"
  : since.startsWith(base) ? `since ${base}` : `since ${since} (${base})`;

console.log(`# libghostty check
Built:         ${built}
${(since ? "Since:" : "Last checked:").padEnd(14)} ${base}
origin/main:   ${remote}
New ${baseLabel}: ${newCount} commit(s)
Behind built commit:  ${behind} commit(s)
`);

if (behind === 0 && newCount === 0) {
  console.log("Up to date: the built commit is origin/main.");
} else {
  const deps = overlayDeps();

  if (newCount === 0) {
    console.log(`Nothing new ${baseLabel}.\n`);
  } else {
    const range = `${base}..origin/main`;
    console.log(`# New ${baseLabel} (${range})\n`);
    reportRange(range, deps, { full: true });
  }

  if (base !== built) {
    const range = `${built}..origin/main`;
    console.log(`# Cumulative since built commit (${range})\n`);
    reportRange(range, deps, { full: false });
  }

  section("Overlay patches against origin/main", patchCheck());
}

if (!since && !args.includes("--no-mark")) git("update-ref", checkedRef, "origin/main");
