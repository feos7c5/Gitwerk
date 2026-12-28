// Common ground of all engines: ranking and the functions Swift calls on window.assistant.
const post = (message) => { try { window.webkit.messageHandlers.assistant.postMessage(message); } catch (_) { /* outside the app */ } };

export const MAX_ITEMS = 150;

/// Smaller is better, -1 means no match: same start, ignoring case, capitals (gsi -> getServiceInfo), somewhere inside.
export function rank(name, typed) {
  if (!typed || name.startsWith(typed)) return 0;
  const lower = name.toLowerCase(), wanted = typed.toLowerCase();
  if (lower.startsWith(wanted)) return 1;
  const capitals = [...name].filter((letter, at) => at === 0 || /[A-Z]/.test(letter) || name[at - 1] === "_").join("").toLowerCase();
  if (wanted.length > 1 && capitals.startsWith(wanted)) return 2;
  return wanted.length > 1 && lower.includes(wanted) ? 3 : -1;
}

/// Filters, sorts (rank, then the given order) and cuts the list. `name` reads the text to compare with what was typed.
export function select(items, typed, name) {
  const matches = [];
  items.forEach((item, order) => {
    const value = rank(name(item), typed);
    if (value >= 0) matches.push({ item, value, order });
  });
  matches.sort((a, b) => a.value - b.value || a.order - b.order);
  return { items: matches.slice(0, MAX_ITEMS).map((match) => match.item), complete: matches.length <= MAX_ITEMS };
}

export const nothing = { from: 0, complete: false, items: [] };

/// Starts an engine: { setFiles(files), complete({ path, text, position, explicit }), describe(index), change(index) }.
/// Requests run one after the other because an engine has a single project state.
export async function serve(start) {
  try {
    const engine = await start();
    let last = Promise.resolve();
    const queued = (work) => (last = last.catch(() => {}).then(work));
    window.assistant = {
      setFiles: (json) => queued(() => engine.setFiles(json)),
      complete: (path, text, position, explicit) => queued(async () => {
        const answer = await engine.complete({ path, text, position, explicit });
        return typeof answer === "string" ? answer : JSON.stringify(answer ?? nothing);
      }),
      describe: (index) => queued(async () => (await engine.describe(index)) ?? ""),
      change: (index) => queued(async () => {
        const answer = await engine.change(index);
        return typeof answer === "string" ? answer : JSON.stringify(answer ?? {});
      }),
    };
    post({ type: "ready" });
  } catch (error) {
    post({ type: "failed", message: String(error?.stack ?? error) });
  }
}
