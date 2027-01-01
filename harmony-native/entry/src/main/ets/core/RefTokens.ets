/** The `@[label](alma://…)` reference syntax of the composer's "@"
 *  picker. Port of ComposerReferences (ComposerReferences.kt). */

export class RefToken {
  label: string = '';
  uri: string = '';
  kind: string = '';
}

function isNameChar(c: string): boolean {
  const code = c.charCodeAt(0);
  return (code >= 48 && code <= 57) || (code >= 65 && code <= 90) ||
    (code >= 97 && code <= 122) || c === '_' || c === ':' || c === '.' || c === '-' ||
    code > 127;
}

function isWhitespace(c: string): boolean {
  return c === ' ' || c === '\t' || c === '\n' || c === '\r';
}

function isPunct(c: string): boolean {
  const code = c.charCodeAt(0);
  return code < 128 && !isWhitespace(c) && !isNameChar(c);
}

/** The label a picked reference carries: punctuation out, whitespace to
 *  one dash, capped (sanitizeLabel). */
export function sanitizeLabel(raw: string): string {
  let out = '';
  let dashPending = false;
  for (let i = 0; i < raw.length; i++) {
    const c = raw.charAt(i);
    if (isNameChar(c)) {
      if (dashPending && out.length > 0) {
        out += '-';
      }
      dashPending = false;
      out += c;
    } else if (out.length > 0) {
      dashPending = true;
    }
    if (out.length >= 40) {
      break;
    }
  }
  return out;
}

/** The label for a pick: the base, or base-2, base-3… over the labels
 *  already in the draft (allocateLabel). */
export function allocateLabel(base: string, uri: string, existing: RefToken[]): string {
  const clean = sanitizeLabel(base).length > 0 ? sanitizeLabel(base) : 'ref';
  for (const token of existing) {
    if (token.uri === uri) {
      return token.label;
    }
  }
  let label = clean;
  let n = 2;
  while (true) {
    let taken = false;
    for (const token of existing) {
      if (token.label === label) {
        taken = true;
        break;
      }
    }
    if (!taken) {
      return label;
    }
    label = clean + '-' + String(n);
    n++;
  }
}

/** The tokens whose `@label` is still in the text (prune). */
export function pruneTokens(tokens: RefToken[], text: string): RefToken[] {
  const out: RefToken[] = [];
  for (const token of tokens) {
    if (text.indexOf('@' + token.label) >= 0) {
      out.push(token);
    }
  }
  return out;
}

function boundaryBefore(c: string): boolean {
  return isWhitespace(c) || (isPunct(c) && c !== '@' && c !== '[') || c === '(' || c === '"';
}

function boundaryAfter(c: string): boolean {
  return c.length === 0 || isWhitespace(c) || isPunct(c);
}

/** Whether the `@` at `i` starts the reference `label` (labelAt). */
export function labelAt(text: string, i: number, label: string): boolean {
  if (i !== 0 && !boundaryBefore(text.charAt(i - 1))) {
    return false;
  }
  const end = i + 1 + label.length;
  if (end > text.length || text.substring(i + 1, end) !== label) {
    return false;
  }
  return end >= text.length || boundaryAfter(text.charAt(end));
}

/** `@label` → `@[label](alma://…)` for every token, longest label first
 *  so `@foo bar` is not read as `@foo` followed by ` bar` (materialize). */
export function materializeReferences(text: string, tokens: RefToken[]): string {
  if (tokens.length === 0 || text.indexOf('@') < 0) {
    return text;
  }
  const sorted = tokens.slice(0).sort((a: RefToken, b: RefToken): number => b.label.length - a.label.length);
  let out = '';
  let i = 0;
  while (i < text.length) {
    let matched = false;
    if (text.charAt(i) === '@' && (i === 0 || boundaryBefore(text.charAt(i - 1)))) {
      for (const token of sorted) {
        if (labelAt(text, i, token.label)) {
          out += '@[' + token.label + '](' + token.uri + ')';
          i += 1 + token.label.length;
          matched = true;
          break;
        }
      }
    }
    if (!matched) {
      out += text.charAt(i);
      i++;
    }
  }
  return out;
}

/** The reverse, for editing a sent message: `@[label](uri)` → `@label` +
 *  tokens (unmaterialize). */
export function unmaterializeReferences(text: string): [string, RefToken[]] {
  const tokens: RefToken[] = [];
  if (text.indexOf('](alma://') < 0) {
    return [text, tokens];
  }
  let out = '';
  let i = 0;
  while (i < text.length) {
    const at = text.indexOf('@[', i);
    if (at < 0) {
      out += text.substring(i);
      break;
    }
    out += text.substring(i, at);
    const close = text.indexOf('](', at + 2);
    if (close < 0) {
      out += text.substring(at);
      break;
    }
    const label = text.substring(at + 2, close);
    const paren = text.indexOf(')', close + 2);
    if (paren < 0) {
      out += text.substring(at);
      break;
    }
    const uri = text.substring(close + 2, paren);
    const token = new RefToken();
    token.label = label;
    token.uri = uri;
    token.kind = uri.startsWith('alma://') ? uri.substring('alma://'.length).split('/')[0] : 'file';
    tokens.push(token);
    i = paren + 1;
    out += '@' + label;
  }
  return [out, tokens];
}
