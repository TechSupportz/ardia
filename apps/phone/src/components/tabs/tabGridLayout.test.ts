import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { tabGridCloseCenter, tabGridCloseSlotFor, tabGridCorner, tabGridLayout } from "./tabGridSlot.ts";

describe("tabGridCloseSlotFor", () => {
  it("keeps spacing non-negative for both iOS (44) and Android (48) hit targets", () => {
    const ios = tabGridCloseSlotFor(44);
    assert.equal(ios.side, 44);
    assert.equal(ios.reach, 7);
    assert.equal(ios.cellSpacing, 1);
    assert.equal(ios.rowSpacing, 11);
    assert.equal(ios.topPadding, 7);

    const android = tabGridCloseSlotFor(48);
    assert.equal(android.side, 48);
    assert.equal(android.reach, 9);
    assert.equal(android.cellSpacing, 0);
    assert.equal(android.rowSpacing, 9);
    assert.equal(android.topPadding, 5);
  });
});

describe("concentric tiles", () => {
  it("rounds a tile by the display corner less the grid edge, so the outer tiles sit concentric with the screen", () => {
    assert.equal(tabGridCorner(55, tabGridLayout.edge), 31);
    assert.equal(tabGridCorner(10, tabGridLayout.edge), 0);
  });

  it("keeps portrait concentricity while clamping extreme short landscape tiles so the radius never exceeds half the tile", () => {
    assert.equal(tabGridCorner(55, tabGridLayout.edge, 165, 358), 31);
    assert.equal(tabGridCorner(55, tabGridLayout.edge, 157, 72), 31);
    assert.equal(tabGridCorner(55, tabGridLayout.edge, 157, 48), 24);
    assert.equal(tabGridCorner(55, tabGridLayout.edge, 40, 200), 20);
  });

  it("centres the close plate on the tile corner's own centre, and keeps it on the tile when the corner is tiny", () => {
    assert.equal(tabGridCloseCenter(31, tabGridLayout.closePlate), 31);
    assert.equal(tabGridCloseCenter(4, tabGridLayout.closePlate), tabGridLayout.closePlate / 2 + tabGridLayout.closeInsetLeast);
  });
});
