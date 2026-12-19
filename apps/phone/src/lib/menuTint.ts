import { colorHex, fromOklab, oklab } from "@ardia/core/src/theme.ts";
import { contrastBetween, parseColor, toHex } from "./color.ts";

export type MenuTint = { accent: string; wash: string };

export type Oklch = { l: number; c: number; h: number };

export const MENU_INK_CONTRAST = 4.5;

export const MENU_SURFACES = { light: ["#FFFFFF", "#D1D1D6"], dark: ["#1C1C1E", "#48484A"] } as const;

export const MENU_TINT_BAND = {
  light: { accent: { lightness: [0.42, 0.55], chroma: 0.14 }, wash: { lightness: 0.93, chroma: 0.05, alpha: 0.6 } },
  dark: { accent: { lightness: [0.8, 0.88], chroma: 0.1 }, wash: { lightness: 0.3, chroma: 0.035, alpha: 0.65 } },
} as const;

const LIGHTNESS_STEP = 0.01;
const CHROMA_STEP = 0.004;
const GAMUT_SLACK = 1e-4;

export function toOklch(color: string): Oklch {
  const [r, g, b] = parseColor(color);
  const [l, a, bb] = oklab({ r: r / 255, g: g / 255, b: b / 255, a: 1 });
  return { l, c: Math.hypot(a, bb), h: Math.atan2(bb, a) };
}

export function fromOklch({ l, c, h }: Oklch): string {
  for (let chroma = c; chroma > 0; chroma -= CHROMA_STEP) {
    const rgb = fromOklab([l, chroma * Math.cos(h), chroma * Math.sin(h)]);
    if (rgb.every((channel) => channel >= -GAMUT_SLACK && channel <= 1 + GAMUT_SLACK)) return colorHex({ r: rgb[0], g: rgb[1], b: rgb[2], a: 1 });
  }
  const [r, g, b] = fromOklab([l, 0, 0]);
  return colorHex({ r, g, b, a: 1 });
}

const clamp = (value: number, [low, high]: readonly [number, number]) => Math.min(high, Math.max(low, value));

const weakestContrast = (ink: string, dark: boolean) => Math.min(...MENU_SURFACES[dark ? "dark" : "light"].map((surface) => contrastBetween(surface, ink)));

function readableAccent(space: Oklch, dark: boolean): string {
  const band = MENU_TINT_BAND[dark ? "dark" : "light"].accent;
  const chroma = Math.min(space.c, band.chroma);
  let lightness = clamp(space.l, band.lightness);
  let accent = fromOklch({ l: lightness, c: chroma, h: space.h });
  while (weakestContrast(accent, dark) < MENU_INK_CONTRAST && lightness > 0 && lightness < 1) {
    lightness += dark ? LIGHTNESS_STEP : -LIGHTNESS_STEP;
    accent = fromOklch({ l: lightness, c: chroma, h: space.h });
  }
  return accent;
}

function washOf(space: Oklch, dark: boolean): string {
  const band = MENU_TINT_BAND[dark ? "dark" : "light"].wash;
  const solid = fromOklch({ l: band.lightness, c: Math.min(space.c, band.chroma), h: space.h });
  return `${solid}${toHex([band.alpha * 255]).slice(1)}`;
}

export const spaceWash = (space: string, dark: boolean) => washOf(toOklch(space), dark);

export function menuTint(space: string, dark: boolean): MenuTint {
  const color = toOklch(space);
  return { accent: readableAccent(color, dark), wash: washOf(color, dark) };
}

export const plusMenuSpace = (on: boolean, incognito: boolean, space: string): string | null => (on && !incognito ? space : null);
