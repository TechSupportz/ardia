import { flatText, isCleanId, isCleanUrl, LONGEST_QUERY } from "../../lib/inputLimits.ts";

export type IncomingLink = (
  | { kind: "open"; url: string; shareOpenId?: string }
  | { kind: "add"; url: string; title: string; key: string; space?: string }
  | { kind: "search"; query: string | null }
  | { kind: "voiceSearch" }
  | { kind: "incognito" }
  | { kind: "tab"; id: string }
  | { kind: "macTabs" }
  | { kind: "inbox" }
  | { kind: "downloadFile"; id: string }
) & { replayed?: boolean; source?: string };

export const replayed = (link: IncomingLink): IncomingLink => ({ ...link, replayed: true });

export type TabKind = "open" | "private" | "archived";

export type LinkState = { onboarding: boolean; syncEnabled: boolean; canSearchByVoice: boolean; incognito?: boolean; sharesAsShare: boolean; tabKind: (id: string) => TabKind | null };

export type LinkAction =
  | { kind: "hold" }
  | { kind: "openUrl"; url: string; origin: "link" | "share"; fromAnotherApp: boolean }
  | { kind: "addTab"; url: string; title: string; key: string; space: string | null }
  | { kind: "searchNow"; query: string }
  | { kind: "tray"; query: string; incognito?: boolean }
  | { kind: "voice" }
  | { kind: "switchTab"; id: string }
  | { kind: "restoreTab"; id: string }
  | { kind: "spaces" }
  | { kind: "syncSettings" }
  | { kind: "inbox" }
  | { kind: "previewFile"; id: string }
  | { kind: "none" };

const WEB = /^https?:\/\//i;

const FROM_ANOTHER_APP = new Set(["web", "share", "intent"]);

const ARDIAS_OWN = new Set(["extension", "shortcut", "intent"]);

export const actsForThePerson = (link: IncomingLink) => link.source !== undefined && ARDIAS_OWN.has(link.source);

const searchesRightAway = (link: IncomingLink) => actsForThePerson(link) || link.source === "share";

export function linkAction(link: IncomingLink, state: LinkState): LinkAction {
  if (state.onboarding && link.kind !== "inbox") return { kind: "hold" };
  switch (link.kind) {
    case "open":
      if (!WEB.test(link.url.trim()) || !isCleanUrl(link.url.trim())) return { kind: "none" };
      return {
        kind: "openUrl",
        url: link.url.trim(),
        origin: state.sharesAsShare && link.source === "share" ? "share" : "link",
        fromAnotherApp: !link.replayed && link.source !== undefined && FROM_ANOTHER_APP.has(link.source),
      };
    case "add": {
      const url = link.url.trim();
      if (!WEB.test(url) || !isCleanUrl(url) || !isCleanId(link.key)) return { kind: "none" };
      return { kind: "addTab", url, title: flatText(link.title, 300), key: link.key, space: link.space ?? null };
    }
    case "search": {
      const query = flatText(link.query ?? "", LONGEST_QUERY).trim();
      if (!query) return { kind: "tray", query: "" };
      return searchesRightAway(link) ? { kind: "searchNow", query } : { kind: "tray", query };
    }
    case "voiceSearch":
      return state.canSearchByVoice && actsForThePerson(link) ? { kind: "voice" } : { kind: "tray", query: "" };
    case "incognito":
      return actsForThePerson(link) ? { kind: "tray", query: "", incognito: true } : { kind: "tray", query: "" };
    case "tab":
      if (!isCleanId(link.id) || (state.incognito && !actsForThePerson(link) && link.source !== "spotlight")) return { kind: "none" };
      switch (state.tabKind(link.id)) {
        case "open":
          return { kind: "switchTab", id: link.id };
        case "archived":
          return { kind: "restoreTab", id: link.id };
        default:
          return { kind: "none" };
      }
    case "macTabs":
      return state.syncEnabled ? { kind: "spaces" } : { kind: "syncSettings" };
    case "inbox":
      return { kind: "inbox" };
    case "downloadFile":
      return isCleanId(link.id) ? { kind: "previewFile", id: link.id } : { kind: "none" };
  }
}

export type Cover = "tray" | "voice" | "sheet" | "settings" | "library" | "pageMenu" | "reader" | "find";

export const ALL_COVERS: readonly Cover[] = ["tray", "voice", "sheet", "settings", "library", "pageMenu", "reader", "find"];

export function coversToClose(action: LinkAction): readonly Cover[] {
  switch (action.kind) {
    case "hold":
    case "none":
    case "inbox":
    case "addTab":
      return [];
    case "tray":
      return ALL_COVERS.filter((cover) => cover !== "tray");
    case "voice":
      return ALL_COVERS.filter((cover) => cover !== "voice" && cover !== "tray");
    default:
      return ALL_COVERS;
  }
}

export const HELD_ADDS_LIMIT = 100;

export function queueHeldLink(held: readonly IncomingLink[], next: IncomingLink): IncomingLink[] {
  const adds = held.filter((link) => link.kind === "add");
  if (next.kind !== "add") return [...adds, next];
  if (adds.length >= HELD_ADDS_LIMIT || adds.some((link) => link.key === next.key)) return [...held];
  const last = held.find((link) => link.kind !== "add");
  return last ? [...adds, next, last] : [...adds, next];
}

export function heldAfterOnboarding(held: readonly IncomingLink[]): IncomingLink[] {
  const adds = held.filter((link) => link.kind === "add");
  const last = held.filter((link) => link.kind !== "add" && link.kind !== "inbox").at(-1);
  return last ? [...adds, last] : adds;
}

export const opensLaunchTray = (autoOpensKeyboard: boolean, held: readonly IncomingLink[]) => autoOpensKeyboard && heldAfterOnboarding(held).length === 0;

export const KEPT_LINKS_LIMIT = 10;

const isText = (value: unknown): value is string => typeof value === "string";

function keptLink(value: unknown): IncomingLink | null {
  if (typeof value !== "object" || value === null) return null;
  const link = value as Record<string, unknown>;
  const source = isText(link.source) ? { source: link.source } : {};
  switch (link.kind) {
    case "open":
      return isText(link.url) ? { kind: "open", url: link.url, ...source } : null;
    case "add":
      return isText(link.url) && isText(link.title) && isText(link.key)
        ? { kind: "add", url: link.url, title: link.title, key: link.key, ...(isText(link.space) ? { space: link.space } : {}), ...source }
        : null;
    case "search":
      return link.query === null || isText(link.query) ? ({ kind: "search", query: link.query, ...source } as IncomingLink) : null;
    case "tab":
    case "downloadFile":
      return isText(link.id) ? ({ kind: link.kind, id: link.id, ...source } as IncomingLink) : null;
    case "voiceSearch":
    case "incognito":
    case "macTabs":
    case "inbox":
      return { kind: link.kind, ...source } as IncomingLink;
    default:
      return null;
  }
}

export const keptLinks = (links: readonly IncomingLink[]) => JSON.stringify(links.slice(-KEPT_LINKS_LIMIT));

export function restoredLinks(raw: string | undefined): IncomingLink[] {
  if (!raw) return [];
  let parsed: unknown;
  try {
    parsed = JSON.parse(raw);
  } catch {
    return [];
  }
  if (!Array.isArray(parsed)) return [];
  return parsed.flatMap((value) => keptLink(value) ?? []).slice(-KEPT_LINKS_LIMIT);
}
