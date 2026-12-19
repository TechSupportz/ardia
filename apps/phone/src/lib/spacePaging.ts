export const SPACE_PAGING = { activation: 12, verticalFail: 14, projection: 0.2, dotsHoldMs: 700, handoffMs: 900 } as const;

export function spacePageOffset(dx: number, index: number, count: number, width: number): number {
  "worklet";
  if (count <= 1) return 0;
  const page = Math.max(width, 1);
  return Math.min(Math.max(dx, index < count - 1 ? -page : 0), index > 0 ? page : 0);
}

export function spacePageTarget(dx: number, velocity: number, index: number, count: number, width: number): number {
  "worklet";
  const projected = spacePageOffset(dx + velocity * SPACE_PAGING.projection, index, count, width);
  const half = Math.max(width, 1) / 2;
  return index + (projected <= -half ? 1 : projected >= half ? -1 : 0);
}

export const spaceSwipeSlides = (grid: boolean, reduceMotion: boolean) => !grid && !reduceMotion;

export type SpaceRelease = { translationX: number; velocityX: number };

export function releaseSpaceDrag(dragging: { value: boolean }, index: number, count: number, width: number, release?: SpaceRelease): number | null {
  "worklet";
  if (!dragging.value) return null;
  dragging.value = false;
  return release ? spacePageTarget(release.translationX, release.velocityX, index, count, width) : index;
}

export function spaceNeighbourShown(shift: number, width: number, side: -1 | 1): number {
  "worklet";
  const seen = (-side * shift) / Math.max(width, 1);
  return Math.min(Math.max(seen, 0), 1);
}

export function spaceShiftAfterEntering(shift: number, width: number, from: number, to: number): number {
  "worklet";
  const direction = Math.sign(to - from);
  return Math.min(Math.max(shift + direction * width, direction < 0 ? -width : 0), direction > 0 ? width : 0);
}
