#!/usr/bin/env node
//
// build-ghostty.mjs — build GhosttyKit.xcframework from ghostty/ with Deepscape's overlay
// (ghostty-ext/) applied, and install it plus the shell-integration scripts.
//
// The overlay is applied only for the duration of the build: the touched upstream files are
// restored afterwards (and before, in case a previous run was interrupted), so ghostty/ stays
// a pristine upstream checkout that `git pull` and the check-libghostty skill can diff cleanly.
// A successful install records the built commit as the local ref refs/deepscape/built.
//
// Usage (from anywhere):
//   node scripts/build-ghostty.mjs [--pull]
//
//   --pull   fast-forward ghostty/ to origin/main before building
//
import { execFileSync } from "node:child_process";
import { cpSync, existsSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const ghostty = join(root, "ghostty");
const ext = join(root, "ghostty-ext");
const patchesDir = join(ext, "patches");
// Where the overlay's Zig sources land; ghostty-ext/patches import them from this path.
const overlayDest = join(ghostty, "src", "deepscape");
const extHeader = "ghostty_deepscape.h";
const frameworkDest = join(root, "Deepscape", "Frameworks", "GhosttyKit.xcframework");
const shellIntegrationDest = join(root, "resources", "ghostty", "shell-integration");
// Every symbol the overlay exports; checked in the built library so a missing import patch
// fails here instead of at Deepscape's link step.
const extSymbols = [
  "_ghostty_config_load_string",
  "_ghostty_deepscape_experimental",
  "_ghostty_deepscape_set_osc8_hover",
  "_ghostty_deepscape_set_program_status_cb",
  "_ghostty_deepscape_surface_set_hold_cursor",
  "_ghostty_deepscape_viewport_links",
  "_ghostty_deepscape_viewport_links_free",
];

const env = { ...process.env, DEVELOPER_DIR: "/Applications/Xcode.app/Contents/Developer" };

function run(cmd, args, opts = {}) {
  console.log(`$ ${cmd} ${args.join(" ")}`);
  return execFileSync(cmd, args, { cwd: ghostty, env, stdio: "inherit", ...opts });
}

function git(...args) {
  return execFileSync("git", args, { cwd: ghostty, encoding: "utf8" });
}

const patches = readdirSync(patchesDir).filter((f) => f.endsWith(".patch")).sort()
  .map((f) => join(patchesDir, f));

// Upstream files the patches modify, from their `+++ b/<path>` headers.
const patchedFiles = [...new Set(patches.flatMap((p) =>
  [...readFileSync(p, "utf8").matchAll(/^\+\+\+ b\/(.+)$/gm)].map((m) => m[1])))];

// From HEAD, not the index: `git apply --3way` stages what it applies, so restoring from the
// index would keep the patch.
function restoreUpstream() {
  if (patchedFiles.length) git("checkout", "HEAD", "--", ...patchedFiles);
  rmSync(overlayDest, { recursive: true, force: true });
}

if (!existsSync(ghostty)) {
  console.error("ghostty/ not found — clone it first: git clone https://github.com/ghostty-org/ghostty.git");
  process.exit(1);
}

restoreUpstream();
if (process.argv.includes("--pull")) run("git", ["pull", "--ff-only"]);
const builtCommit = git("rev-parse", "HEAD").trim();
console.log(`Building libghostty ${builtCommit.slice(0, 9)} with the Deepscape overlay`);

try {
  cpSync(join(ext, "src"), overlayDest, { recursive: true });
  for (const p of patches) {
    try {
      run("git", ["apply", "--3way", p]);
    } catch {
      // Thrown rather than process.exit() so the finally below still restores upstream.
      throw new Error(`${p} no longer applies to this ghostty revision — update the patch.`);
    }
  }
  // -Dstrip=false keeps DWARF in the static library (`fast` strips by default), so the
  // Deepscape dSYM that release.sh archives resolves Ghostty's frames in hang reports instead
  // of only its nearest exported ghostty_* symbol. The shipped binary is stripped either way.
  // -Dsentry=false leaves out Ghostty's crash handler (on by default for macOS). It catches
  // crashes of the whole host process, and a stack overflow in Deepscape left only its empty
  // dump and no macOS crash report.
  run("zig", ["build", "-Doptimize=fast", "-Dstrip=false", "-Dsentry=false",
    "-Demit-xcframework=true", "-Demit-macos-app=false", "-Dxcframework-target=native"]);
} finally {
  restoreUpstream();
}

// Install the framework, with the overlay header added to each slice's GhosttyKit module so
// Swift sees it through `import GhosttyKit`.
const builtFramework = join(ghostty, "macos", "GhosttyKit.xcframework");
rmSync(frameworkDest, { recursive: true, force: true });
cpSync(builtFramework, frameworkDest, { recursive: true });
for (const slice of readdirSync(frameworkDest, { withFileTypes: true }).filter((d) => d.isDirectory())) {
  const sliceDir = join(frameworkDest, slice.name);
  const headers = join(sliceDir, "Headers");
  if (!existsSync(headers)) continue;
  cpSync(join(ext, "include", extHeader), join(headers, extHeader));
  const modulemap = join(headers, "module.modulemap");
  const map = readFileSync(modulemap, "utf8");
  if (!map.includes(extHeader)) {
    const patched = map.replace(/(umbrella header "ghostty\.h"\n)/, `$1    header "${extHeader}"\n`);
    if (patched === map) throw new Error(`${modulemap}: no umbrella header line to extend`);
    writeFileSync(modulemap, patched);
  }
  for (const lib of readdirSync(sliceDir).filter((f) => f.endsWith(".a"))) {
    const symbols = execFileSync("nm", ["-gUj", join(sliceDir, lib)],
      { encoding: "utf8", maxBuffer: 256 * 1024 * 1024 });
    const missing = extSymbols.filter((s) => !new RegExp(`^${s}$`, "m").test(symbols));
    if (missing.length) throw new Error(`${lib} is missing overlay exports: ${missing.join(", ")}`);
  }
}

// Shell-integration scripts must match the embedded libghostty version; `-R`-style copy
// keeps the hidden zsh/.zshenv.
rmSync(shellIntegrationDest, { recursive: true, force: true });
cpSync(join(ghostty, "zig-out", "share", "ghostty", "shell-integration"), shellIntegrationDest,
  { recursive: true });

// Records which upstream commit the installed framework came from; check-ghostty.mjs diffs
// against it. Set only after a complete install, so a failed build keeps the previous value.
git("update-ref", "refs/deepscape/built", builtCommit);

console.log(`\nInstalled ${frameworkDest}\nRefreshed ${shellIntegrationDest}\nRebuild Deepscape next.`);
