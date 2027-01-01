/** What an image in a herdr chat is fetched by, and the image paths a
 *  message's text mentions. Port of HerdrMedia (AgentModels.kt). */

const IMAGE_EXTENSIONS: string[] = ['png', 'jpg', 'jpeg', 'gif', 'webp', 'heic'];

/** What the image view fetches for an image the chat refers to: the
 *  backend's own `/api/…` URL, or a file on the computer. */
export function herdrMediaUrl(ref: string): string {
  if (ref.startsWith('/api/')) {
    return ref;
  }
  return '/api/herdr/file?path=' + encodeURIComponent(ref);
}

export function isImagePath(text: string): boolean {
  const dot = text.lastIndexOf('.');
  if (dot < 0 || dot + 1 >= text.length) {
    return false;
  }
  const ext = text.substring(dot + 1).toLowerCase();
  return IMAGE_EXTENSIONS.includes(ext);
}

const IMAGE_PATH_PATTERN =
  /(?:^|[^A-Za-z0-9_./~\\-])(~?\/(?!\/)[^\s`)\]"'<>，。；、！？）」》]+\.(?:png|jpe?g|gif|webp|heic))(?![A-Za-z0-9_-]|\.[A-Za-z0-9])/gi;

/** Absolute image paths mentioned in a piece of text, for showing the
 *  screenshots an agent talks about. A path may follow any punctuation
 *  ("全开：/tmp/a.png") but not a word or another path, and "//" is a
 *  URL's, not a path; CJK punctuation ends one. */
export function herdrImagePaths(text: string): string[] {
  const out: string[] = [];
  if (text.length === 0) {
    return out;
  }
  const seen = new Set<string>();
  let match: RegExpExecArray | null = IMAGE_PATH_PATTERN.exec(text);
  while (match !== null) {
    const candidate = match[1];
    if (!seen.has(candidate)) {
      seen.add(candidate);
      out.push(candidate);
    }
    match = IMAGE_PATH_PATTERN.exec(text);
  }
  return out;
}
