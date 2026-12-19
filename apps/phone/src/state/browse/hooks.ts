import { pageLoadGeneration, shownPageTone, usePages, type PageState, type PageTone } from "../pages/store";
import { pageIsInsecure } from "../../lib/addressSecurity";
import { failureWatch, type PageFailure } from "../page/pageFailure";
import { usePullBar } from "./deckPull";
import { useBrowse } from "./store";
import { currentTabs } from "../tabs/store";
import { isPrivateTab } from "../tabs/tabsState";
import { countUsage } from "../telemetry/telemetry";

export const useDeckOwnsBar = () => usePullBar((s) => s.deckOwns);

export const useSurface = () => useBrowse((s) => s.surface);

export const useSheet = () => useBrowse((s) => s.sheet);

export const useNavigation = <T>(id: string | null, select: (navigation: PageState | null) => T) =>
  usePages((s) => select(id ? s.navigation[id] ?? null : null));

export const usePageInsecure = (id: string | null, url: string | null) =>
  usePages((s) => (url ? pageIsInsecure(url, id ? s.navigation[id] ?? null : null) : false));

export const usePageTone = (id: string | null): PageTone | null => usePages((s) => (id ? shownPageTone(s, id) : null));

export const usePageTopTone = (id: string | null, stored: string | null): string | null => usePages((s) => (id ? (shownPageTone(s, id)?.top ?? stored) : null));

export const useFrozenOrder = () => useBrowse((s) => s.frozenOrder);

export const useOpeningTab = () => useBrowse((s) => s.opening);

export const useDeckOpeningPage = (id: string) => useBrowse((s) => s.surface === "deck" && s.opening === id);

export const usePrimedTab = () => useBrowse((s) => s.primed);

export const usePageVeiled = (id: string) => useBrowse((s) => s.veiled === id);

export const usePageCovered = (id: string) => useBrowse((s) => s.covered === id);

export const usePageArriving = (id: string) => useBrowse((s) => s.arriving === id);

export const useArrivalCover = () => useBrowse((s) => s.arrivalCover);

export const useOpeningCover = () => useBrowse((s) => s.openingCover);

export const useLeavingTab = () => useBrowse((s) => s.leaving);

export function watchPageFailure(id: string, show: (failure: PageFailure | null) => void): () => void {
  const report = failureWatch(show, () => {
    if (!isPrivateTab(currentTabs(), id)) countUsage("failure_screens_unstuck");
  });
  const read = (state: ReturnType<typeof usePages.getState>) => {
    const now = state.navigation[id] ?? null;
    report(now?.failure ?? null, now?.isLoading ?? false, now?.url ?? null, now !== null);
  };
  read(usePages.getState());
  return usePages.subscribe(read);
}

export function watchPageLoad(id: string, show: (progress: number, isLoading: boolean, loadId?: number) => void): () => void {
  const read = (state: ReturnType<typeof usePages.getState>) => state.navigation[id] ?? null;
  const initial = read(usePages.getState());
  let progress = initial?.progress ?? 0;
  let isLoading = initial?.isLoading ?? true;
  let loadId = pageLoadGeneration(id);
  show(progress, isLoading, loadId);
  return usePages.subscribe((state) => {
    const now = read(state);
    const nextProgress = now?.progress ?? 0;
    const nextLoading = now?.isLoading ?? true;
    const nextLoadId = pageLoadGeneration(id);
    if (nextProgress === progress && nextLoading === isLoading && nextLoadId === loadId) return;
    progress = nextProgress;
    isLoading = nextLoading;
    loadId = nextLoadId;
    show(progress, isLoading, loadId);
  });
}
