export const NAV_SLOT_MIN_WIDTH = 44;

export function navSlotWidth(control: number): number {
  "worklet";
  return Math.max(NAV_SLOT_MIN_WIDTH, control - 4);
}

export function navExpandedWidth(control: number): number {
  "worklet";
  return navSlotWidth(control) * 2;
}

export function navControlWidth(control: number, progress: number): number {
  "worklet";
  const clamped = Math.min(Math.max(progress, 0), 1);
  return control + (navExpandedWidth(control) - control) * clamped;
}

export function navForwardWidth(control: number, progress: number): number {
  "worklet";
  const clamped = Math.min(Math.max(progress, 0), 1);
  return navSlotWidth(control) * clamped;
}
