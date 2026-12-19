export type HapticEvent = "detent" | "thresholdArm" | "thresholdDisarm" | "land" | "lift" | "success" | "warning" | "error";

export type HapticClock = { [event in HapticEvent]?: number };

export const HAPTIC_SPACING_MS: Record<HapticEvent, number> = {
  detent: 35,
  thresholdArm: 80,
  thresholdDisarm: 80,
  land: 80,
  lift: 80,
  success: 80,
  warning: 80,
  error: 80,
};

export function admitsHaptic(clock: HapticClock, event: HapticEvent, now: number): boolean {
  "worklet";
  const last = clock[event];
  if (last !== undefined && now >= last && now - last < HAPTIC_SPACING_MS[event]) return false;
  clock[event] = now;
  return true;
}

export type LegacyHaptic = "tick" | "selection" | "tap" | "press" | "success" | "warning" | "error" | "confirm" | "barPress" | "tabLanded";

export const LEGACY_HAPTICS: Record<LegacyHaptic, HapticEvent | null> = {
  tick: "detent",
  selection: "detent",
  tap: "land",
  press: "lift",
  success: "success",
  warning: "warning",
  error: "error",
  confirm: "land",
  barPress: null,
  tabLanded: "land",
};
