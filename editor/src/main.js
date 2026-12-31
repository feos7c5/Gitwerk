// Kodri code editor: CodeMirror 6 with every language from @codemirror/language-data,
// autocompletion (language-aware where available, keywords and words from the document everywhere)
// and a small key row above the iOS keyboard. Talks to Swift through window.webkit.messageHandlers.kodri.
import { EditorView, keymap, lineNumbers, highlightActiveLine, highlightActiveLineGutter,
  Decoration, tooltips, gutter, gutterLineClass, GutterMarker, drawSelection, dropCursor, rectangularSelection, crosshairCursor, highlightSpecialChars } from "@codemirror/view";
import { EditorState, Compartment, StateField, StateEffect, RangeSetBuilder } from "@codemirror/state";
import { MergeView, unifiedMergeView, goToNextChunk, goToPreviousChunk, getChunks } from "@codemirror/merge";
import { defaultKeymap, history, historyKeymap, indentWithTab, undo, redo, indentMore, indentLess } from "@codemirror/commands";
import { searchKeymap, highlightSelectionMatches, openSearchPanel } from "@codemirror/search";
import { autocompletion, completionKeymap, closeBrackets, closeBracketsKeymap, completeAnyWord,
  startCompletion, insertCompletionText, pickedCompletion } from "@codemirror/autocomplete";
import { syntaxHighlighting, defaultHighlightStyle, indentOnInput, bracketMatching, foldGutter,
  foldKeymap, LanguageDescription, indentUnit } from "@codemirror/language";
import { languages } from "@codemirror/language-data";
import { oneDarkTheme, oneDarkHighlightStyle } from "@codemirror/theme-one-dark";
import { keywordCompletion } from "./keywords.js";

const post = (message) => {
  try { window.webkit.messageHandlers.kodri.postMessage(message); } catch (_) { /* outside the app */ }
};

const languageSlot = new Compartment();
const themeSlot = new Compartment();
const colorSlot = new Compartment();
const wrapSlot = new Compartment();
const readOnlySlot = new Compartment();
const fontSlot = new Compartment();
const blameSlot = new Compartment();
const completionSlot = new Compartment();

const kindBadges = { class: ["C", "#a855f7"], interface: ["I", "#0ea5b7"], enum: ["E", "#ea7a17"], constant: ["K", "#ea7a17"],
  function: ["ƒ", "#3b82f6"], method: ["M", "#3b82f6"], property: ["P", "#16a36a"], variable: ["V", "#16a36a"],
  namespace: ["N", "#8b8f98"], type: ["T", "#a855f7"], keyword: ["#", "#e0477e"], text: ["a", "#8b8f98"] };

function kindBadge(option) {
  const [letter, color] = kindBadges[option.type] ?? kindBadges.text;
  const badge = document.createElement("span");
  badge.className = "cm-kind";
  badge.style.background = color;
  badge.textContent = letter;
  badge.setAttribute("aria-hidden", "true");
  return badge;
}

/// Its own card under the list (above it when there is no room), so that it never covers the suggestions.
function placeInfo(target, list, option, info, space) {
  const height = info.bottom - info.top, width = list.right - list.left;
  const side = list.bottom + height + 6 <= space.bottom ? `top: ${list.bottom - list.top + 6}px` : `bottom: ${list.bottom - list.top}px`;
  return { style: `${side}; left: 0; width: ${width}px; max-width: none`, class: "cm-info-stacked" };
}

// A real engine knows better than keyword lists, so it answers alone.
const completion = () => autocompletion({ activateOnTyping: true, maxRenderedOptions: 60, positionInfo: placeInfo,
  icons: false, addToOptions: [{ render: kindBadge, position: 20 }],
  ...(assistant === "full" ? { override: [assistantSource] } : {}) });

let currentLanguageName = null;

// Languages whose package already completes names from the file – no extra word list there (avoids duplicates).
const nativeCompletion = new Set(["JavaScript", "TypeScript", "JSX", "TSX", "Python", "PHP", "HTML", "Vue",
  "Angular Template", "CSS", "LESS", "Sass", "SCSS", "JSON", "XML"]);
// "none": only this editor. "general": the app reads the project too. "full": a real language engine answers alone.
let assistant = "none";
const languageKeywords = keywordCompletion(() => currentLanguageName);
const afterDot = (context) => /(?:\.|->|::)\s*[\w$]*$/.test(context.state.sliceDoc(Math.max(0, context.pos - 60), context.pos));
const keywordSource = (context) => (assistant !== "none" && afterDot(context) ? null : languageKeywords(context));
const wordSource = (context) => (assistant !== "none" || nativeCompletion.has(currentLanguageName) ? null : completeAnyWord(context));

