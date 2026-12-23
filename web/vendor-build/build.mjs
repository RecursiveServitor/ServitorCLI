// Rebuilds the offline layout-engine bundles in ../public/vendor from the pinned npm packages.
// Usage (from this directory): npm ci --ignore-scripts && npm run build
import { build } from "esbuild";
import { mkdirSync, readFileSync, writeFileSync, existsSync } from "node:fs";
import { dirname, join, relative, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const targets = [
  { name: "dagre", entry: "dagre-entry.js", out: "dagre/dagre.bundle.js" },
  { name: "d3-dag", entry: "d3-dag-entry.js", out: "d3-dag/d3-dag.bundle.js", global: "ServitorD3Dag" },
];

function packageRoot(file) {
  let dir = dirname(file);
  while (dir !== dirname(dir)) {
    if (existsSync(join(dir, "package.json")) && /node_modules$/.test(dirname(dir)) ||
        existsSync(join(dir, "package.json")) && /node_modules$/.test(dirname(dirname(dir)))) {
      const json = JSON.parse(readFileSync(join(dir, "package.json"), "utf8"));
      if (json.name) return { dir, json };
    }
    dir = dirname(dir);
  }
  return null;
}

for (const target of targets) {
  const outfile = resolve(here, "../public/vendor", target.out);
  const result = await build({
    entryPoints: [join(here, target.entry)], outfile, bundle: true, format: "iife", platform: "browser",
    target: "es2020", minify: true, legalComments: "none", metafile: true, logLevel: "warning",
    ...(target.global ? { globalName: target.global } : {}),
  });
  const packages = new Map();
  for (const input of Object.keys(result.metafile.inputs)) {
    const found = packageRoot(resolve(here, input));
    if (found) packages.set(found.json.name, found);
  }
  // Dagre's published ESM already embeds graphlib, so esbuild cannot list it as a separate input.
  if (target.name === "dagre") {
    const dir = join(here, "node_modules/@dagrejs/graphlib");
    packages.set("@dagrejs/graphlib", { dir, json: JSON.parse(readFileSync(join(dir, "package.json"), "utf8")) });
  }
  const sections = [...packages.values()].sort((a, b) => a.json.name.localeCompare(b.json.name)).map(({ dir, json }) => {
    const file = ["LICENSE", "LICENSE.md", "LICENSE.txt", "LICENCE", "license", "license.md", "license.txt"].map((name) => join(dir, name)).find(existsSync);
    return "## " + json.name + " " + json.version + " (" + json.license + ")\n\n" +
      (file ? readFileSync(file, "utf8").trim() : "No license file is shipped; SPDX license: " + json.license) + "\n";
  });
  writeFileSync(join(dirname(outfile), "LICENSES.md"),
    "# Licenses of code bundled into " + relative(resolve(here, "../public"), outfile) + "\n\n" + sections.join("\n"));
  console.log(target.name + ": " + [...packages.keys()].join(", "));
}
