const MIN_SNAPSHOT_WIDTH = 600;
const ANDROID_MAX_SNAPSHOT_WIDTH = 1800;
const IOS_MAX_SNAPSHOT_WIDTH = 1200;
const DECK_CARD_WIDTH_SHARE = 0.7;

export const SNAPSHOT_QUALITY = 82;

export function snapshotMaxWidth(windowWidth: number, scale: number, platform: string): number {
  if (!Number.isFinite(windowWidth) || windowWidth <= 0) return MIN_SNAPSHOT_WIDTH;
  const density = Number.isFinite(scale) && scale > 0 ? scale : 1;
  const target = platform === "android" ? windowWidth * density * DECK_CARD_WIDTH_SHARE : windowWidth * DECK_CARD_WIDTH_SHARE;
  const max = platform === "android" ? ANDROID_MAX_SNAPSHOT_WIDTH : IOS_MAX_SNAPSHOT_WIDTH;
  return Math.min(max, Math.max(MIN_SNAPSHOT_WIDTH, Math.round(target)));
}
