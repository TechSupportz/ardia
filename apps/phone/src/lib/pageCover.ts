export const PAGE_COVER = { deadlineMs: 4_000, settleMs: 150, fadeMs: 180, paintDeadlineMs: 1_000 } as const;

export function pageCoverPointerEvents(blocksTouches: boolean, deckOpening: boolean, pageLive: boolean): "auto" | "none" {
  "worklet";
  return blocksTouches && !(deckOpening && pageLive) ? "auto" : "none";
}

export type CoverPageState = { isLive: boolean; isLoading: boolean };

export const pageCoverNeeded = (state: CoverPageState | null, hasSnapshot: boolean) =>
  !(state !== null && state.isLive && !state.isLoading && !hasSnapshot);

export const pageAtRest = (state: CoverPageState | null) => state !== null && state.isLive && !state.isLoading;
