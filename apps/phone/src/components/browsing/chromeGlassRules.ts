import type { ChromeStyle, InterfaceStyleChoice } from "../../lib/appearance.ts";
import type { Design } from "../../lib/design.ts";
import { GLASS_CLARITY_STANDARD } from "../../state/settings/preferences.ts";
import { barUsesSystemGlass } from "./barGlassRules.ts";

export type ChromeGlassShape = "capsule" | "circle" | "rounded";

export const chromeUsesSystemGlass = (native: boolean, design: Design, choice: InterfaceStyleChoice, clarity: number = GLASS_CLARITY_STANDARD, previewed?: ChromeStyle) =>
  barUsesSystemGlass(native, design, previewed ?? choice, clarity);

export const systemGlassRadius = (shape: ChromeGlassShape, cornerRadius: number) => (shape === "rounded" ? cornerRadius : undefined);

export const CARRIED_FADE_MS = 180;

export const carriedFadeMs = (shownMs: number | undefined, reduceMotion: boolean, fadesWithReduceMotion: boolean) => (reduceMotion && !fadesWithReduceMotion ? 0 : (shownMs ?? CARRIED_FADE_MS));

export const carriedFadesTogether = (carriesContent: boolean, shown: boolean | undefined, reduceMotion: boolean, fadesWithReduceMotion: boolean) =>
  carriesContent && shown !== undefined && reduceMotion && fadesWithReduceMotion;

export const carriedTravel = (shownProgress: number, travel: number) => {
  "worklet";
  return (1 - Math.min(Math.max(shownProgress, 0), 1)) * travel;
};
