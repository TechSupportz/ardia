import assert from "node:assert/strict";
import test from "node:test";
import { androidSheetLayout, centeredSheetFrame, expandingSheetFrame, sheetSideInsets } from "./sheetFrame.ts";

test("the Glass search sheet uses its normal phone gutters and caps tablet width within asymmetric safe insets", () => {
  assert.deepEqual(centeredSheetFrame(400, 8, 8), { left: 8, width: 384 });
  assert.deepEqual(centeredSheetFrame(1200, 40 + 8, 8), { left: 300, width: 640 });
});

test("Android bottom sheets gain their design's gutters from 600 dp and stay capped on larger windows", () => {
  assert.deepEqual(androidSheetLayout(599, 0, 0), { docked: false, compactFrame: { left: 0, width: 599 } });
  assert.deepEqual(androidSheetLayout(600, 0, 0), { docked: true, compactFrame: { left: 16, width: 568 } });
  assert.deepEqual(androidSheetLayout(600, 0, 0, 8), { docked: true, compactFrame: { left: 8, width: 584 } });
  const material = androidSheetLayout(1200, 32, 0);
  const glass = androidSheetLayout(1200, 32, 0, 8);
  assert.deepEqual(material, { docked: true, compactFrame: { left: 296, width: 640 } });
  assert.deepEqual(glass, material);
  assert.deepEqual(sheetSideInsets(1200, glass.compactFrame), { left: 296, right: 264 });
});

test("Material sheets retain their full-width expansion in compact windows", () => {
  const { docked, compactFrame } = androidSheetLayout(400, 20, 0);
  assert.equal(docked, false);
  assert.deepEqual(expandingSheetFrame(compactFrame, 400, 0), { left: 20, width: 380 });
  assert.deepEqual(expandingSheetFrame(compactFrame, 400, 0.5), { left: 10, width: 390 });
  assert.deepEqual(expandingSheetFrame(compactFrame, 400, 1), { left: 0, width: 400 });
});
