import { create } from "zustand";

const LOOKAHEAD = 600;

const useReach = create<{ visit: number; bottom: number; viewport: number }>()(() => ({ visit: -1, bottom: 0, viewport: 0 }));

let viewportWidth = 0;

export const settingsViewportWidth = () => viewportWidth;

export function noteSettingsReach(visit: number, offset: number, viewport: number) {
  const bottom = offset > 0 ? offset + viewport + LOOKAHEAD : viewport;
  const current = useReach.getState();
  if (current.visit !== visit || current.bottom !== bottom || current.viewport !== viewport) useReach.setState({ visit, bottom, viewport });
}

export function noteSettingsViewport(viewport: number, width: number) {
  viewportWidth = width;
  if (useReach.getState().viewport !== viewport) useReach.setState({ viewport });
}

const reachBottom = (s: { visit: number; bottom: number; viewport: number }, visit: number) => (s.visit === visit ? Math.max(s.bottom, s.viewport) : s.viewport);

export const settingsReachBottom = (visit: number) => reachBottom(useReach.getState(), visit);

export const useSettingsReached = (visit: number, y: number | null) => useReach((s) => y !== null && y < reachBottom(s, visit));
