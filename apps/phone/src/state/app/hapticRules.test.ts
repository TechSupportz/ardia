import assert from "node:assert/strict";
import { readdirSync, readFileSync } from "node:fs";
import { join, relative } from "node:path";
import test from "node:test";
import { admitsHaptic, LEGACY_HAPTICS, type HapticClock } from "./hapticRules.ts";

test("a flick across forty rows ticks at most once every 35 ms, and a pause lets the next one through", () => {
  const clock: HapticClock = {};
  const fired = Array.from({ length: 40 }, (_, row) => admitsHaptic(clock, "detent", 1000 + row * 8)).filter(Boolean).length;
  assert.equal(fired, 8);
  assert.equal(admitsHaptic(clock, "detent", 1000 + 39 * 8 + 35), true);
});

test("each event keeps its own spacing, so a land right after a detent still lands", () => {
  const clock: HapticClock = {};
  assert.equal(admitsHaptic(clock, "detent", 500), true);
  assert.equal(admitsHaptic(clock, "land", 505), true);
  assert.equal(admitsHaptic(clock, "land", 560), false);
  assert.equal(admitsHaptic(clock, "land", 585), true);
});

test("a clock that steps backwards never silences haptics", () => {
  const clock: HapticClock = { lift: 10_000 };
  assert.equal(admitsHaptic(clock, "lift", 2_000), true);
  assert.equal(admitsHaptic(clock, "lift", 2_010), false);
});

test("old names keep working for code that has not moved yet: bar presses are silent and the rest map to what they meant", () => {
  assert.equal(LEGACY_HAPTICS.barPress, null);
  assert.equal(LEGACY_HAPTICS.tick, "detent");
  assert.equal(LEGACY_HAPTICS.selection, "detent");
  assert.equal(LEGACY_HAPTICS.tabLanded, "land");
  assert.equal(LEGACY_HAPTICS.confirm, "land");
  assert.equal(LEGACY_HAPTICS.press, "lift");
  assert.equal(LEGACY_HAPTICS.warning, "warning");
});

const SRC = new URL("../..", import.meta.url).pathname;

function sources(dir: string): string[] {
  return readdirSync(dir, { withFileTypes: true }).flatMap((entry) => {
    const path = join(dir, entry.name);
    if (entry.isDirectory()) return sources(path);
    return /\.tsx?$/.test(entry.name) && !entry.name.includes(".test.") ? [path] : [];
  });
}

test("every haptic goes through the prepared native module: nothing imports expo-haptics", () => {
  const importers = sources(SRC)
    .filter((path) => /from "expo-haptics"/.test(readFileSync(path, "utf8")))
    .map((path) => relative(SRC, path));
  assert.deepEqual(importers, []);
});
