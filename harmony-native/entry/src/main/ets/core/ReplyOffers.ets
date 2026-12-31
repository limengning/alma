/** What the agent's last message offered to do next, read out of its text —
 *  the phone-side fallback when the computer has no tool model to write
 *  replies (server-go's replies.go; Android's AgentReplies.kt). */

const FENCE_RE = /```[\s\S]*?```/g;
const INLINE_CODE_RE = /`([^`\n]*)`/g;
const LINK_RE = /\[([^\]\n]*)\]\([^)\n]*\)/g;
const STRONG_STRIKE_RE = /\*\*(.+?)\*\*|__(.+?)__|~~(.+?)~~/g;
const ITALIC_RE = /(^|[^\w*])\*([^\s*][^*\n]*?)\*/g;
const BULLET_LEAD_RE = /^[-*•>\s]+|^\d+[.)、]\s*/;

const ZH_LEADS: string[] = ['再帮你', '帮你', '顺手', '顺便', '再', '直接', '接着', '继续'];
const ZH_NON_OFFERS: string[] = ['确认', '肯定', '保证', '看到', '看出', '想到', '推测', '判断', '说明', '告诉你', '理解', '说'];
const ZH_TAIL_PARTICLE_RE = /(吗|呢|吧|嘛)?\??$/;
const ZH_TAIL_CLAUSE_RE = /[，,]\s*(你看|你觉得|要不要|如何|怎么样|可以吗|好吗).*$/;
const EN_NON_OFFERS: string[] = ['confirm', 'see ', 'tell ', 'say ', 'understand', 'not ', 'only ', 'think', 'imagine', 'guess', 'also see'];
const EN_TAIL_Q_RE = /\s*\??$/;
const EN_TAIL_SOFTENER_RE = /\s+(if you (like|want|'d like)|too|as well|next|for you|instead)\s*$/i;
const EN_TAIL_LET_ME_KNOW_RE = /\s*[,—–-]\s*(just )?let me know.*$/i;

const ZH_TRIGGERS: string[] = ['需要的话我可以', '如果需要我可以', '我也可以', '我还可以', '我可以再', '要不要我', '需要我', '我可以', '要我', '要不要'];
const ZH_ASK_ONLY: string[] = ['要不要我', '需要我', '要我', '要不要'];
const ZH_AFTER: string[] = ['的话', '愿意', '如果', '要是', '另外', '然后', '接下来', '下一步', '此外', '或者', '所以', '现在', '之后', '你'];
const EN_TRIGGERS: string[] = [
  'would you like me to ', 'do you want me to ', "let me know if you'd like me to ", 'let me know if you want me to ',
  "if you'd like, i can ", 'if you want, i can ', 'if you like, i can ', 'want me to ', 'should i ', 'shall i ',
  'i can also ', 'i could also ', 'i can ', 'i could '
];
const EN_CLAUSE_ONLY: string[] = ['i can also ', 'i could also ', 'i can ', 'i could '];

/** Code says nothing about offers, and its "?" ends no sentence. */
export function stripCode(text: string): string {
  let s = text;
  if (s.indexOf('```') >= 0) {
    s = s.replace(FENCE_RE, '\n');
  }
  if (s.indexOf('`') >= 0) {
    s = s.replace(INLINE_CODE_RE, (match: string, g1: string): string => g1);
  }
  if (s.indexOf('[') >= 0) {
    s = s.replace(LINK_RE, (match: string, g1: string): string => g1);
  }
  if (s.indexOf('**') >= 0 || s.indexOf('__') >= 0 || s.indexOf('~~') >= 0) {
    s = s.replace(STRONG_STRIKE_RE, (match: string, g1: string, g2: string, g3: string): string => {
      if (g1 !== undefined && g1.length > 0) {
        return g1;
      }
      if (g2 !== undefined && g2.length > 0) {
        return g2;
      }
      return g3 ?? '';
    });
  }
  if (s.indexOf('*') >= 0) {
    s = s.replace(ITALIC_RE, (match: string, g1: string, g2: string): string => g1 + g2);
  }
  return s;
}

function sentences(text: string): string[] {
  const out: string[] = [];
  let cur = '';
  for (let i = 0; i < text.length; i++) {
    const ch = text.charAt(i);
    if (ch === '\n' || ch === '。' || ch === '！' || ch === '？' || ch === '?' || ch === '!') {
      if (ch === '？' || ch === '?') {
        cur += '?';
      }
      out.push(cur);
      cur = '';
    } else if (ch === '.' && (cur.length === 0 || !/\d/.test(cur.charAt(cur.length - 1)))) {
      // "0.4.1444" stays one word; ". " ends an English sentence.
      out.push(cur);
      cur = '';
    } else {
      cur += ch;
    }
  }
  out.push(cur);
  const cleaned: string[] = [];
  for (const s of out) {
    const trimmed = s.trim().replace(BULLET_LEAD_RE, '');
    if (trimmed.length > 0) {
      cleaned.push(trimmed);
    }
  }
  return cleaned;
}