/// Asks the app (Services/CodeAssistant.swift). `call` is complete, describe or change.
const ask = async (call, values = {}) => {
  const answer = await window.webkit.messageHandlers.assistant.postMessage({ call, ...values });
  return answer ? (call === "describe" ? answer : JSON.parse(answer)) : null;
};

async function assistantSource(context) {
  if (assistant === "none") return null;
  const before = context.state.sliceDoc(Math.max(0, context.pos - 1), context.pos);
  if (!context.explicit && (!before || before === "\n" || /[\t;{})\]]/.test(before))) return null;
  let answer = null;
  try {
    answer = await ask("complete", { text: context.state.doc.toString(), position: context.pos, explicit: context.explicit });
  } catch (error) {
    post({ type: "log", message: `Completion: ${error}` });
  }
  if (!answer?.items?.length || context.aborted) return null;
  return {
    from: answer.from,
    options: answer.items.map((item) => ({
      label: item.l, type: item.k, detail: item.d,
      info: () => describe(item.i),
      apply: item.x ? (target, _, from, to) => applyChange(target, item, from, to) : item.t ?? item.l,
    })),
    filter: answer.complete,
    // With a cut-off list every further letter asks again.
    validFor: answer.complete ? /^[\p{L}\p{N}_$]*$/u : undefined,
  };
}

async function describe(index) {
  const text = await ask("describe", { index }).catch(() => null);
  if (!text) return null;
  const dom = document.createElement("div");
  dom.className = "cm-signature";
  const [signature, ...notes] = (text.length > 600 ? `${text.slice(0, 600)} …` : text).split("\n\n");
  dom.textContent = signature;
  if (notes.length) {
    const note = document.createElement("div");
    note.className = "cm-signature-note";
    note.textContent = notes.join("\n\n");
    dom.append(note);
  }
  return dom;
}

/// Suggestions that change more than the word itself: automatic imports, whole overrides.
async function applyChange(target, item, from, to) {
  const doc = target.state.doc;
  const change = await ask("change", { index: item.i }).catch(() => null);
  if (target.state.doc !== doc) return;
  const [main, ...others] = change?.edits ?? [];
  if (!main) {
    target.dispatch({ ...insertCompletionText(target.state, item.t ?? item.l, from, to), annotations: pickedCompletion.of(item) });
    return;
  }
  const insert = main.text;
  const changes = target.state.changes([{ from: main.from, to: Math.max(main.to, to), insert },
    ...others.map((edit) => ({ from: edit.from, to: edit.to, insert: edit.text }))]);
  const caret = others.length || change.caret == null ? changes.mapPos(main.from, -1) + insert.length : change.caret;
  target.dispatch({ changes, selection: { anchor: Math.min(caret, changes.newLength) }, scrollIntoView: true, userEvent: "input.complete" });
}

const extraSources = [{ autocomplete: assistantSource }, { autocomplete: keywordSource }, { autocomplete: wordSource }];

/// mode: "none", "general" or "full"
function setAssistant(mode) {
  assistant = mode;
  for (const each of allViews()) each.dispatch({ effects: completionSlot.reconfigure(completion()) });
}
let suppressChange = false;
let sendTimer = null;

function fontTheme(size) {
  return EditorView.theme({
    "&": { fontSize: `${size}px`, height: "100%" },
    ".cm-scroller": { fontFamily: "ui-monospace, SFMono-Regular, Menlo, monospace", lineHeight: "1.5" },
    ".cm-content": { paddingBottom: "45vh" },
  });
}

