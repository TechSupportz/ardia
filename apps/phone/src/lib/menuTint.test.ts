import assert from "node:assert/strict";
import { test } from "node:test";
import { contrastBetween, parseColor } from "./color.ts";
import { MENU_INK_CONTRAST, MENU_SURFACES, MENU_TINT_BAND, menuTint, plusMenuSpace, toOklch } from "./menuTint.ts";

const EXTREMES = { yellow: "#FFD60A", nearWhite: "#F7F5F0", black: "#000000", neonGreen: "#39FF14", blue: "#0A84FF", grey: "#8E8E93", white: "#FFFFFF", magenta: "#FF00FF", deepNavy: "#0B1026", brown: "#5C3A1E" };

const sweep = (): string[] => {
  const colors: string[] = Object.values(EXTREMES);
  for (let hue = 0; hue < 360; hue += 15) {
    for (const [s, l] of [[1, 0.5], [0.6, 0.2], [0.9, 0.85], [0.15, 0.5]] as const) {
      const c = (1 - Math.abs(2 * l - 1)) * s;
      const x = c * (1 - Math.abs(((hue / 60) % 2) - 1));
      const m = l - c / 2;
      const [r, g, b] = hue < 60 ? [c, x, 0] : hue < 120 ? [x, c, 0] : hue < 180 ? [0, c, x] : hue < 240 ? [0, x, c] : hue < 300 ? [x, 0, c] : [c, 0, x];
      colors.push(`#${[r, g, b].map((v) => Math.round((v + m) * 255).toString(16).padStart(2, "0")).join("")}`);
    }
  }
  return colors;
};

const opaque = (color: string) => color.slice(0, 7);

test("the menu accent clears 4.5:1 on the menu's lightest and darkest surface for every Space color, in light and dark", () => {
  for (const space of sweep()) {
    for (const dark of [false, true]) {
      const { accent } = menuTint(space, dark);
      for (const surface of MENU_SURFACES[dark ? "dark" : "light"]) assert.ok(contrastBetween(surface, accent) >= MENU_INK_CONTRAST, `${space} ${dark ? "dark" : "light"} ${accent} on ${surface}: ${contrastBetween(surface, accent).toFixed(2)}`);
    }
  }
});

test("every Space lands in one band: accent chroma is capped, the wash is light and soft in light mode and deep and quieter in dark", () => {
  for (const space of sweep()) {
    const light = menuTint(space, false);
    const dark = menuTint(space, true);
    for (const [tint, mode] of [[light, "light"], [dark, "dark"]] as const) {
      const band = MENU_TINT_BAND[mode];
      assert.ok(toOklch(tint.accent).c <= band.accent.chroma + 0.01, `${space} ${mode} accent chroma`);
      const wash = toOklch(opaque(tint.wash));
      assert.ok(Math.abs(wash.l - band.wash.lightness) < 0.02, `${space} ${mode} wash lightness ${wash.l}`);
      assert.ok(wash.c <= band.wash.chroma + 0.01, `${space} ${mode} wash chroma ${wash.c}`);
      assert.ok(Math.abs(parseColor(tint.wash)[3] - band.wash.alpha) < 0.01);
    }
    assert.ok(toOklch(opaque(dark.wash)).l < toOklch(opaque(light.wash)).l, `${space}: the dark wash is deeper`);
    assert.ok(MENU_TINT_BAND.dark.wash.chroma < MENU_TINT_BAND.light.wash.chroma);
  }
});

test("neon, near-white, near-black and grey Spaces come out tasteful, and a grey Space stays grey", () => {
  for (const [name, space] of Object.entries(EXTREMES)) {
    for (const dark of [false, true]) {
      const accent = toOklch(menuTint(space, dark).accent);
      const band = MENU_TINT_BAND[dark ? "dark" : "light"].accent;
      assert.ok(accent.l <= band.lightness[1] + 0.005 || dark, `${name} light accent is not washed out`);
      assert.ok(accent.l >= band.lightness[0] - 0.005 || !dark, `${name} dark accent is not muddy`);
    }
  }
  assert.ok(toOklch(menuTint(EXTREMES.grey, false).accent).c < 0.02);
  assert.ok(toOklch(menuTint(EXTREMES.neonGreen, false).accent).c <= MENU_TINT_BAND.light.accent.chroma + 0.01);
});

test("the menu is untinted while the option is off and in Incognito", () => {
  assert.equal(plusMenuSpace(false, false, EXTREMES.blue), null);
  assert.equal(plusMenuSpace(true, true, EXTREMES.blue), null);
  assert.equal(plusMenuSpace(true, false, EXTREMES.blue), EXTREMES.blue);
});
