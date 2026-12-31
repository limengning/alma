/** The numbered choices of a prompt waiting on an agent's screen, read
 *  from the text the pane shows. A compact port of the desktop's
 *  `shared/lib/herdr/prompt.ts` (itself a port of iOS's PendingPrompt):
 *  the menu detection, its closing Submit row, the cursor, the question
 *  line above, the keys hint, and the trust dialog fallback. */

export class PromptOption {
  number: string = '';
  label: string = '';
  selected: boolean = false;
  /** Ticked or not in a multiple-choice question (`[✔]` / `[ ]`); null for a plain choice. */
  checked: boolean | null = null;
}

export class PendingPrompt {
  question: string | null = null;
  options: PromptOption[] = [];
  /** A multiple-choice question's closing row (`Submit`), and the row the cursor sits on. */
  submitLabel: string | null = null;
  submitRow: number = -1;
  cursor: number | null = null;
  /** The keys line under the choices ("Esc to cancel · Tab to amend"). */
  hints: string | null = null;
}

const FRAME = /^[│┃║\s]+|[│┃║\s]+$/g;
const OPTION = /^([❯›>]\s*)?(\d{1,2})[.)](?:\s+(.+))?$/u;
const CLOSING = /^([❯›>]\s*)?(Submit|Next)(\s{3,}.*)?$/u;
const BOX = /^\[([ xX✓✔☒])\]\s+/u;
const QUESTION_HEADER = /^Question \d+\/\d+\b/u;
const PROMPT_ROW = /^[>❯›](\s|$)/u;
const TRUST_OPTION = /^([❯›>]\s*)?(Yes|No|Allow|Deny)\b(.*)$/u;
const HC_OPEN = /<hc(\s[^>]*)?>/u;

function frameTrim(line: string): string {
  return line.replace(FRAME, '');
}

function isRule(t: string): boolean {
  return t.length >= 3 && /^[─━═]+$/u.test(t);
}

function allIn(s: string, set: string): boolean {
  for (let i = 0; i < s.length; i++) {
    if (set.indexOf(s.charAt(i)) < 0) {
      return false;
    }
  }
  return s.length > 0;
}

function isBoxEdge(t: string): boolean {
  return isRule(t) || /^[╭╰][─━]+[╮╯]$/u.test(t);
}

/** A HERDR Core note typed into a lead agent quotes another agent's
 *  screen: its numbered choices are not a dialog here, so its rows are
 *  blanked before reading. */
export function blankHcNotes(lines: string[]): string[] {
  const out: string[] = [];
  let inside = false;
  let blanked = false;
  for (const line of lines) {
    let blank = false;
    if (inside) {
      if (isRule(frameTrim(line))) {
        inside = false;
      } else {
        blank = true;
        inside = line.indexOf('</hc>') < 0;
      }
    } else {
      const at = line.search(HC_OPEN);
      if (at >= 0) {
        blank = true;
        inside = line.indexOf('</hc>', at) < 0;
      }
    }
    if (blank) {
      blanked = true;
      out.push('');
    } else {
      out.push(line);
    }
  }
  return blanked ? out : lines;
}

/** The last line that gives the dialog's keys, among the last six with
 *  text; -1 for none. */
function hintRow(lines: string[]): number {
  const hint = /(\b(enter|return)\b|⏎|↵)\s*(to\s+)?(select|confirm|continue|submit|choose|toggle)\b|\besc(ape)?\b\s*(to\s+)?(cancel|go back|back|close|dismiss|exit|skip)/i;
  let seen = 0;
  for (let i = lines.length - 1; i >= 0 && seen < 6; i--) {
    const t = frameTrim(lines[i]);
    if (t.length === 0) {
      continue;
    }
    seen++;
    if (hint.test(t.replace(/\([^()]*\)/g, ''))) {
      return i;
    }
  }
  return -1;
}

function underInputBox(lines: string[], h: number): boolean {
  let bottom = -1;
  if (frameTrim(lines[h]).startsWith('───')) {
    bottom = h;
  } else {
    let seen = 0;
    for (let i = h - 1; i >= 0 && seen < 3; i--) {
      const t = frameTrim(lines[i]);
      if (t.length === 0) {
        continue;
      }
      seen++;
      if (isRule(t)) {
        bottom = i;
        break;
      }
    }
  }
  for (let panels = 0; bottom >= 0 && panels < 3; panels++) {
    let top = -1;
    for (let i = bottom - 1; i >= 0 && bottom - i <= 10; i--) {
      if (isRule(frameTrim(lines[i]))) {
        top = i;
        break;
      }
    }
    if (top < 0) {
      break;
    }
    for (let i = bottom + 1; i < lines.length && i - bottom <= 6; i++) {
      const t = frameTrim(lines[i]);
      if (t.length === 0) {
        continue;
      }
      if (t.indexOf('running') >= 0 || t.indexOf('●') >= 0 || t.indexOf('○') >= 0 || t.indexOf('■') >= 0) {
        bottom = top;
        top = -1;
        break;
      }
      return false;
    }
    if (top < 0) {
      continue;
    }
    return false;
  }
  return false;
}

