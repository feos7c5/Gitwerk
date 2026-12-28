// Python: basedpyright in a worker, spoken to with the language server protocol.
import { serve, select, nothing } from "./shared.js";

const kinds = [null, "text", "method", "function", "function", "property", "variable", "class", "interface", "namespace",
  "property", "text", "constant", "enum", "keyword", "text", "text", "text", "text", "text", "constant", "constant",
  "class", "property", "keyword", "type"];
const ROOT = "/project";
const uri = (path) => `file://${ROOT}/${path.split("/").map(encodeURIComponent).join("/")}`;

class Server {
  constructor() {
    this.waiting = new Map();
    this.nextID = 1;
    this.workers = [];
    this.open = new Map();   // path -> { version, text }
    this.main = this.boot({ mode: "foreground" }, []);
    this.main.addEventListener("message", ({ data }) => this.receive(data));
  }

  boot(message, transfer) {
    const worker = new Worker("./pyright.worker.js");
    this.workers.push(worker);
    worker.addEventListener("error", (event) => this.fail(new Error(event.message || "Worker")));
    worker.addEventListener("message", ({ data }) => {
      if (data?.type === "browser/newWorker") this.boot({ mode: "background", initialData: data.initialData, port: data.port }, [data.port]);
    });
    worker.postMessage({ type: "browser/boot", ...message }, transfer);
    return worker;
  }

  fail(error) {
    for (const { reject } of this.waiting.values()) reject(error);
    this.waiting.clear();
  }

  receive(message) {
    if (!message || message.jsonrpc !== "2.0") return;
    if (message.method && message.id !== undefined) {
      const result = message.method === "workspace/configuration"
        ? message.params.items.map((item) => (/analysis/.test(item.section ?? "") ? settings.analysis : { analysis: settings.analysis }))
        : null;
      this.main.postMessage({ jsonrpc: "2.0", id: message.id, result });
    } else if (message.id !== undefined && this.waiting.has(message.id)) {
      const { resolve, reject } = this.waiting.get(message.id);
      this.waiting.delete(message.id);
      if (message.error) reject(new Error(message.error.message)); else resolve(message.result);
    }
  }

  request(method, params) {
    const id = this.nextID++;
    return new Promise((resolve, reject) => {
      this.waiting.set(id, { resolve, reject });
      this.main.postMessage({ jsonrpc: "2.0", id, method, params });
    });
  }

  notify(method, params) { this.main.postMessage({ jsonrpc: "2.0", method, params }); }

  async start(files) {
    const mapped = Object.fromEntries(Object.entries(files).map(([path, text]) => [`${ROOT}/${path}`, text]));
    await this.request("initialize", {
      processId: null, rootUri: `file://${ROOT}`, workspaceFolders: [{ uri: `file://${ROOT}`, name: "project" }],
      initializationOptions: { files: mapped },
      capabilities: {
        workspace: { configuration: true, workspaceFolders: true },
        textDocument: { completion: { completionItem: { snippetSupport: false, documentationFormat: ["plaintext"],
          resolveSupport: { properties: ["documentation", "detail", "additionalTextEdits"] } }, contextSupport: true } },
      },
    });
    this.notify("initialized", {});
    this.notify("workspace/didChangeConfiguration", { settings: {} });
  }

  setText(path, text) {
    const known = this.open.get(path);
    if (!known) {
      this.open.set(path, { version: 1, text });
      this.notify("textDocument/didOpen", { textDocument: { uri: uri(path), languageId: "python", version: 1, text } });
    } else if (known.text !== text) {
      known.version++;
      known.text = text;
      this.notify("textDocument/didChange", { textDocument: { uri: uri(path), version: known.version }, contentChanges: [{ text }] });
    }
  }

  stop() { this.workers.forEach((worker) => worker.terminate()); this.fail(new Error("stopped")); }
}

const settings = { analysis: { typeCheckingMode: "off", autoImportCompletions: true, autoSearchPaths: true,
  useLibraryCodeForTypes: true, diagnosticMode: "openFilesOnly", logLevel: "Error" } };

