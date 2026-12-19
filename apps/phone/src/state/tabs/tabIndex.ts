import type { BrowserTab } from "./tabModels.ts";
import { deckOrder, type TabsData } from "./tabsState.ts";

type Live = Pick<TabsData, "open" | "privates">;

let indexed: { open: readonly BrowserTab[]; privates: readonly BrowserTab[]; byId: ReadonlyMap<string, BrowserTab> } | null = null;

function liveIndex(data: Live): ReadonlyMap<string, BrowserTab> {
  if (indexed && indexed.open === data.open && indexed.privates === data.privates) return indexed.byId;
  const byId = new Map<string, BrowserTab>();
  for (const tab of data.open) if (!byId.has(tab.id)) byId.set(tab.id, tab);
  for (const tab of data.privates) if (!byId.has(tab.id)) byId.set(tab.id, tab);
  indexed = { open: data.open, privates: data.privates, byId };
  return byId;
}

export const liveTab = (data: Live, id: string | null): BrowserTab | null => (id === null ? null : (liveIndex(data).get(id) ?? null));

type Ordered = Pick<TabsData, "open" | "privates" | "selectedId" | "spaces">;

let ordered: { from: Ordered; order: readonly BrowserTab[] } | null = null;

export function liveOrder(data: Ordered): readonly BrowserTab[] {
  const from = ordered?.from;
  if (from && from.open === data.open && from.privates === data.privates && from.selectedId === data.selectedId && from.spaces === data.spaces) return ordered!.order;
  const order = deckOrder(data);
  ordered = { from: { open: data.open, privates: data.privates, selectedId: data.selectedId, spaces: data.spaces }, order };
  return order;
}