/** Whether the agent's input box shows below row `end`. */
export function inputBoxBelow(lines: string[], end: number): boolean {
  const trimmed: string[] = [];
  for (const line of lines) {
    trimmed.push(frameTrim(line));
  }
  for (let i = end + 1; i < trimmed.length; i++) {
    if (!isBoxEdge(trimmed[i])) {
      continue;
    }
    let j = i + 1;
    while (j < trimmed.length && trimmed[j].length === 0) {
      j++;
    }
    if (j >= trimmed.length || !PROMPT_ROW.test(trimmed[j]) || OPTION.test(trimmed[j])) {
      continue;
    }
    for (let k = j + 1; k < trimmed.length && k - i <= 10; k++) {
      if (isBoxEdge(trimmed[k])) {
        return true;
      }
    }
  }
  return false;
}

/** Whether a row goes on with the choice above it (agy wraps a long one). */
function promptWraps(raw: string, line: string): boolean {
  if (line.length === 0 || raw.length === 0 || /^[\s│┃║]/u.test(raw) || /[│┃║]\s*$/u.test(raw)) {
    return false;
  }
  if (OPTION.test(line) || CLOSING.test(line) || allIn(line, '─━═╭╮╰╯')) {
    return false;
  }
  const hint = /(\b(enter|return)\b|⏎|↵)\s*(to\s+)?(select|confirm|continue|submit|choose|toggle)\b|\besc(ape)?\b\s*(to\s+)?(cancel|go back|back|close|dismiss|exit|skip)/i;
  return !hint.test(line.replace(/\([^()]*\)/g, ''));
}

/** A choice's label with the row it wraps onto: a space between words,
 *  none between CJK characters. */
function promptJoin(label: string, more: string): string {
  if (label.length === 0) {
    return more;
  }
  const last = label.charAt(label.length - 1);
  const first = more.charAt(0);
  const wide = (c: string): boolean => c.charCodeAt(0) >= 0x2e80;
  return wide(last) && wide(first) ? label + more : label + ' ' + more;
}

/** Whether a numbered list is a menu waiting on a key, not a list the
 *  agent wrote. */
function isMenu(raw: string[], lines: string[], start: number, end: number, hasSubmit: boolean,
  options: PromptOption[], question: string | null): boolean {
  if (inputBoxBelow(lines, end)) {
    return false;
  }
  if (hasSubmit) {
    return true;
  }
  for (const option of options) {
    if (option.selected || option.checked !== null) {
      return true;
    }
  }
  const h = hintRow(raw);
  if (h > start && !underInputBox(raw, h)) {
    return true;
  }
  if (question !== null && QUESTION_HEADER.test(question)) {
    return true;
  }
  for (let i = end + 1; i < lines.length; i++) {
    const t = lines[i];
    if (t.length > 0 && !isRule(t)) {
      return false;
    }
  }
  return true;
}

function trustChoice(lines: string[]): PendingPrompt | null {
  let end = lines.length - 1;
  while (end >= 0 && !TRUST_OPTION.test(frameTrim(lines[end]))) {
    end--;
  }
  let start = end;
  while (start > 0 && TRUST_OPTION.test(frameTrim(lines[start - 1]))) {
    start--;
  }
  if (end < 0 || end - start < 1) {
    return null;
  }
  const options: PromptOption[] = [];
  for (let i = start; i <= end; i++) {
    const m = TRUST_OPTION.exec(frameTrim(lines[i]));
    if (m === null) {
      return null;
    }
    const option = new PromptOption();
    option.number = String(options.length + 1);
    option.label = m[2] + (m[3] ?? '');
    option.selected = m[1] !== undefined;
    option.checked = null;
    options.push(option);
  }
  let yes = false;
  let no = false;
  for (const option of options) {
    if (option.label.startsWith('Yes')) {
      yes = true;
    }
    if (option.label.startsWith('No')) {
      no = true;
    }
  }
  if (!yes || !no) {
    return null;
  }
  let cursor = -1;
  for (let i = 0; i < options.length; i++) {
    if (options[i].selected) {
      cursor = i;
      break;
    }
  }
  if (cursor < 0) {
    return null;
  }
  const asks: string[] = [];
  const trust = /\btrust\b/i;
  const about = /\b(folder|files|directory|contents|project|workspace)\b/i;
  for (let i = 0; i < start; i++) {
    if (trust.test(lines[i]) && about.test(lines[i])) {
      asks.push(lines[i]);
    }
  }
  if (asks.length === 0) {
    return null;
  }
  const out = new PendingPrompt();
  out.question = asks[asks.length - 1];
  out.options = options;
  out.cursor = cursor;
  return out;
}

