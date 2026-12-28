// Every other language: reads the whole project, remembers types, members, functions and variables,
// and works out what stands before the dot from declarations. No compiler, but it knows the user's own code.
import { serve, select, nothing } from "./shared.js";
import { languageOf, extensionOf } from "./languages.js";

const reserved = new Set(("if else for while switch case return new throw catch try do in is as await yield using lock sizeof typeof delete goto "
  + "break continue default not and or elif elsif unless until when where func fun fn def class struct enum interface protocol extension let var val const "
  + "static final public private protected internal import package from with import include guard defer select go chan range assert super this self "
  + "true false nil null none end then begin void typedef template typename operator friend extern").split(" "));
const typeKinds = { class: "class", struct: "class", record: "class", actor: "class", object: "class", interface: "interface", protocol: "interface",
  trait: "interface", enum: "enum", module: "namespace", namespace: "namespace", package: "namespace" };

/// Same length as the text, with comments and strings blanked. `open` tells whether the end lies inside one.
function strip(text, language) {
  if (!language) return { code: text, open: false };
  const out = [];
  let at = 0, start = 0, open = false;
  const blank = (from, to) => { out.push(text.slice(start, from), text.slice(from, to).replace(/[^\n]/g, " ")); start = at = to; };
  const { line = [], block = [], quotes = "" } = language;
  while (at < text.length) {
    const pair = block.find(([begin]) => text.startsWith(begin, at));
    if (pair) {
      const end = text.indexOf(pair[1], at + pair[0].length);
      if (end < 0) { blank(at, text.length); open = true; break; }
      blank(at, end + pair[1].length);
    } else if (line.some((mark) => text.startsWith(mark, at)) && !(text[at] === "#" && /[$\w{]/.test(text[at - 1] ?? ""))) {
      const end = text.indexOf("\n", at);
      if (end < 0) { blank(at, text.length); open = true; break; }
      blank(at, end);
    } else if (quotes.includes(text[at])) {
      const quote = text[at];
      let end = at + 1;
      while (end < text.length && text[end] !== quote && (text[end] !== "\n" || quote === "`")) end += text[end] === "\\" ? 2 : 1;
      if (end >= text.length) { blank(at + 1, text.length); open = true; break; }
      if (text[end] === "\n") at = end; else blank(at + 1, end), at = start = end, out.push(quote), at = start = end + 1;
    } else at++;
  }
  out.push(text.slice(start));
  return { code: out.join(""), open };
}

function closing(code, from, begin, end) {
  let depth = 0;
  for (let at = from; at < code.length; at++) {
    if (code[at] === begin) depth++;
    else if (code[at] === end && --depth === 0) return at;
  }
  return code.length;
}

function lineStart(code, at) { return code.lastIndexOf("\n", at - 1) + 1; }

/// End of the body that starts after `from`.
function bodyEnd(code, from, language) {
  if (language.until) {
    language.until.lastIndex = from;
    return language.until.exec(code)?.index ?? code.length;
  }
  if (language.scope === "brace") {
    for (let at = from; at < code.length; at++) {
      if (code[at] === "{") return closing(code, at, "{", "}");
      if (code[at] === ";" || (code[at] === "\n" && /^\s*\n|^\s*(?:@|\}|\w+[ \t]+\w+|\w+\()/.test(code.slice(at + 1, at + 80)) )) return at;
    }
    return code.length;
  }
  if (language.scope === "none") return from;
  if (language.scope === "indent") {
    const indent = /^[ \t]*/.exec(code.slice(lineStart(code, from)))[0].length;
    let at = code.indexOf("\n", from);
    while (at >= 0 && at < code.length) {
      const next = code.indexOf("\n", at + 1);
      const row = code.slice(at + 1, next < 0 ? code.length : next);
      if (row.trim() && /^[ \t]*/.exec(row)[0].length <= indent) return at;
      if (next < 0) return code.length;
      at = next;
    }
  }
  return code.length;
}

/// "Optional<Foo.Bar>" -> "Bar", lists and unknowns -> null
function typeName(type) {
  if (!type) return null;
  let name = type.trim().replace(/^(?:const|final|static|mut|ref|out|in|any|some|dyn|impl|new|unsigned|struct|enum|class)\s+/g, "").replace(/^[&*?\\]+/, "").trim();
  const wrapped = /^(?:Optional|Option|Box|Arc|Rc|Ref|RefCell|Cell|Mutex|shared_ptr|std::shared_ptr|unique_ptr|std::unique_ptr|Result|Future|Task|Lazy|State|Binding)<([^,<>]+(?:<.*>)?).*>/.exec(name);
  if (wrapped) name = wrapped[1].trim();
  name = /^[A-Za-z_][\w.:\\]*/.exec(name)?.[0].split(/\.|::|\\/).filter(Boolean).pop();
  return name || null;
}

const all = function* (pattern, code) {
  if (!pattern) return;
  pattern.lastIndex = 0;
  for (let match = pattern.exec(code); match; match = pattern.exec(code)) {
    if (match[0] === "") pattern.lastIndex++;
    yield match;
  }
};

/// Everything declared in one file.
function read(path, text) {
  const language = languageOf(path);
  const { code } = strip(text, language);
  const symbols = [], types = [], functions = [];
  const add = (name, kind, at, more = {}) => {
    if (!name || (reserved.has(name) && !more.member)) return null;
    const symbol = { name, kind, at, path, ...more };
    symbols.push(symbol);
    return symbol;
  };
  const words = new Map();
  for (const [word] of code.matchAll(new RegExp(language?.word ? `[A-Za-z_]${language.word}{2,}` : "[\\p{L}_$][\\p{L}\\p{N}_$]{2,}", "gu"))) words.set(word, (words.get(word) ?? 0) + 1);
  const dotted = new Map();
  for (const match of code.matchAll(/(?:\.|->|::)([A-Za-z_]\w+)(\s*\()?/g)) {
    const entry = dotted.get(match[1]) ?? { count: 0, call: false };
    entry.count++; entry.call ||= !!match[2];
    dotted.set(match[1], entry);
  }
  if (extensionOf(path).match(/^(css|scss|sass|less|html|htm|vue|svelte)$/)) {
    for (const [, name] of text.matchAll(/\.(-?[A-Za-z_][\w-]*)(?=[^{};\n]*\{|\s*,\s*$)/gm)) add(name, "css", 0, { css: true });
    for (const [, list] of text.matchAll(/\bclass(?:Name)?\s*=\s*"([^"{}]*)"/g)) for (const name of list.split(/\s+/)) if (name) add(name, "css", 0, { css: true });
    for (const [, name] of text.matchAll(/(--[\w-]+)\s*:/g)) add(name, "variable", 0);
  }
  if (!language) return { path, text, code, language, symbols, types, functions, words, dotted };

  for (const pattern of language.types ?? []) for (const match of all(pattern, code)) {
    const { n, k, p } = match.groups;
    if (!n || reserved.has(n)) continue;
    const name = n.split(/\.|::/).pop();
    const parents = (p ?? "").split(/[,\s]+/).map((part) => part.replace(/[<(].*$/, "")).map(typeName)
      .filter((parent) => parent && !/^(?:extends|implements|with|on|where|public|private|protected|virtual|and)$/.test(parent));
    const at = match.index + match[0].lastIndexOf(n);
    const extension = k === "extension" || match[0].startsWith("impl") || k === "implementation";
    const type = { name, from: match.index, to: bodyEnd(code, match.index + match[0].length, language), parents, isEnum: k === "enum", at };
    types.push(type);
    if (!extension) add(name, typeKinds[k?.toLowerCase()] ?? "class", at, { isType: true });
  }

  const addFunction = (name, at, type, receiver) => {
    const open = code.indexOf("(", at + name.length);
    const near = open >= 0 && /^[\s<\w,:>\[\]]*$/.test(code.slice(at + name.length, open)) && open - at < 200;
    const close = near ? closing(code, open, "(", ")") : at + name.length;
    const returned = type ?? (near && language.returns ? language.returns.exec(code.slice(close + 1, close + 160))?.groups?.t : null);
    const entry = { name, from: at, header: close, to: bodyEnd(code, close, language) };
    functions.push(entry);
    add(name, "function", at, { type: typeName(returned), isFunction: true, receiver, member: true });
  };
  for (const pattern of language.functions ?? []) for (const match of all(pattern, code)) {
    const { n, r } = match.groups;
    if (n && (r || !reserved.has(n))) addFunction(n, match.index + match[0].lastIndexOf(n), null, r);
  }
  if (language.cStyle) {
    // Type name(…) { or ; – told apart from calls by what stands before and after.
    for (const match of code.matchAll(/([A-Za-z_]\w*)\s*\(/g)) {
      const name = match[1];
      if (reserved.has(name)) continue;
      let front = code.slice(lineStart(code, match.index), match.index);
      const owner = language.scoped?.exec(front)?.[1];
      if (owner) front = front.replace(language.scoped, "");
      const isConstructor = types.some((type) => type.name === name && type.from < match.index && match.index < type.to);
      const result = /([\w.:]+(?:<[^;(){}]*>)?(?:\[\])*)[\s*&?]+$/.exec(front)?.[1];
      if (!result && !isConstructor && !owner) continue;
      if (result && reserved.has(result) && !["void", "static", "final"].includes(result)) continue;
      const close = closing(code, code.indexOf("(", match.index), "(", ")");
      if (!/^\s*(?:const|override|final|noexcept|async\*?|sync\*|throws[\w\s,.]*|public|external|view|payable|returns\s*\([^)]*\)|->[^{;]*|:[^{;]*)*\s*(?:\{|;|=>|=\s*(?:0|default|delete))/.test(code.slice(close + 1, close + 200))) continue;
      if (!isConstructor) addFunction(name, match.index, result === "void" ? "" : result, owner);
      else functions.push({ name, from: match.index, header: close, to: bodyEnd(code, close, language) });
    }
    for (const match of code.matchAll(/(?<=^|[\s(,;{])((?:[A-Za-z_][\w.:]*)(?:<[^;=(){}\n]*>)?(?:\[\])*)(?:\s*[*&?]+\s*|\s+)([A-Za-z_]\w*)(?=\s*(?:[;,)=:]|\[|$))(?:\s*=\s*(?:new\s+)?([A-Z]\w*)\s*(?:<[^>]*>)?\()?/gm)) {
      const [, type, name, built] = match;
      if (reserved.has(type)) continue;
      add(name, "variable", match.index + match[0].indexOf(name, type.length), { type: typeName(/^(?:var|auto)$/.test(type) ? built : type) });
    }
    for (const match of code.matchAll(/\b(?:var|auto|val|let)[\s*&]+(\w+)\s*=\s*(?:new\s+|await\s+|std::make_\w+<)?([A-Z]\w*)?/g)) add(match[1], "variable", match.index + 4, { type: match[2] ?? null });
    for (const type of types) if (type.isEnum) {
      const body = code.slice(code.indexOf("{", type.from) + 1, type.to).split(";")[0];
      for (const match of body.matchAll(/(?:^|,)\s*([A-Za-z_]\w*)/g)) add(match[1], "constant", type.to - 1, { container: type.name });
    }
  }
  for (const pattern of language.variables ?? []) for (const match of all(pattern, code)) {
    const { n, t, v, call, r } = match.groups;
    if (!n) continue;
    const at = match.index + match[0].indexOf(n);
    const name = n.replace(/^self\./, "");
    add(name, "variable", at, { type: typeName(t ?? v), call: call?.split(".").pop(), receiver: r, attribute: n.startsWith("self.") || /^@/.test(n) });
  }
  for (const pattern of [language.fields]) for (const match of all(pattern, code))
    if (types.some((type) => type.from < match.index && match.index < type.to)) add(match.groups.n, "variable", match.index + match[0].indexOf(match.groups.n), { type: typeName(match.groups.t), field: true });
  for (const match of all(language.cases, code)) if (types.some((type) => type.isEnum && type.from < match.index && match.index < type.to)) 
    for (const [, name] of match.groups.n.replace(/\([^)]*\)/g, "").matchAll(/(?:^|,)\s*(\w+)/g)) add(name, "constant", match.index + match[0].indexOf(name, 1));
  for (const match of all(language.macros, code)) add(match.groups.n, "constant", match.index);
  for (const match of all(language.typedefs, code)) add(match.groups.n, "class", match.index, { isType: true });
  for (const match of all(language.symbols, code)) for (const [, name] of match.groups.list.matchAll(/:(\w+)/g)) add(name, "variable", match.index);
  if (language.columns) for (const type of types) {
    const open = code.indexOf("(", type.at);
    if (open < 0) continue;
    for (const [, name] of code.slice(open + 1, closing(code, open, "(", ")")).matchAll(/(?:^|,)\s*[`"\[]?(\w+)/g))
      if (!/^(?:primary|foreign|unique|constraint|check|index|key)$/i.test(name)) add(name, "variable", type.at, { container: type.name });
  }
  for (const [list, header] of functions.map((entry) => [language.parameters ? [...all(language.parameters, code.slice(entry.from, entry.header + 1))] : [], entry]))
    for (const match of list) add(match.groups.n, "variable", header.from + match.index + match[0].indexOf(match.groups.n), { type: typeName(match.groups.t), parameterOf: header });

  // Who owns what: the innermost type and function around each declaration.
  const innermost = (list, at, self = -1) => list.reduce((best, entry) => (entry.from < at && at < entry.to && entry.at !== self && (!best || entry.from > best.from) ? entry : best), null);
  for (const symbol of symbols) {
    if (symbol.css) continue;
    const type = innermost(types, symbol.at, symbol.isType ? symbol.at : -1);
    const scope = symbol.parameterOf ?? (functions.length ? innermost(functions, symbol.at) : null);
    symbol.container ??= symbol.receiver ?? (type?.name || null);
    symbol.scope = symbol.isType || symbol.attribute || symbol.receiver || (scope && type && scope.from < type.from) ? null : scope;
    if (symbol.isFunction && scope?.name === symbol.name && scope.from === symbol.at) symbol.scope = null;
    if (symbol.container && !symbol.scope && !symbol.isType) symbol.kind = symbol.kind === "function" ? "method" : symbol.kind === "variable" ? "property" : symbol.kind;
  }
  return { path, text, code, language, symbols, types, functions, words, dotted };
}

/// `a.b(1).c` right before the position, as ["a", "b", "c"]; null when the start is something else, e.g. a literal.
function chain(code, end, sigil) {
  const parts = [];
  let at = end;
  while (true) {
    while (/\s/.test(code[at - 1] ?? "")) at--;
    let isCall = false;
    while (code[at - 1] === ")" || code[at - 1] === "]" || /[?!]/.test(code[at - 1] ?? "")) {
      if (/[?!]/.test(code[at - 1])) { at--; continue; }
      const [begin, finish] = code[at - 1] === ")" ? ["(", ")"] : ["[", "]"];
      let depth = 0, from = at - 1;
      for (; from >= 0; from--) { if (code[from] === finish) depth++; else if (code[from] === begin && --depth === 0) break; }
      if (from < 0) return null;
      if (begin === "[") return null;
      at = from; isCall = true;
    }
    const word = /[A-Za-z_]\w*$/.exec(code.slice(Math.max(0, at - 80), at))?.[0];
    if (!word) return null;
    at -= word.length;
    const prefix = /^[$@%]$/.test(code[at - 1] ?? "") ? code[at - 1] : "";
    if (prefix) at--;
    if (prefix === "@" && code[at - 1] === "@") at--;
    parts.unshift({ name: prefix + word, isCall });
    const separator = /(?:\?\.|&\.|\?->|->|::|\.)\s*$/.exec(code.slice(Math.max(0, at - 12), at));
    if (!separator || (sigil && prefix)) return parts;
    at -= separator[0].length;
  }
}

serve(async () => {
  let files = new Map();
  let last = null;
  let project = null;

  const load = (path, text) => {
    const known = files.get(path);
    if (known?.text === text) return known;
    const file = read(path, text);
    files.set(path, file);
    project = null;
    return file;
  };

  /// Lookup tables over all files that belong to the same language.
  const overview = (language) => {
    if (project?.language === language) return project;
    const members = new Map(), parents = new Map(), global = [], dotted = new Map(), words = new Map();
    for (const file of files.values()) {
      if (file.language !== language && file.language && language) continue;
      for (const type of file.types) parents.set(type.name, new Set([...(parents.get(type.name) ?? []), ...type.parents]));
      for (const symbol of file.symbols) {
        if (symbol.scope || symbol.css) continue;
        if (symbol.container) {
          if (!members.has(symbol.container)) members.set(symbol.container, new Map());
          const list = members.get(symbol.container);
          if (!list.has(symbol.name) || (!list.get(symbol.name).type && symbol.type)) list.set(symbol.name, symbol);
        }
        if (!symbol.container || symbol.isType) global.push(symbol);
      }
      for (const [word, { count, call }] of file.dotted) {
        const entry = dotted.get(word) ?? { count: 0, call: false };
        dotted.set(word, { count: entry.count + count, call: entry.call || call });
      }
      for (const [word, count] of file.words) words.set(word, (words.get(word) ?? 0) + count);
    }
    return (project = { language, members, parents, global, dotted, words });
  };

  const membersOf = (view, type, seen = new Set()) => {
    if (!type || seen.has(type)) return [];
    seen.add(type);
    const own = [...(view.members.get(type)?.values() ?? [])];
    return own.concat([...(view.parents.get(type) ?? [])].flatMap((parent) => membersOf(view, parent, seen)));
  };

  const visible = (file, position) => file.symbols.filter((symbol) => symbol.at < position && !symbol.css
    && (!symbol.scope || (symbol.scope.from <= position && position <= symbol.scope.to)));

  const typeOf = (view, file, position, parts) => {
    const enclosing = file.types.reduce((best, type) => (type.from < position && position <= type.to && (!best || type.from > best.from) ? type : best), null)?.name
      ?? file.functions.filter((entry) => entry.from < position && position <= entry.to).map((entry) => file.symbols.find((symbol) => symbol.isFunction && symbol.at === entry.from)?.container).pop();
    let type = null;
    parts.forEach(({ name, isCall }, index) => {
      const find = (list) => list.findLast((symbol) => symbol.name === name && (symbol.type || symbol.call));
      if (index === 0) {
        if (file.language?.self?.test(name) || /^(?:this|self)$/.test(name)) { type = enclosing; return; }
        if (/^super$/.test(name)) { type = [...(view.parents.get(enclosing) ?? [])][0]; return; }
        if (view.members.has(name) || view.parents.has(name)) { type = name; return; }
        const symbol = find(visible(file, position)) ?? find(membersOf(view, enclosing)) ?? find(view.global);
        type = symbol?.type ?? (symbol?.call ? find(view.global.filter((entry) => entry.name === symbol.call)) ?? view.global.find((entry) => entry.name === symbol.call) : null)?.type ?? null;
        return;
      }
      if (view.members.has(name) && index < parts.length && /^[A-Z]/.test(name)) { type = name; return; }
      if (isCall && name === "new") return;
      type = find(membersOf(view, type))?.type ?? null;
    });
    return type;
  };

  const present = (from, typed, candidates) => {
    const unique = new Map();
    for (const symbol of candidates) if ((symbol.name.length > 1 || symbol.path) && symbol.name !== typed && !unique.has(symbol.name)) unique.set(symbol.name, symbol);
    const picked = select([...unique.values()], typed, (symbol) => symbol.name);
    last = picked.items;
    return { from, complete: picked.complete, items: picked.items.map((symbol, index) => ({ l: symbol.name, k: symbol.kind === "css" ? "class" : symbol.kind, i: index,
      ...(symbol.container && !symbol.isType ? { d: symbol.container } : {}) })) };
  };

  return {
    setFiles(json) {
      const wanted = JSON.parse(json);
      for (const path of [...files.keys()]) if (!(path in wanted)) { files.delete(path); project = null; }
      for (const [path, text] of Object.entries(wanted)) load(path, text);
    },

    complete({ path, text, position, explicit }) {
      const language = languageOf(path);
      const front = text.slice(0, position);
      const word = language?.word ?? "[\\p{L}\\p{N}_]";
      let typed = new RegExp(`${word}*$`, "u").exec(front)[0];
      if (language?.sigil && language.sigil.includes(front[position - typed.length - 1] ?? " ")) typed = front[position - typed.length - 1] + typed;
      if (/^@{1,2}$/.test(front[position - typed.length - 1] ?? "") && /rb$/.test(path)) typed = /@{1,2}\w*$/.exec(front)[0];
      const from = position - typed.length;
      const file = load(path, text);
      const view = overview(language);
      const extension = extensionOf(path);

      if (/^(html|htm|vue|svelte|php|erb)$/.test(extension) && /\bclass(?:Name)?\s*=\s*"[^"]*$/.test(front.slice(-400))) {
        const name = /[\w-]*$/.exec(front)[0];
        return present(position - name.length, name, [...files.values()].flatMap((entry) => entry.symbols.filter((symbol) => symbol.css)));
      }
      const { code, open } = strip(front, language);
      if (open && !explicit) return nothing;
      const separator = (language?.separators ?? /(?:\?\.|\.)$/).exec(code.slice(0, from).trimEnd());
      if (separator) {
        if (/\d\.$/.test(code.slice(0, from)) || /\.\.$/.test(code.slice(0, from))) return nothing;
        const parts = chain(code, from - (code.slice(0, from).length - code.slice(0, from).trimEnd().length) - separator[0].length, language?.sigil);
        const type = parts ? typeOf(view, file, position, parts) : null;
        const known = membersOf(view, type).filter((symbol) => !symbol.name.startsWith("@"));
        if (known.length) return present(from, typed, known);
        // Type unknown: what the project uses after a dot, most frequent first.
        const used = [...view.dotted].sort((a, b) => b[1].count - a[1].count).map(([name, { call }]) => ({ name, kind: call ? "method" : "property" }));
        const declared = [...view.members.values()].flatMap((list) => [...list.values()]);
        const details = new Map(declared.map((symbol) => [symbol.name, symbol]));
        const guesses = [...used.map((entry) => details.get(entry.name) ?? entry), ...declared];
        return present(from, typed, guesses.length ? guesses : view.global);
      }
      if ((!typed && !explicit) || /^\d/.test(typed)) return nothing;
      const enclosing = typeOf(view, file, position, [{ name: "self" }]);
      const near = visible(file, position).reverse();
      const spoken = [...file.words, ...[...view.words].filter(([, count]) => count > 1).sort((a, b) => b[1] - a[1])];
      return present(from, typed, [
        ...near.filter((symbol) => symbol.scope), ...membersOf(view, enclosing), ...near, ...file.symbols.filter((symbol) => !symbol.scope && !symbol.css),
        ...view.global, ...(language?.columns ? [...view.members.values()].flatMap((list) => [...list.values()]) : []), ...spoken.map(([name]) => ({ name, kind: "text" })),
      ]);
    },

    describe(index) {
      const symbol = last?.[index];
      const file = symbol?.path && files.get(symbol.path);
      if (!file || symbol.css) return "";
      const start = lineStart(file.text, symbol.at), end = file.text.indexOf("\n", symbol.at);
      return `${file.text.slice(start, end < 0 ? undefined : end).trim().replace(/\s*\{$/, "")}\n\n${symbol.path}`;
    },

    change: () => null,
  };
});