function zhClauseStart(before: string): boolean {
  if (before.length === 0) {
    return true;
  }
  const last = before.charAt(before.length - 1);
  if ('，,：:；;、（( '.indexOf(last) >= 0) {
    return true;
  }
  for (const after of ZH_AFTER) {
    if (before.endsWith(after)) {
      return true;
    }
  }
  return false;
}

function tidy(s: string, zh: boolean): string | null {
  let t = s.trim();
  while (t.length > 0 && ('，,：:；; \t'.indexOf(t.charAt(0)) >= 0)) {
    t = t.substring(1);
  }
  while (t.length > 0 && ('，,：:；; \t'.indexOf(t.charAt(t.length - 1)) >= 0)) {
    t = t.substring(0, t.length - 1);
  }
  // An offer to talk about it, not do it, isn't a reply to send.
  if (t.length < (zh ? 2 : 4) || t.length > 120) {
    return null;
  }
  if (!zh) {
    t = t.charAt(0).toUpperCase() + t.substring(1);
  }
  return t;
}

/** null: no Chinese opener in the sentence; "": one that offers nothing. */
function zhOffer(sentence: string): string | null {
  const asks = sentence.endsWith('?');
  for (let i = 0; i < sentence.length; i++) {
    for (const trigger of ZH_TRIGGERS) {
      if (!sentence.startsWith(trigger, i) || !zhClauseStart(sentence.substring(0, i))) {
        continue;
      }
      let rest = sentence.substring(i + trigger.length);
      // "不需要我们手动处理" is no offer, nor is "需要我们…".
      if (rest.startsWith('们')) {
        continue;
      }
      let askOnly = false;
      for (const a of ZH_ASK_ONLY) {
        if (a === trigger) {
          askOnly = true;
          break;
        }
      }
      if (askOnly && !asks) {
        continue;
      }
      for (const lead of ZH_LEADS) {
        if (rest.startsWith(lead) && rest.length > lead.length + 3) {
          rest = rest.substring(lead.length);
          break;
        }
      }
      let nonOffer = false;
      for (const n of ZH_NON_OFFERS) {
        if (rest.startsWith(n)) {
          nonOffer = true;
          break;
        }
      }
      if (nonOffer) {
        return '';
      }
      rest = rest.replace(ZH_TAIL_PARTICLE_RE, '').replace(ZH_TAIL_CLAUSE_RE, '');
      const tidied = tidy(rest, true);
      return tidied === null ? '' : tidied;
    }
  }
  return null;
}

function offer(sentence: string): string | null {
  const zh = zhOffer(sentence);
  if (zh !== null) {
    return zh.length === 0 ? null : zh;
  }
  let lower = '';
  for (let i = 0; i < sentence.length; i++) {
    const ch = sentence.charAt(i) === '’' ? '\'' : sentence.charAt(i).toLowerCase();
    lower += ch;
  }
  for (const trigger of EN_TRIGGERS) {
    let from = 0;
    while (true) {
      const start = lower.indexOf(trigger, from);
      if (start < 0) {
        break;
      }
      from = start + 1;
      if (start > 0) {
        let clauseOnly = false;
        for (const c of EN_CLAUSE_ONLY) {
          if (c === trigger) {
            clauseOnly = true;
            break;
          }
        }
        if (clauseOnly) {
          const before = lower.substring(0, start).trimEnd();
          if (before.length > 0 && ',;:(—–'.indexOf(before.charAt(before.length - 1)) < 0) {
            continue;
          }
        } else if (' ,('.indexOf(lower.charAt(start - 1)) < 0) {
          continue;
        }
      }
      let rest = sentence.substring(start + trigger.length);
      const restLower = rest.toLowerCase();
      let nonOffer = false;
      for (const n of EN_NON_OFFERS) {
        if (restLower.startsWith(n)) {
          nonOffer = true;
          break;
        }
      }
      if (nonOffer) {
        return null;
      }
      rest = rest.replace(EN_TAIL_Q_RE, '').replace(EN_TAIL_SOFTENER_RE, '').replace(EN_TAIL_LET_ME_KNOW_RE, '');
      return tidy(rest, false);
    }
  }
  return null;
}

/** The replies read out of the agent's last message: what it offered to do
 *  next, as the person would ask for it, at most `limit`. */
export function replyOffers(text: string, limit: number): string[] {
  const out: string[] = [];
  const plain = stripCode(text);
  for (const sentence of sentences(plain)) {
    const found = offer(sentence);
    if (found === null) {
      continue;
    }
    let dup = false;
    for (const existing of out) {
      if (existing.toLowerCase() === found.toLowerCase()) {
        dup = true;
        break;
      }
    }
    if (!dup) {
      out.push(found);
    }
    if (out.length === limit) {
      break;
    }
  }
  return out;
}
