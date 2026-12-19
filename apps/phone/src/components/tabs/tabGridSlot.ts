export const tabGridLayout = {
  columnMin: 150,
  columnMax: 260,
  rowSpacing: 18,
  topFade: 14,
  belowHeader: 8,
  edge: 24,
  cellSpacing: 8,
  headerSpacing: 6,
  closePlate: 24,
  closeInsetLeast: 6,
  closeHit: { width: 36, height: 30 },
  closeGlyph: 13.2,
  selectedEdge: 2.5,
} as const;

export function tabGridCloseSlotFor(hitTarget: number) {
  const reach = (hitTarget - tabGridLayout.closeHit.height) / 2;
  return {
    side: hitTarget,
    reach,
    lead: tabGridLayout.closeHit.width - hitTarget,
    cellSpacing: Math.max(0, tabGridLayout.cellSpacing - reach),
    rowSpacing: Math.max(0, tabGridLayout.rowSpacing - reach),
    topPadding: Math.max(0, tabGridLayout.topFade - reach),
  };
}

export const tabGridCorner = (screenCorner: number, edge: number, width?: number, height?: number) => {
  const base = Math.max(screenCorner - edge, 0);
  if (width === undefined || height === undefined) return base;
  return Math.min(base, Math.max(Math.min(width, height) / 2, 0));
};

export function tabGridCloseCenter(corner: number, plate: number) {
  return Math.max(corner, plate / 2 + tabGridLayout.closeInsetLeast);
}
