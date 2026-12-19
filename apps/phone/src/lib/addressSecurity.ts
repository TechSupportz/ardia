import type { PageSecurity } from "@ardia/phone-native";

const SCHEME = /^([a-z][a-z0-9+.-]*):/i;
const AUTHORITY = /^([a-z][a-z0-9+.-]*):\/\/(?:[^/?#@]*@)?(\[[^\]]+\]|[^/?#:]+)(?::0*(\d+))?(?=[/?#]|$)/i;

export function urlOrigin(url: string): string | null {
  const match = AUTHORITY.exec(url);
  if (!match) return null;
  const scheme = match[1]!.toLowerCase();
  let host = match[2]!.toLowerCase();
  if (host.startsWith("[") && host.endsWith("]")) host = host.slice(1, -1);
  if (!host) return null;
  const rawPort = match[3] ? Number.parseInt(match[3], 10) : null;
  const defaultPort = scheme === "https" ? 443 : scheme === "http" ? 80 : null;
  const port = rawPort && rawPort > 0 ? rawPort : defaultPort;
  return port !== null ? `${scheme}://${host}:${port}` : `${scheme}://${host}`;
}

export type PageSecuritySnapshot = { security: PageSecurity; url?: string | null };

export function pageIsInsecure(url: string, navigation?: PageSecuritySnapshot | null): boolean {
  const scheme = SCHEME.exec(url)?.[1]?.toLowerCase() ?? null;
  if (scheme === "http") return true;
  if (scheme !== "https" || navigation?.security !== "insecure") return false;
  if (!navigation.url) return true;
  const current = urlOrigin(url);
  const reported = urlOrigin(navigation.url);
  return current !== null && current === reported;
}
