import { withAlpha } from "../../lib/color.ts";
import { spaceWash } from "../../lib/menuTint.ts";
import { readableVeil } from "../../lib/readableInk.ts";
import type { BarTint, InterfaceStyleChoice } from "../../lib/appearance.ts";
import type { Design } from "../../lib/design.ts";
import { GLASS_CLARITY_STANDARD } from "../../state/settings/preferences.ts";

export const isStandardGlassClarity = (clarity: number) => Math.abs(clarity - GLASS_CLARITY_STANDARD) < 0.001;

export const barUsesSystemGlass = (native: boolean, design: Design, choice: InterfaceStyleChoice, clarity: number = GLASS_CLARITY_STANDARD) =>
  native && design === "redesigned" && choice === "glass" && isStandardGlassClarity(clarity);

export const PLUS_GLASS_TINT_SHARE = 0.15;
export const INCOGNITO_GLASS_TINT = readableVeil("rgba(28,29,34,0.6)", true);

export type PlusTint = { glass: string | null };

export const UNTINTED: PlusTint = { glass: null };

export function plusTint(enabled: boolean, neutral: boolean, color: string, dark: boolean): PlusTint {
  if (!enabled || neutral) return UNTINTED;
  return { glass: dark ? spaceWash(color, true) : withAlpha(color, PLUS_GLASS_TINT_SHARE) };
}

export type BarTintPart = "plus" | "side";

export const barTintCovers = (choice: BarTint, part: BarTintPart) => choice === "bar" || (choice === "plus" && part === "plus");

export const barTintFor = (choice: BarTint, part: BarTintPart, neutral: boolean, color: string, dark: boolean): PlusTint => (barTintCovers(choice, part) ? plusTint(true, neutral, color, dark) : UNTINTED);

export const barGlassTint = (incognito: boolean, tint: string | null | undefined, fallbackTint?: string): string | undefined =>
  incognito ? INCOGNITO_GLASS_TINT : tint === null ? undefined : (tint ?? fallbackTint);

export const barGlassDarkOverride = (incognito: boolean, followsPage: boolean, requestedDark: boolean | undefined, themeDark: boolean): boolean | undefined =>
  incognito ? true : followsPage ? undefined : (requestedDark ?? themeDark);

export const inkOnGlass = (incognito: boolean, glassDark: boolean | null, fallbackDark: boolean, lockedDark?: boolean) =>
  incognito ? true : lockedDark !== undefined ? lockedDark : (glassDark ?? fallbackDark);
