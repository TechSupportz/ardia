export const LONGEST_URL = 32 * 1024;

export const LONGEST_TITLE = 1024;

export const LONGEST_QUERY = 2048;

export const LONGEST_ID = 128;

const CONTROL = /[\u0000-\u001f\u007f]/;

const CONTROLS = /[\u0000-\u001f\u007f]+/g;

export function clampText(text: string, longest: number): string {
  if (text.length <= longest) return text;
  const cut = text.slice(0, longest);
  const last = cut.charCodeAt(cut.length - 1);
  return last >= 0xd800 && last <= 0xdbff ? cut.slice(0, -1) : cut;
}

export const flatText = (text: string, longest: number) => clampText(text.replace(CONTROLS, " "), longest);

export function fitsUrl(url: string): boolean {
  if (url.length > LONGEST_URL) return false;
  let bytes = 0;
  for (const character of url) {
    const point = character.codePointAt(0)!;
    bytes += point <= 0x7f ? 1 : point <= 0x7ff ? 2 : point <= 0xffff ? 3 : 4;
    if (bytes > LONGEST_URL) return false;
  }
  return true;
}

export const isCleanUrl = (url: string) => fitsUrl(url) && !CONTROL.test(url);

export const isCleanId = (id: string) => id.length > 0 && id.length <= LONGEST_ID && !CONTROL.test(id);
