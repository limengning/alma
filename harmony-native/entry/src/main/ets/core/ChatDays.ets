const MONTHS: string[] = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
];

const WEEKDAYS: string[] = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

export function startOfLocalDay(ts: number): number {
  const d = new Date(ts);
  return new Date(d.getFullYear(), d.getMonth(), d.getDate(), 0, 0, 0, 0).getTime();
}

export function daysAgo(ts: number, now: number): number {
  const diff = startOfLocalDay(now) - startOfLocalDay(ts);
  return Math.round(diff / 86400000);
}

function two(n: number): string {
  return n < 10 ? '0' + String(n) : String(n);
}

function dated(ts: number, now: number): string {
  const d = new Date(ts);
  const sameYear = d.getFullYear() === new Date(now).getFullYear();
  const base = MONTHS[d.getMonth()] + ' ' + String(d.getDate());
  return sameYear ? base : base + ', ' + String(d.getFullYear());
}

export function dayTitle(ts: number, now: number): string {
  const away = daysAgo(ts, now);
  if (away <= 0) {
    return 'Today';
  }
  if (away === 1) {
    return 'Yesterday';
  }
  return dated(ts, now);
}

export function listTime(ts: number, now: number): string {
  const away = daysAgo(ts, now);
  const d = new Date(ts);
  if (away <= 0) {
    return two(d.getHours()) + ':' + two(d.getMinutes());
  }
  if (away === 1) {
    return 'Yesterday';
  }
  if (away > 1 && away < 7) {
    return WEEKDAYS[d.getDay()];
  }
  return dated(ts, now);
}