/** The last numbered list (1, 2, …) on screen, and the line above it.
 *  `screen` has no escapes. Null when no menu waits. */
export function parsePrompt(screen: string): PendingPrompt | null {
  const whole = blankHcNotes(screen.split('\n'));
  const off = Math.max(0, whole.length - 40);
  const raw: string[] = [];
  for (let i = off; i < whole.length; i++) {
    raw.push(whole[i]);
  }
  const lines: string[] = [];
  for (const line of raw) {
    lines.push(frameTrim(line));
  }
  let bestStart = -1;
  let bestEnd = -1;
  let bestOptions: PromptOption[] = [];
  let bestSubmitLabel: string | null = null;
  let bestSubmitAfter = -1;
  let bestSubmitSelected = false;
  let current: PromptOption[] = [];
  let submitLabel: string | null = null;
  let submitAfter = -1;
  let submitSelected = false;
  let start = 0;
  let wrapAt = -1;
  for (let i = 0; i < lines.length; i++) {
    const line = lines[i];
    if (i === wrapAt + 1 && current.length > 0 && promptWraps(raw[i], line)) {
      const last = current[current.length - 1];
      const joined = promptJoin(last.label, line);
      const merged = new PromptOption();
      merged.number = last.number;
      merged.label = joined;
      merged.selected = last.selected;
      merged.checked = last.checked;
      current[current.length - 1] = merged;
      wrapAt = i;
      if (current.length >= 2) {
        bestStart = start;
        bestEnd = i;
        bestOptions = current.slice();
        bestSubmitLabel = submitLabel;
        bestSubmitAfter = submitAfter;
        bestSubmitSelected = submitSelected;
      }
      continue;
    }
    const close = CLOSING.exec(line);
    if (close !== null && current.length > 0) {
      let boxed = false;
      for (const option of current) {
        if (option.checked !== null) {
          boxed = true;
          break;
        }
      }
      if (boxed) {
        submitLabel = close[2];
        submitAfter = current.length;
        submitSelected = close[1] !== undefined;
        if (current.length >= 2) {
          bestStart = start;
          bestEnd = i;
          bestOptions = current.slice();
          bestSubmitLabel = submitLabel;
          bestSubmitAfter = submitAfter;
          bestSubmitSelected = submitSelected;
        }
        continue;
      }
    }
    const m = OPTION.exec(line);
    if (m === null) {
      continue;
    }
    const n = m[2];
    if (n === '1') {
      current = [];
      submitLabel = null;
      submitAfter = -1;
      submitSelected = false;
      start = i;
    } else if (n !== String(current.length + 1)) {
      current = [];
      submitLabel = null;
      submitAfter = -1;
      submitSelected = false;
      continue;
    }
    let label = m[3] ?? '';
    let checked: boolean | null = null;
    const box = BOX.exec(label);
    if (box !== null) {
      checked = box[1] !== ' ';
      label = label.slice(box[0].length);
    }
    const option = new PromptOption();
    option.number = n;
    option.label = label;
    option.selected = m[1] !== undefined;
    option.checked = checked;
    current.push(option);
    wrapAt = i;
    if (current.length >= 2) {
      bestStart = start;
      bestEnd = i;
      bestOptions = current.slice();
      bestSubmitLabel = submitLabel;
      bestSubmitAfter = submitAfter;
      bestSubmitSelected = submitSelected;
    }
  }
  if (bestStart < 0) {
    return trustChoice(lines);
  }
  const above: string[] = lines.slice(0, bestStart);
  let question: string | null = null;
  for (let i = above.length - 1; i >= 0; i--) {
    const t = above[i];
    if (t.length > 0 && !allIn(t, '─━═╭╮╰╯')) {
      question = t;
      break;
    }
  }
  if (!isMenu(raw, lines, bestStart, bestEnd, bestSubmitLabel !== null, bestOptions, question)) {
    return trustChoice(lines);
  }
  const prompt = new PendingPrompt();
  prompt.question = question;
  prompt.options = bestOptions;
  if (bestSubmitLabel !== null) {
    prompt.submitLabel = bestSubmitLabel;
    prompt.submitRow = bestSubmitAfter;
    if (bestSubmitSelected) {
      prompt.cursor = bestSubmitAfter;
    } else {
      for (let i = 0; i < bestOptions.length; i++) {
        if (bestOptions[i].selected) {
          prompt.cursor = i;
          break;
        }
      }
    }
  } else {
    for (let i = 0; i < bestOptions.length; i++) {
      if (bestOptions[i].selected) {
        prompt.cursor = i;
        break;
      }
    }
  }
  const h = hintRow(raw);
  if (h > bestStart) {
    prompt.hints = frameTrim(raw[h]);
  }
  return prompt;
}