const baseTheme = EditorView.theme({
  "&": { backgroundColor: "transparent" },
  "&.cm-focused": { outline: "none" },
  // Opaque, so that code scrolling sideways disappears behind the line numbers.
  ".cm-gutters": { backgroundColor: "var(--page)", border: "none" },
  ".cm-line.cm-added": { backgroundColor: "rgba(46, 160, 67, 0.22)" },
  ".cm-gutterElement.cm-added": { backgroundColor: "rgba(46, 160, 67, 0.35)" },
  ".cm-line.cm-picked": { backgroundColor: "rgba(128, 128, 128, 0.2)" },
  ".cm-blame .cm-gutterElement": { padding: "0", cursor: "pointer" },
  ".cm-blame .cm-blame-cell": { height: "100%", boxSizing: "border-box", minWidth: "5.6em", padding: "0 6px 0 8px",
    fontSize: "0.78em", lineHeight: "1.92", whiteSpace: "nowrap", borderRight: "3px solid transparent" },
  "&.cm-merge-b .cm-changedLine, .cm-insertedLine, &.cm-merge-b .cm-inlineChangedLine": { backgroundColor: "rgba(46, 160, 67, 0.18)" },
  "&.cm-merge-b .cm-changedText": { background: "rgba(46, 160, 67, 0.4)" },
  "&.cm-merge-a .cm-changedLine, .cm-deletedChunk": { backgroundColor: "rgba(248, 81, 73, 0.18)" },
  "&.cm-merge-a .cm-changedText, .cm-deletedChunk .cm-deletedText": { background: "rgba(248, 81, 73, 0.4)" },
  // Suggestions: a card with rounded corners, a coloured badge per kind and the selection in the app's accent colour.
  ".cm-tooltip.cm-tooltip-autocomplete": { border: "none", background: "transparent" },
  ".cm-tooltip.cm-tooltip-autocomplete > ul": { boxSizing: "border-box", margin: "6px 0 0", padding: "5px", width: "max-content",
    minWidth: "min(240px, 80vw)", maxWidth: "min(420px, 88vw)", maxHeight: "min(32vh, 236px)", overflowY: "auto", scrollbarWidth: "none",
    fontFamily: "ui-monospace, SFMono-Regular, Menlo, monospace", fontSize: "14px",
    background: "var(--card)", border: "0.5px solid var(--card-line)", borderRadius: "14px", boxShadow: "var(--card-shadow)" },
  ".cm-tooltip.cm-tooltip-autocomplete > ul > li": { display: "flex", alignItems: "center", gap: "9px", height: "34px", boxSizing: "border-box",
    padding: "0 9px 0 6px", borderRadius: "9px", color: "var(--ink)", lineHeight: "1.2" },
  ".cm-tooltip.cm-tooltip-autocomplete > ul > li[aria-selected]": { background: "var(--accent)", color: "var(--on-accent)" },
  ".cm-completionLabel": { flex: "0 1 auto", overflow: "hidden", textOverflow: "ellipsis", whiteSpace: "nowrap" },
  ".cm-completionMatchedText": { textDecoration: "none", fontWeight: "700" },
  ".cm-completionDetail": { flex: "0 1 auto", marginLeft: "auto", paddingLeft: "10px", overflow: "hidden", textOverflow: "ellipsis", whiteSpace: "nowrap",
    font: "12px -apple-system, system-ui, sans-serif", fontStyle: "normal", opacity: "0.55" },
  "li[aria-selected] .cm-completionDetail": { opacity: "0.8" },
  ".cm-kind": { flex: "0 0 22px", height: "22px", borderRadius: "6px", color: "#fff", textAlign: "center",
    font: "600 12px/22px ui-rounded, -apple-system, system-ui, sans-serif" },
  "li[aria-selected] .cm-kind": { boxShadow: "0 0 0 1px rgba(255, 255, 255, 0.45)" },
  ".cm-tooltip.cm-completionInfo": { boxSizing: "border-box", margin: "0", padding: "9px 12px", background: "var(--card)", color: "var(--ink)",
    border: "0.5px solid var(--card-line)", borderRadius: "14px", boxShadow: "var(--card-shadow)" },
  ".cm-signature": { whiteSpace: "pre-wrap", overflowWrap: "anywhere", maxHeight: "8.5em", overflowY: "auto", fontSize: "12.5px", lineHeight: "1.4",
    fontFamily: "ui-monospace, SFMono-Regular, Menlo, monospace" },
  ".cm-signature-note": { marginTop: "5px", font: "12px/1.4 -apple-system, system-ui, sans-serif", opacity: "0.6" },
});

const lightTheme = EditorView.theme({
  ".cm-activeLine": { backgroundColor: "rgba(0,0,0,0.04)" },
  ".cm-activeLineGutter": { backgroundColor: "transparent", color: "#1f2328" },
  ".cm-gutters": { color: "#8c959f" },
}, { dark: false });

function sendText(view) {
  post({ type: "change", text: view.state.doc.toString() });
}

const changeListener = EditorView.updateListener.of((update) => {
  if (!update.docChanged || suppressChange) return;
  // Small files go out on every keystroke (nothing lost when saving right away), big ones debounced.
  if (update.state.doc.length < 200000) {
    sendText(update.view);
  } else {
    clearTimeout(sendTimer);
    sendTimer = setTimeout(() => sendText(update.view), 300);
  }
});

