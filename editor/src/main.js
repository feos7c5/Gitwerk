// Gitwerk code editor: CodeMirror 6 with every language from @codemirror/language-data,
// autocompletion (language-aware where available, keywords and words from the document everywhere)
// and a small key row above the iOS keyboard. Talks to Swift through window.webkit.messageHandlers.gitwerk.
import { EditorView, keymap, lineNumbers, highlightActiveLine, highlightActiveLineGutter,
  drawSelection, dropCursor, rectangularSelection, crosshairCursor, highlightSpecialChars } from "@codemirror/view";
import { EditorState, Compartment } from "@codemirror/state";
import { defaultKeymap, history, historyKeymap, indentWithTab, undo, redo, indentMore, indentLess } from "@codemirror/commands";
import { searchKeymap, highlightSelectionMatches, openSearchPanel } from "@codemirror/search";
import { autocompletion, completionKeymap, closeBrackets, closeBracketsKeymap, completeAnyWord,
  startCompletion } from "@codemirror/autocomplete";
import { syntaxHighlighting, defaultHighlightStyle, indentOnInput, bracketMatching, foldGutter,
  foldKeymap, LanguageDescription, indentUnit } from "@codemirror/language";
import { languages } from "@codemirror/language-data";
import { oneDark } from "@codemirror/theme-one-dark";
import { keywordCompletion } from "./keywords.js";

const post = (message) => {
  try { window.webkit.messageHandlers.gitwerk.postMessage(message); } catch (_) { /* outside the app */ }
};

const languageSlot = new Compartment();
const themeSlot = new Compartment();
const wrapSlot = new Compartment();
const readOnlySlot = new Compartment();
const fontSlot = new Compartment();

let currentLanguageName = null;

// Languages whose package already completes names from the file – no extra word list there (avoids duplicates).
const nativeCompletion = new Set(["JavaScript", "TypeScript", "JSX", "TSX", "Python", "PHP", "HTML", "Vue",
  "Angular Template", "CSS", "LESS", "Sass", "SCSS", "JSON", "XML"]);
const keywordSource = keywordCompletion(() => currentLanguageName);
const wordSource = (context) => (nativeCompletion.has(currentLanguageName) ? null : completeAnyWord(context));
const extraSources = [{ autocomplete: keywordSource }, { autocomplete: wordSource }];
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
  ".cm-gutters": { backgroundColor: "transparent", border: "none" },
  ".cm-tooltip-autocomplete ul li": { padding: "4px 8px" },
  ".cm-tooltip.cm-tooltip-autocomplete > ul": { maxHeight: "40vh", fontFamily: "ui-monospace, SFMono-Regular, Menlo, monospace" },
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

const view = new EditorView({
  parent: document.getElementById("editor"),
  state: EditorState.create({
    doc: "",
    extensions: [
      lineNumbers(),
      highlightActiveLineGutter(),
      highlightSpecialChars(),
      history(),
      foldGutter(),
      drawSelection(),
      dropCursor(),
      EditorState.allowMultipleSelections.of(true),
      indentOnInput(),
      syntaxHighlighting(defaultHighlightStyle, { fallback: true }),
      bracketMatching(),
      closeBrackets(),
      autocompletion({ activateOnTyping: true, maxRenderedOptions: 60 }),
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
      wrapSlot.of(EditorView.lineWrapping),
      readOnlySlot.of([]),
      fontSlot.of(fontTheme(14)),
      changeListener,
      focusListener,
    ],
  }),
});

async function setLanguage(fileName) {
  const description = LanguageDescription.matchFilename(languages, fileName || "");
  currentLanguageName = description ? description.name : null;
  if (!description) {
    view.dispatch({ effects: languageSlot.reconfigure([]) });
    return;
  }
  try {
    const support = await description.load();
    view.dispatch({ effects: languageSlot.reconfigure(support) });
  } catch (error) {
    post({ type: "log", message: `Sprache nicht geladen: ${error}` });
  }
}

function setDoc(text) {
  suppressChange = true;
  view.dispatch({ changes: { from: 0, to: view.state.doc.length, insert: text } });
  suppressChange = false;
}

function setOptions({ fontSize, wrap, dark, readOnly }) {
  const effects = [];
  if (fontSize) effects.push(fontSlot.reconfigure(fontTheme(fontSize)));
  if (wrap !== undefined) effects.push(wrapSlot.reconfigure(wrap ? EditorView.lineWrapping : []));
  if (dark !== undefined) {
    effects.push(themeSlot.reconfigure(dark ? oneDark : lightTheme));
    document.documentElement.classList.toggle("dark", !!dark);
  }
  if (readOnly !== undefined) {
    effects.push(readOnlySlot.reconfigure(readOnly ? [EditorState.readOnly.of(true), EditorView.editable.of(false)] : []));
    document.body.classList.toggle("read-only", !!readOnly);
  }
  view.dispatch({ effects });
}

// ---- Key row above the iOS keyboard (Tab and symbols that are hard to reach on a phone keyboard)

const keyRow = document.getElementById("keys");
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

window.gitwerk = {
  setDoc,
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
