#!/usr/bin/env node
//
// check-theme-preview.mjs — check the theme files against each other: the editor's schemas, the
// built-in presets, and the preview's click map. Fails when a color or typography setting has no
// default, or can't be reached by clicking something in the preview sample.
//
// Usage (from anywhere): node scripts/check-theme-preview.mjs
//
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const resources = join(dirname(fileURLToPath(import.meta.url)), "../resources");
const json = (path) => JSON.parse(readFileSync(join(resources, path), "utf8"));

const problems = [];
const compare = (what, have, want) => {
  for (const key of want) if (!have.has(key)) problems.push(`${what}: missing ${key}`);
  for (const key of have) if (!want.has(key)) problems.push(`${what}: unknown ${key}`);
};

const schemaKeys = (path) => new Set(json(path).flatMap((g) => g.settings.map((s) => s.key)));
const presetKeys = (path, kind) => new Set(Object.keys(json(path)[kind]).map((k) => `${kind}.${k}`));
const colors = schemaKeys("theme-editor/theme.json");
const typography = schemaKeys("theme-editor/typography.json");
compare("default-light.json", presetKeys("themes/colors/default-light.json", "colors"), colors);
compare("default-dark.json", presetKeys("themes/colors/default-dark.json", "colors"), colors);
compare("typography/default.json", presetKeys("themes/typography/default.json", "typography"), typography);

// A rule counts only if the sample holds an element it matches.
const map = await import(pathToFileURL(join(resources, "theme-preview/style-map.js")));
const html = readFileSync(join(resources, "theme-preview/index.html"), "utf8");
const sample = html.slice(html.indexOf("<template"), html.indexOf("</template>"));
const classes = new Set([...sample.matchAll(/class="([^"]+)"/g)].flatMap((m) => m[1].split(/\s+/)));
const tags = new Set([...sample.matchAll(/<([a-z][a-z0-9-]*)/g)].map((m) => m[1]));
const inSample = (selector) => selector.startsWith(".") ? classes.has(selector.slice(1)) : tags.has(selector);

const reachable = new Set(map.pageSurface.map((i) => i.key));
for (const [selector, items] of [...map.colorRules, ...map.surfaceRules, ...map.typographyRules]) {
  if (!inSample(selector)) {
    problems.push(`preview sample: nothing matches ${selector}`);
    continue;
  }
  for (const item of items) {
    if (item.key) reachable.add(item.key);
    // Any of the three families can be chosen for the text, so each is reached through it.
    if (item.familyFrom) {
      for (const family of ["Accent", "Regular", "Mono"]) reachable.add(`typography.font${family}`);
    }
  }
}
compare("preview click map", reachable, new Set([...colors, ...typography]));

if (problems.length) {
  console.error(problems.join("\n"));
  process.exit(1);
}
console.log(`ok: ${colors.size} colors and ${typography.size} typography settings have defaults and can be reached`);