const focusListener = EditorView.focusChangeEffect.of((state, focusing) => {
  document.body.classList.toggle("editing", focusing);
  if (!focusing) post({ type: "change", text: state.doc.toString() });
  return null;
});

// ---- Marked lines (new in a version) and blame

const setAdded = StateEffect.define();
const setPicked = StateEffect.define();
const addedLine = Decoration.line({ class: "cm-added" });
const pickedLine = Decoration.line({ class: "cm-picked" });
const addedNumber = new (class extends GutterMarker { elementClass = "cm-added"; })();

function lineSet(state, numbers, mark) {
  const builder = new RangeSetBuilder();
  for (const number of numbers) {
    if (number < 1 || number > state.doc.lines) continue;
    const at = state.doc.line(number).from;
    builder.add(at, at, mark);
  }
  return builder.finish();
}

const lineField = (effectType, mark, gutterMark) => StateField.define({
  create: () => ({ lines: Decoration.none, gutter: new RangeSetBuilder().finish() }),
  update(value, tr) {
    for (const effect of tr.effects) {
      if (effect.is(effectType)) {
        return { lines: lineSet(tr.state, effect.value, mark),
                 gutter: lineSet(tr.state, gutterMark ? effect.value : [], gutterMark) };
      }
    }
    return tr.docChanged ? { lines: value.lines.map(tr.changes), gutter: value.gutter.map(tr.changes) } : value;
  },
  provide: (field) => [EditorView.decorations.from(field, (value) => value.lines),
                       gutterLineClass.from(field, (value) => value.gutter)],
});
const addedField = lineField(setAdded, addedLine, addedNumber);
const pickedField = lineField(setPicked, pickedLine, null);

let blame = null; // [{ from, to, label, color }], line numbers, sorted

const blameAt = (number) => (blame ?? []).findIndex((hunk) => number >= hunk.from && number <= hunk.to);

class BlameMarker extends GutterMarker {
  constructor(label, color) { super(); this.label = label; this.color = color; }
  eq(other) { return other.label === this.label && other.color === this.color; }
  toDOM() {
    const cell = document.createElement("div");
    cell.className = "cm-blame-cell";
    cell.style.color = this.color;
    cell.style.borderRightColor = this.color;
    cell.textContent = this.label;
    return cell;
  }
}

function pickBlame(target, number) {
  const index = blameAt(number);
  if (index < 0) return false;
  const hunk = blame[index];
  const lines = [];
  for (let line = hunk.from; line <= hunk.to; line++) lines.push(line);
  target.dispatch({ effects: setPicked.of(lines) });
  post({ type: "line", line: number });
  return true;
}

const blameExtension = () => [
  gutter({
    class: "cm-blame",
    lineMarker(target, block) {
      const number = target.state.doc.lineAt(block.from).number;
      const hunk = blame[blameAt(number)];
      return hunk ? new BlameMarker(number === hunk.from ? hunk.label : "", hunk.color) : null;
    },
    domEventHandlers: {
      click: (target, block) => pickBlame(target, target.state.doc.lineAt(block.from).number),
    },
  }),
  EditorView.contentAttributes.of({ style: "cursor: pointer" }),
  EditorView.domEventHandlers({
    click(event, target) {
      const block = target.lineBlockAtHeight(event.clientY - target.documentTop);
      return pickBlame(target, target.state.doc.lineAt(block.from).number);
    },
  }),
];

// ---- Editor

const germanPhrases = { "$ unchanged lines": "$ unveränderte Zeilen", "Find": "Suchen", "Replace": "Ersetzen",
  "next": "weiter", "previous": "zurück", "all": "alle", "match case": "Groß/klein", "regexp": "Regex",
  "by word": "ganzes Wort", "replace": "ersetzen", "replace all": "alle ersetzen", "close": "schließen" };

