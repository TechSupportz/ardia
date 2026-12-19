import assert from "node:assert/strict";
import test from "node:test";
import { splitPressStyle } from "./pressStyleSplit.ts";

test("where a button sits stays on the touch target, and how it looks moves to the face that dims and scales", () => {
  const { place, face } = splitPressStyle({ position: "absolute", top: 4, right: 8, marginHorizontal: 12, padding: 10, borderRadius: 12, backgroundColor: "red", width: 44, height: 44 });
  assert.deepEqual(place, { position: "absolute", top: 4, right: 8, marginHorizontal: 12 });
  assert.deepEqual(face, { padding: 10, borderRadius: 12, backgroundColor: "red", width: 44, height: 44 });
});

test("a button that fills its row keeps filling it: flex goes to the target and the face grows inside it", () => {
  const { place, face } = splitPressStyle({ flex: 1, alignItems: "center" });
  assert.deepEqual(place, { flex: 1 });
  assert.deepEqual(face, { flexGrow: 1, alignItems: "center" });
});

test("a percentage size is measured against the parent by the target, and the face fills the target", () => {
  const { place, face } = splitPressStyle({ width: "50%", height: 60 });
  assert.deepEqual(place, { width: "50%" });
  assert.deepEqual(face, { width: "100%", height: 60 });
});

test("no style gives two empty halves", () => {
  assert.deepEqual(splitPressStyle(undefined), { place: {}, face: {} });
});
