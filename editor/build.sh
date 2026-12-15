#!/bin/bash
# Builds the CodeMirror bundle into one self-contained HTML file for the app (works offline).
set -euo pipefail
cd "$(dirname "$0")"
npm install --no-audit --no-fund
npx esbuild src/main.js --bundle --minify --format=iife --target=safari17 --legal-comments=none --outfile=build/bundle.js
node -e '
  const fs = require("fs");
  const html = fs.readFileSync("src/index.html", "utf8");
  const js = fs.readFileSync("build/bundle.js", "utf8").replace(/<\/script/gi, "<\\/script");
  fs.writeFileSync("../Gitwerk/Resources/code-editor.html", html.replace("/*BUNDLE*/", () => js));
'
ls -lh ../Gitwerk/Resources/code-editor.html