const extensions = () => [
  blameSlot.of([]),
  lineNumbers(),
  highlightActiveLineGutter(),
  highlightSpecialChars(),
  history(),
  foldGutter(),
  drawSelection(),
  dropCursor(),
  EditorState.allowMultipleSelections.of(true),
  EditorState.phrases.of(navigator.language.startsWith("de") ? germanPhrases : {}),
  indentOnInput(),
  bracketMatching(),
  closeBrackets(),
  completionSlot.of(completion()),
  tooltips({ tooltipSpace: () => {
    // What is left between the top and the keyboard with its key row.
    const viewport = window.visualViewport;
    const top = viewport?.offsetTop ?? 0, height = viewport?.height ?? window.innerHeight;
    return { left: 6, right: window.innerWidth - 6, top, bottom: top + height - keyRow.offsetHeight - 6 };
  } }),
  // Everywhere: keywords of the language and words already in the file.
  // (The sources must be the same objects every time, otherwise CodeMirror restarts them on each keystroke.)
  EditorState.languageData.of(() => extraSources),
  rectangularSelection(),
  crosshairCursor(),
  highlightActiveLine(),
  highlightSelectionMatches(),
  indentUnit.of("    "),
  keymap.of([...closeBracketsKeymap, ...defaultKeymap, ...searchKeymap, ...historyKeymap,
             ...foldKeymap, ...completionKeymap, indentWithTab]),
  EditorView.contentAttributes.of({ autocapitalize: "off", autocorrect: "off", spellcheck: "false" }),
  baseTheme,
  languageSlot.of([]),
  themeSlot.of(lightTheme),
  colorSlot.of(syntaxHighlighting(defaultHighlightStyle)),
  wrapSlot.of([]),
  readOnlySlot.of([]),
  fontSlot.of(fontTheme(14)),
  addedField,
  pickedField,
];

const parent = document.getElementById("editor");
const keyRow = document.getElementById("keys");
const listeners = [changeListener, focusListener];
let view = new EditorView({ parent, state: EditorState.create({ extensions: [extensions(), listeners] }) });
let merge = null;                 // MergeView while two columns are shown
let comparison = { mode: "off", original: "" };
let currentOptions = {};
let currentFile = "";

/// Every visible editor: in the two-column comparison also the old version on the left.
const allViews = () => (merge ? [merge.a, merge.b] : [view]);

const lockedState = [EditorState.readOnly.of(true), EditorView.editable.of(false)];

function rebuild() {
  const doc = view.state.doc;
  if (merge) merge.destroy(); else view.destroy();
  merge = null;
  parent.textContent = "";
  if (comparison.mode === "split") {
    merge = new MergeView({
      parent,
      a: { doc: comparison.original, extensions: [extensions(), lockedState] },
      b: { doc, extensions: [extensions(), listeners] },
      highlightChanges: true,
      gutter: true,
    });
    view = merge.b;
    // Both columns also move sideways together.
    const [left, right] = [merge.a.scrollDOM, merge.b.scrollDOM];
    left.addEventListener("scroll", () => { if (right.scrollLeft !== left.scrollLeft) right.scrollLeft = left.scrollLeft; });
    right.addEventListener("scroll", () => { if (left.scrollLeft !== right.scrollLeft) left.scrollLeft = right.scrollLeft; });
  } else {
    const unified = comparison.mode === "unified"
      ? unifiedMergeView({ original: comparison.original, mergeControls: false, highlightChanges: true, gutter: true })
      : [];
    view = new EditorView({ parent, state: EditorState.create({ doc, extensions: [extensions(), listeners, unified] }) });
  }
  setOptions(currentOptions);
  return setLanguage(currentFile);
}

/// mode: "off", "unified" (changes inside the code) or "split" (old and new side by side).
async function setComparison(mode, original) {
  if (mode === comparison.mode && original === comparison.original) return;
  comparison = { mode, original };
  await rebuild();
}

async function setLanguage(fileName) {
  currentFile = fileName || "";
  const description = LanguageDescription.matchFilename(languages, currentFile);
  currentLanguageName = description ? description.name : null;
  try {
    const support = description ? await description.load() : [];
    for (const each of allViews()) each.dispatch({ effects: languageSlot.reconfigure(support) });
  } catch (error) {
    post({ type: "log", message: `Sprache nicht geladen: ${error}` });
  }
}

/// Replaces only what differs, so the scroll position stays put when stepping through versions.
function setDoc(text) {
  const before = view.state.doc.toString();
  const after = view.state.toText(text).toString();
  if (before === after) return;
  let start = 0;
  const shorter = Math.min(before.length, after.length);
  while (start < shorter && before.charCodeAt(start) === after.charCodeAt(start)) start++;
  let end = 0;
  while (end < shorter - start
    && before.charCodeAt(before.length - 1 - end) === after.charCodeAt(after.length - 1 - end)) end++;
  suppressChange = true;
  view.dispatch({ changes: { from: start, to: before.length - end, insert: after.slice(start, after.length - end) } });
  suppressChange = false;
}

