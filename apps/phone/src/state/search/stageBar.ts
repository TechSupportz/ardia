import { create } from "zustand";
import type { SearchEnding, SearchFrom } from "./store";

export const SEARCH_ANCHOR_ID = "searchStageAnchor";
export const SEARCH_FACE_ID = "searchStageFace";
export const SEARCH_PLUS_ANCHOR_ID = "searchStagePlus";
export const SEARCH_PLUS_FACE_ID = "searchStagePlusFace";
export const SEARCH_START_PLUS_ANCHOR_ID = "searchStageStartPlus";
export const SEARCH_START_PLUS_FACE_ID = "searchStageStartPlusFace";
export const SEARCH_DECK_PLUS_ANCHOR_ID = "searchStageDeckPlus";
export const SEARCH_DECK_PLUS_FACE_ID = "searchStageDeckPlusFace";
export const SEARCH_FIELD_ID = "searchStageField";
export const SEARCH_REVEAL_ID = "searchStageReveal";
export const SEARCH_ROWS_REVEAL_ID = "searchStageRowsReveal";
export const SEARCH_BACKDROP_ID = "searchStageBackdrop";
export const SEARCH_PANEL_FACE_ID = "searchStagePanelFace";

export type StageExit = "morph" | "depart" | "drop";

export type StageBarPills = Record<SearchFrom, number>;

const emptyPills = (): StageBarPills => ({ address: 0, plus: 0, startPlus: 0, deckPlus: 0 });

type StageBar = { onScreen: boolean; presented: boolean; morphs: boolean; landed: boolean; pills: StageBarPills; from: SearchFrom };

export const useStageBar = create<StageBar>()(() => ({ onScreen: false, presented: false, morphs: false, landed: false, pills: emptyPills(), from: "address" }));

export const stageSourceHasPill = (pills: StageBarPills, from: SearchFrom): boolean => (pills[from] ?? 0) > 0;

export const hasStageBarPill = (from: SearchFrom): boolean => stageSourceHasPill(useStageBar.getState().pills, from);

export function reportBarPill(...sources: SearchFrom[]): () => void {
  const reported: SearchFrom[] = sources.length > 0 ? sources : ["address", "plus"];
  let released = false;
  useStageBar.setState((state) => {
    const next = { ...state.pills };
    for (const source of reported) next[source] += 1;
    return { pills: next };
  });
  return () => {
    if (released) return;
    released = true;
    useStageBar.setState((state) => {
      const next = { ...state.pills };
      for (const source of reported) next[source] = Math.max(next[source] - 1, 0);
      return { pills: next };
    });
  };
}

const STAGE_ANCHOR_IDS: Record<SearchFrom, { anchor: string; face: string }> = {
  address: { anchor: SEARCH_ANCHOR_ID, face: SEARCH_FACE_ID },
  plus: { anchor: SEARCH_PLUS_ANCHOR_ID, face: SEARCH_PLUS_FACE_ID },
  startPlus: { anchor: SEARCH_START_PLUS_ANCHOR_ID, face: SEARCH_START_PLUS_FACE_ID },
  deckPlus: { anchor: SEARCH_DECK_PLUS_ANCHOR_ID, face: SEARCH_DECK_PLUS_FACE_ID },
};

export const stageAnchorIds = (from: SearchFrom) => STAGE_ANCHOR_IDS[from];

export const START_PLUS_MORPH_IDS = STAGE_ANCHOR_IDS.startPlus;

export const DECK_PLUS_MORPH_IDS = STAGE_ANCHOR_IDS.deckPlus;

export const stagePanelSystemGlass = (solid: boolean, nativeGlass: boolean, barSystemGlass: boolean) => !solid && nativeGlass && barSystemGlass;

export const stageLeadMaterial = <Material extends string>(solid: boolean, panelIsSystemGlass: boolean, plate: Material): Material | "solid" | "glass" => (solid ? "solid" : panelIsSystemGlass ? "glass" : plate);

export const searchLandsInBar = (ending: SearchEnding, morphs: boolean) => ending === "cancelled" && morphs;

export function stageExit(ending: SearchEnding, morphs: boolean): StageExit {
  if (searchLandsInBar(ending, morphs)) return "morph";
  return ending === "submitted" ? "depart" : "drop";
}

export const barCentreShown = (open: boolean, ending: SearchEnding, bar: Pick<StageBar, "onScreen" | "presented" | "morphs">) => (open ? !bar.presented : !(bar.onScreen && searchLandsInBar(ending, bar.morphs)));

export const BACKDROP_TAP_SLOP = 10;

export function backdropTapCloses(travel: number) {
  "worklet";
  return travel <= BACKDROP_TAP_SLOP;
}

export const stageOpened = (from: SearchFrom) => useStageBar.setState({ onScreen: true, presented: false, landed: false, from });

export const stagePresented = () => useStageBar.setState({ presented: true });

export const stageSettled = (landed: boolean) => useStageBar.setState({ onScreen: false, presented: false, landed });

export const setStageMorphs = (morphs: boolean) => {
  if (useStageBar.getState().morphs !== morphs) useStageBar.setState({ morphs });
};
