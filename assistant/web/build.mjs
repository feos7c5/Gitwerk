// Bundles the web engines into one folder each: <target>/{csharp,typescript,python,general}/index.html
import { build } from "esbuild";
import fs from "node:fs";
import path from "node:path";

const target = process.argv[2];
const here = import.meta.dirname;
const modules = path.join(here, "node_modules");

for (const engine of ["csharp", "typescript", "python", "general"]) {
  const folder = path.join(target, engine);
  fs.mkdirSync(folder, { recursive: true });
  await build({ entryPoints: [path.join(here, `${engine}.js`)], outfile: path.join(folder, "engine.js"), bundle: true, minify: true,
    format: "esm", platform: "browser", target: "safari18", legalComments: "none", logLevel: "error",
    external: ["fs", "path", "os", "crypto", "inspector", "perf_hooks", "module", "source-map-support"] });
  fs.writeFileSync(path.join(folder, "index.html"), `<!doctype html>\n<meta charset="utf-8">\n<script type="module" src="./engine.js"></script>\n`);
}

// Standard library declarations for TypeScript: the language itself and the browser, Node.js and React.
const library = {};
const collect = (folder, prefix) => {
  for (const entry of fs.readdirSync(folder, { withFileTypes: true })) {
    if (entry.name === "node_modules" || /^ts\d/.test(entry.name)) continue;
    const file = path.join(folder, entry.name);
    if (entry.isDirectory()) collect(file, `${prefix}/${entry.name}`);
    else if (/\.d\.[cm]?ts$|^package\.json$/.test(entry.name)) library[`${prefix}/${entry.name}`] = fs.readFileSync(file, "utf8");
  }
};
for (const name of fs.readdirSync(path.join(modules, "typescript/lib")))
  if (/^lib\..*d\.ts$/.test(name)) library[`/lib/${name}`] = fs.readFileSync(path.join(modules, "typescript/lib", name), "utf8");
for (const name of ["@types/node", "undici-types", "@types/react", "@types/react-dom", "csstype"])
  collect(path.join(modules, name), `/node_modules/${name}`);
fs.writeFileSync(path.join(target, "typescript/library.json"), JSON.stringify(library));

fs.copyFileSync(path.join(modules, "browser-basedpyright/dist/pyright.worker.js"), path.join(target, "python/pyright.worker.js"));
