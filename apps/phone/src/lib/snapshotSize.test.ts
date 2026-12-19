import assert from "node:assert/strict";
import test from "node:test";
import { snapshotMaxWidth } from "./snapshotSize.ts";

test("Android snapshots scale to the tablet card width in physical pixels within bounds", () => {
  assert.equal(snapshotMaxWidth(390, 2, "android"), 600);
  assert.equal(snapshotMaxWidth(412, 2.625, "android"), 757);
  assert.equal(snapshotMaxWidth(800, 2, "android"), 1120);
  assert.equal(snapshotMaxWidth(1280, 2, "android"), 1792);
  assert.equal(snapshotMaxWidth(1600, 2.5, "android"), 1800);
});

test("iOS snapshots stay at the phone baseline and scale in points on iPad", () => {
  assert.equal(snapshotMaxWidth(393, 3, "ios"), 600);
  assert.equal(snapshotMaxWidth(1024, 2, "ios"), 717);
  assert.equal(snapshotMaxWidth(1366, 2, "ios"), 956);
});

test("invalid window dimensions fall back to the minimum snapshot width", () => {
  assert.equal(snapshotMaxWidth(0, 2, "android"), 600);
  assert.equal(snapshotMaxWidth(Number.NaN, 2, "android"), 600);
  assert.equal(snapshotMaxWidth(1280, 0, "android"), 896);
});
