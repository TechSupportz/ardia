export type TabGridMetrics = {
  columns: number;
  columnWidth: number;
  columnSpacing: number;
  side: number;
  topPadding: number;
  bottomInset: number;
  headerHeight: number;
  headerGap: number;
  faceHeight: number;
  rowSpacing: number;
};

export type TabGridSpot = { x: number; y: number };

export type TabGridRows = { first: number; last: number };

export const TAB_GRID_SWIPE = { activation: 14, verticalFail: 10, closeShare: 0.5, flick: 500, against: 250, fadeTo: 0.35, flyResponse: 0.3 } as const;

export const TAB_GRID_WINDOW = { screensAround: 1 } as const;

export const tabGridRowHeight = (m: TabGridMetrics) => m.headerHeight + m.headerGap + m.faceHeight;

export const tabGridRowStride = (m: TabGridMetrics) => tabGridRowHeight(m) + m.rowSpacing;

export function tabGridSpot(index: number, m: TabGridMetrics): TabGridSpot {
  "worklet";
  const columns = Math.max(m.columns, 1);
  const row = Math.floor(index / columns);
  const column = index - row * columns;
  return { x: m.side + column * (m.columnWidth + m.columnSpacing), y: m.topPadding + row * (m.headerHeight + m.headerGap + m.faceHeight + m.rowSpacing) };
}

export function tabGridContentHeight(count: number, m: TabGridMetrics): number {
  const rows = Math.ceil(count / Math.max(m.columns, 1));
  return m.topPadding + rows * tabGridRowHeight(m) + Math.max(rows - 1, 0) * m.rowSpacing + m.bottomInset;
}

export function tabGridFaceCenter(index: number, m: TabGridMetrics): TabGridSpot {
  const spot = tabGridSpot(index, m);
  return { x: spot.x + m.columnWidth / 2, y: spot.y + m.headerHeight + m.headerGap + m.faceHeight / 2 };
}

export function tabGridRowsShown(offset: number, viewport: number, count: number, m: TabGridMetrics): TabGridRows {
  const rows = Math.ceil(count / Math.max(m.columns, 1));
  if (rows === 0) return { first: 0, last: -1 };
  const maxOffset = Math.max(tabGridContentHeight(count, m) - viewport, 0);
  const clamped = Math.min(Math.max(offset, 0), maxOffset);
  const stride = tabGridRowStride(m);
  const around = viewport * TAB_GRID_WINDOW.screensAround;
  const first = Math.floor((clamped - around - m.topPadding) / stride);
  const last = Math.floor((clamped + viewport + around - m.topPadding) / stride);
  return { first: Math.min(Math.max(first, 0), rows - 1), last: Math.min(Math.max(last, 0), rows - 1) };
}

export function tabGridIndexAt(x: number, y: number, count: number, m: TabGridMetrics): number {
  if (count <= 0) return -1;
  const columns = Math.max(m.columns, 1);
  const column = Math.min(Math.max(Math.floor((x - m.side + m.columnSpacing / 2) / (m.columnWidth + m.columnSpacing)), 0), columns - 1);
  const row = Math.max(Math.floor((y - m.topPadding + m.rowSpacing / 2) / tabGridRowStride(m)), 0);
  return Math.min(row * columns + column, count - 1);
}

export function tabGridSwipeCloses(dx: number, vx: number, width: number): boolean {
  "worklet";
  if (dx === 0) return false;
  const along = Math.sign(dx) * vx;
  if (along >= TAB_GRID_SWIPE.flick) return true;
  if (along <= -TAB_GRID_SWIPE.against) return false;
  return Math.abs(dx) >= width * TAB_GRID_SWIPE.closeShare;
}

export function tabGridSwipeFade(dx: number, width: number): number {
  "worklet";
  const share = Math.min(Math.abs(dx) / Math.max(width, 1), 1);
  return 1 - share * (1 - TAB_GRID_SWIPE.fadeTo);
}

export function movedOrder<T>(items: readonly T[], from: number, to: number): T[] {
  if (from < 0 || from >= items.length || to === from) return [...items];
  const rest = items.filter((_, index) => index !== from);
  const at = Math.min(Math.max(to, 0), rest.length);
  return [...rest.slice(0, at), items[from]!, ...rest.slice(at)];
}

export function tabGridDropBefore(ids: readonly string[], id: string, to: number): string | null {
  const rest = ids.filter((other) => other !== id);
  const at = Math.min(Math.max(to, 0), rest.length);
  return rest[at] ?? null;
}

export function tabGridDragEdgeSpeed(y: number, offset: number, viewport: number, edge: number, step: number): number {
  const inView = y - offset;
  if (inView < edge) return -step;
  if (inView > viewport - edge) return step;
  return 0;
}

export function tabGridFrameVisible(frame: { centerY: number; height: number }, screenHeight: number): boolean {
  return frame.centerY + frame.height / 2 > 0 && frame.centerY - frame.height / 2 < screenHeight;
}