/// Text, new lines and blame in one step. With reveal, scrolls to the first change unless one is already visible.
function show({ text, added, blameHunks, reveal }) {
  setDoc(text);
  const effects = [setAdded.of(added ?? [])];
  if (blameHunks || blame) {
    blame = blameHunks ?? null;
    effects.push(blameSlot.reconfigure(blame ? blameExtension() : []));
  }
  view.dispatch({ effects });
  if (reveal && added?.length) {
    const scroller = view.scrollDOM;
    const visible = added.some((number) => {
      if (number > view.state.doc.lines) return false;
      const top = view.lineBlockAt(view.state.doc.line(number).from).top;
      return top >= scroller.scrollTop && top < scroller.scrollTop + scroller.clientHeight - 40;
    });
    const first = Math.min(added[0], view.state.doc.lines);
    if (!visible) view.dispatch({ effects: EditorView.scrollIntoView(view.state.doc.line(first).from, { y: "center", x: "nearest" }) });
  }
}

function setOptions(options) {
  currentOptions = { ...currentOptions, ...options };
  const { fontSize, wrap, dark, readOnly, page, colors, accent } = currentOptions;
  if (accent) document.documentElement.style.setProperty("--accent", accent);
  if (page) document.documentElement.style.setProperty("--page", page);
  document.documentElement.classList.toggle("dark", !!dark);
  document.body.classList.toggle("read-only", !!readOnly);
  for (const each of allViews()) {
    const effects = [
      fontSlot.reconfigure(fontTheme(fontSize || 14)),
      wrapSlot.reconfigure(wrap ? EditorView.lineWrapping : []),
      themeSlot.reconfigure(dark ? oneDarkTheme : lightTheme),
      // Only the colours: the language itself stays loaded, completion depends on it.
      colorSlot.reconfigure(colors === false ? [] : syntaxHighlighting(dark ? oneDarkHighlightStyle : defaultHighlightStyle)),
    ];
    if (each === view) effects.push(readOnlySlot.reconfigure(readOnly ? lockedState : []));
    each.dispatch({ effects });
  }
}

/// Moves to the next or previous change; without a change after the cursor it starts over.
function goToChange(direction) {
  const chunks = getChunks(view.state)?.chunks ?? [];
  if (!chunks.length) return;
  if (chunks.length === 1) view.dispatch({ selection: { anchor: Math.min(chunks[0].fromB, view.state.doc.length) } });
  else (direction > 0 ? goToNextChunk : goToPreviousChunk)(view);
  view.dispatch({ effects: EditorView.scrollIntoView(view.state.selection.main.head, { y: "center" }) });
}

// ---- Key row above the iOS keyboard (Tab and symbols that are hard to reach on a phone keyboard)

const insert = (text) => {
  view.dispatch(view.state.replaceSelection(text));
  view.focus();
};
const actions = {
  tab: () => { indentMore(view); view.focus(); },
  untab: () => { indentLess(view); view.focus(); },
  undo: () => { undo(view); view.focus(); },
  redo: () => { redo(view); view.focus(); },
  complete: () => { startCompletion(view); view.focus(); },
  search: () => openSearchPanel(view),
  hide: () => view.contentDOM.blur(),
};
keyRow.addEventListener("mousedown", (event) => event.preventDefault()); // keep the keyboard open
keyRow.addEventListener("touchstart", (event) => {
  const button = event.target.closest("button");
  if (!button) return;
  event.preventDefault();
  if (button.dataset.action) actions[button.dataset.action]();
  else insert(button.dataset.insert ?? button.textContent);
}, { passive: false });

function placeKeyRow() {
  const viewport = window.visualViewport;
  if (!viewport) return;
  const bottom = window.innerHeight - (viewport.offsetTop + viewport.height);
  keyRow.style.transform = `translateY(${-Math.max(0, bottom)}px)`;
}
window.visualViewport?.addEventListener("resize", placeKeyRow);
window.visualViewport?.addEventListener("scroll", placeKeyRow);

window.kodri = {
  show,
  setDoc,
  setComparison,
  setAssistant,
  nextChange: () => goToChange(1),
  previousChange: () => goToChange(-1),
  setLanguage,
  setOptions,
  getDoc: () => view.state.doc.toString(),
  getLanguage: () => currentLanguageName,
  undo: actions.undo,
  redo: actions.redo,
  search: actions.search,
  focus: () => view.focus(),
};

post({ type: "ready" });
