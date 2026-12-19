import assert from "node:assert/strict";
import test from "node:test";
import { draggedSetting } from "./draggedSetting.ts";

function stored(initial: number) {
  let value = initial;
  const saves: number[] = [];
  const shown: number[] = [];
  const store = {
    read: () => value,
    show: (next: number) => {
      value = next;
      shown.push(next);
    },
    save: (next: number) => {
      value = next;
      saves.push(next);
    },
  };
  return { store, saves, shown, value: () => value };
}

const clamp = (value: number) => Math.min(Math.max(Math.round(value), 0), 30);

test("dragging a slider shows every step live and writes the store once, on release", () => {
  const { store, saves, shown, value } = stored(12);
  const radius = draggedSetting(store, clamp);
  radius.begin();
  for (const step of [13, 14, 15, 16, 40]) radius.change(step);
  assert.deepEqual(shown, [13, 14, 15, 16, 30]);
  assert.deepEqual(saves, []);
  radius.settle();
  assert.deepEqual(saves, [30]);
  assert.equal(value(), 30);
});

test("a drag that ends where it began writes nothing", () => {
  const { store, saves } = stored(12);
  const radius = draggedSetting(store, clamp);
  radius.begin();
  radius.change(20);
  radius.change(12);
  radius.settle();
  assert.deepEqual(saves, []);
});

test("a change outside a drag, from a tap or VoiceOver, saves at once, and settling twice saves once", () => {
  const { store, saves } = stored(12);
  const radius = draggedSetting(store, clamp);
  radius.change(18);
  assert.deepEqual(saves, [18]);
  radius.begin();
  radius.change(19);
  radius.settle();
  radius.settle();
  assert.deepEqual(saves, [18, 19]);
});