serve(async () => {
  let server = null;
  let files = {};
  let last = null;

  const start = async () => {
    server?.stop();
    server = new Server();
    await server.start(files);
  };

  // Offset <-> line and character
  const toPosition = (text, offset) => {
    const before = text.slice(0, offset);
    return { line: before.split("\n").length - 1, character: offset - (before.lastIndexOf("\n") + 1) };
  };
  const toOffset = (text, { line, character }) => {
    let at = 0;
    for (let count = 0; count < line; count++) {
      const next = text.indexOf("\n", at);
      if (next < 0) return text.length;
      at = next + 1;
    }
    return Math.min(at + character, text.length);
  };
  const plain = (documentation) => (typeof documentation === "string" ? documentation : documentation?.value ?? "")
    .replace(/^```\w*\n?|```$/gm, "").trim();
  const resolved = async (index) => {
    const item = last?.items[index];
    if (!item) return null;
    return (item.resolved ??= await server.request("completionItem/resolve", item.source));
  };

  return {
    async setFiles(json) {
      const wanted = JSON.parse(json);
      const names = Object.keys(wanted);
      const changed = names.filter((path) => files[path] !== wanted[path]);
      const sameSet = server && names.length === Object.keys(files).length && names.every((path) => path in files);
      files = wanted;
      // A few edited files are handed over as open documents, anything bigger is a fresh start.
      if (sameSet && changed.length <= 20) changed.filter((path) => path.endsWith(".py")).forEach((path) => server.setText(path, wanted[path]));
      else await start();
    },

    async complete({ path, text, position, explicit }) {
      if (!server) await start();
      const typed = /[\p{L}\p{N}_]*$/u.exec(text.slice(0, position))[0];
      const before = text[position - 1];
      const afterKeyword = /\b(import|from|as|in|is|not|and|or|return)\s$/.test(text.slice(Math.max(0, position - 12), position));
      if (!explicit && !typed && !".\"'[@".includes(before ?? " ") && !afterKeyword) return nothing;
      if (/^\d/.test(typed)) return nothing;
      server.setText(path, text);
      const answer = await server.request("textDocument/completion", {
        textDocument: { uri: uri(path) }, position: toPosition(text, position),
        context: !explicit && !typed && ".\"'[@".includes(before) ? { triggerKind: 2, triggerCharacter: before } : { triggerKind: 1 } });
      const list = Array.isArray(answer) ? answer : answer?.items ?? [];
      list.sort((a, b) => ((a.sortText ?? a.label) < (b.sortText ?? b.label) ? -1 : 1));
      const from = position - typed.length;
      const picked = select(list, typed, (item) => item.filterText ?? item.label);
      last = { text, from, position, items: picked.items.map((source) => ({ source })) };
      return { from, complete: picked.complete && !answer?.isIncomplete, items: picked.items.map((item, index) => ({
        l: item.label, k: kinds[item.kind] ?? "text", i: index,
        ...(item.additionalTextEdits || item.textEdit || item.insertText || item.labelDetails?.description ? { x: true } : {}),
        ...(item.labelDetails?.description ? { d: item.labelDetails.description } : {}) })) };
    },

    async describe(index) {
      const item = await resolved(index);
      return [item?.detail, plain(item?.documentation)].filter(Boolean).join("\n\n");
    },

    async change(index) {
      const item = await resolved(index);
      if (!item) return null;
      const range = item.textEdit?.range ?? item.textEdit?.replace;
      const edits = [{ from: range ? toOffset(last.text, range.start) : last.from, to: last.position,
                       text: item.textEdit?.newText ?? item.insertText ?? item.label }];
      for (const edit of item.additionalTextEdits ?? [])
        edits.push({ from: toOffset(last.text, edit.range.start), to: toOffset(last.text, edit.range.end), text: edit.newText });
      return { edits };
    },
  };
});
