// TypeScript and JavaScript: Microsoft's own language service, working on the project's files in memory.
import ts from "typescript";
import { serve, select, nothing } from "./shared.js";

const kinds = { class: "class", interface: "interface", enum: "enum", "enum member": "constant", function: "function",
  "local function": "function", method: "method", property: "property", getter: "property", setter: "property",
  const: "constant", let: "variable", var: "variable", "local var": "variable", parameter: "variable", alias: "variable",
  module: "namespace", type: "type", "type parameter": "type", keyword: "keyword", string: "text",
  directory: "text", script: "text" };
const triggers = new Set([".", "\"", "'", "`", "/", "@", "<", "#"]);
const preferences = { includeCompletionsForModuleExports: true, includeCompletionsWithInsertText: true,
  includeCompletionsForImportStatements: true, allowIncompleteCompletions: true };
const formatting = ts.getDefaultFormatCodeSettings("\n");

serve(async () => {
  const library = new Map(Object.entries(await (await fetch("./library.json")).json()));
  const files = new Map();       // "/path" -> { text, version }
  const folders = new Set();
  let configs = new Map();       // folder -> compiler options from tsconfig.json / jsconfig.json
  let options = {};
  let projectVersion = 0;
  let last = null;

  const read = (name) => files.get(name)?.text ?? library.get(name);
  const put = (name, text) => {
    const old = files.get(name);
    if (old?.text === text) return;
    files.set(name, { text, version: (old?.version ?? 0) + 1 });
    projectVersion++;
  };
  const listFolders = () => {
    folders.clear();
    for (const name of [...files.keys(), ...library.keys()])
      for (let at = name.lastIndexOf("/"); at > 0; at = name.lastIndexOf("/", at - 1)) {
        const folder = name.slice(0, at);
        if (folders.has(folder)) break;
        folders.add(folder);
      }
  };

  const host = {
    getCompilationSettings: () => options,
    getProjectVersion: () => String(projectVersion),
    getScriptFileNames: () => [...files.keys()].filter((name) => /\.[cm]?[jt]sx?$/.test(name)),
    getScriptVersion: (name) => String(files.get(name)?.version ?? 0),
    getScriptSnapshot: (name) => { const text = read(name); return text === undefined ? undefined : ts.ScriptSnapshot.fromString(text); },
    getCurrentDirectory: () => "/",
    getDefaultLibFileName: (settings) => `/lib/${ts.getDefaultLibFileName(settings)}`,
    fileExists: (name) => files.has(name) || library.has(name),
    readFile: read,
    directoryExists: (name) => name === "/" || folders.has(name.replace(/\/$/, "")),
    getDirectories: () => [],
    useCaseSensitiveFileNames: () => true,
  };
  const service = ts.createLanguageService(host);

  const optionsFor = (name) => {
    const base = { target: ts.ScriptTarget.ESNext, module: ts.ModuleKind.ESNext,
      moduleResolution: ts.ModuleResolutionKind.Bundler, allowJs: true, checkJs: false, jsx: ts.JsxEmit.Preserve,
      strict: true, esModuleInterop: true, allowSyntheticDefaultImports: true, skipLibCheck: true,
      experimentalDecorators: true, resolveJsonModule: true, types: ["node", "react", "react-dom"] };
    for (let at = name.lastIndexOf("/"); at >= 0; at = name.lastIndexOf("/", at - 1)) {
      const found = configs.get(name.slice(0, at));
      if (found) return { ...base, ...found };
      if (at === 0) break;
    }
    return base;
  };

  return {
    setFiles(json) {
      const wanted = JSON.parse(json);
      const names = new Set();
      const newConfigs = new Map();
      for (const [path, text] of Object.entries(wanted)) {
        const name = `/${path}`;
        if (/(^|\/)[tj]sconfig[^/]*\.json$/.test(name)) {
          const folder = name.slice(0, name.lastIndexOf("/"));
          const settings = ts.parseConfigFileTextToJson(name, text).config?.compilerOptions;
          if (!settings || (newConfigs.has(folder) && !/\/[tj]sconfig\.json$/.test(name))) continue;
          const found = {};
          if (settings.baseUrl || settings.paths) found.baseUrl = new URL(settings.baseUrl ?? ".", `file://${folder}/`).pathname.replace(/(.)\/$/, "$1");
          if (settings.paths) found.paths = settings.paths;
          if (settings.strict === false) found.strict = false;
          newConfigs.set(folder, found);
          continue;
        }
        names.add(name);
        put(name, text);
      }
      for (const name of [...files.keys()]) if (!names.has(name)) { files.delete(name); projectVersion++; }
      configs = newConfigs;
      listFolders();
    },

    complete({ path, text, position, explicit }) {
      const name = `/${path}`;
      const isNew = !files.has(name);
      put(name, text);
      if (isNew) listFolders();
      const wanted = optionsFor(name);
      if (JSON.stringify(wanted) !== JSON.stringify(options)) { options = wanted; projectVersion++; }

      const typed = /[\w$]*$/.exec(text.slice(0, position))[0];
      const before = text[position - 1];
      if (!explicit && !typed && !triggers.has(before)) return nothing;
      const found = service.getCompletionsAtPosition(name, position,
        { ...preferences, triggerCharacter: !explicit && !typed ? before : undefined });
      if (!found) return nothing;
      const span = found.optionalReplacementSpan;
      const from = span && span.start <= position ? span.start : position - typed.length;
      const entries = found.entries.slice().sort((a, b) => (a.sortText < b.sortText ? -1 : a.sortText > b.sortText ? 1 : a.name.localeCompare(b.name)));
      const picked = select(entries, text.slice(from, position), (entry) => entry.filterText ?? entry.name);
      last = { name, position, from, entries: picked.items };
      return { from, complete: picked.complete && !found.isIncomplete, items: picked.items.map((entry, index) => ({
        l: entry.name, k: kinds[entry.kind] ?? "text", i: index,
        ...(entry.hasAction || entry.replacementSpan || entry.insertText ? { x: true } : {}),
        ...(entry.sourceDisplay ? { d: ts.displayPartsToString(entry.sourceDisplay) } : {}) })) };
    },

    describe(index) {
      const details = detailsOf(index);
      if (!details) return "";
      return [ts.displayPartsToString(details.displayParts), ts.displayPartsToString(details.documentation)].filter(Boolean).join("\n\n");
    },

    change(index) {
      const entry = last?.entries[index];
      if (!entry) return null;
      const target = entry.replacementSpan ?? { start: last.from, length: last.position - last.from };
      const edits = [{ from: target.start, to: Math.max(target.start + target.length, last.position), text: entry.insertText ?? entry.name }];
      if (entry.hasAction) {
        for (const action of detailsOf(index)?.codeActions ?? [])
          for (const change of action.changes)
            if (change.fileName === last.name)
              for (const edit of change.textChanges)
                if (edit.span.start + edit.span.length <= edits[0].from) edits.push({ from: edit.span.start, to: edit.span.start + edit.span.length, text: edit.newText });
      }
      return { edits };
    },
  };

  function detailsOf(index) {
    const entry = last?.entries[index];
    return entry && service.getCompletionEntryDetails(last.name, last.position, entry.name, formatting, entry.source, preferences, entry.data);
  }
});
