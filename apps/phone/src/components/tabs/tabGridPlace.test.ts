import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { movedOrder, tabGridContentHeight, tabGridDragEdgeSpeed, tabGridDropBefore, tabGridFaceCenter, tabGridFrameVisible, tabGridIndexAt, tabGridRowsShown, tabGridSpot, tabGridSwipeCloses, tabGridSwipeFade, type TabGridMetrics } from "./tabGridPlace.ts";

const metrics: TabGridMetrics = { columns: 2, columnWidth: 170, columnSpacing: 14, side: 24, topPadding: 7, bottomInset: 100, headerHeight: 44, headerGap: 1, faceHeight: 370, rowSpacing: 11 };
const stride = 44 + 1 + 370 + 11;

describe("tab grid places", () => {
  it("lays tiles out in rows, left to right, the way the old wrapping layout did", () => {
    assert.deepEqual(tabGridSpot(0, metrics), { x: 24, y: 7 });
    assert.deepEqual(tabGridSpot(1, metrics), { x: 24 + 170 + 14, y: 7 });
    assert.deepEqual(tabGridSpot(2, metrics), { x: 24, y: 7 + stride });
    assert.equal(tabGridContentHeight(3, metrics), 7 + 2 * (44 + 1 + 370) + 11 + 100);
    assert.equal(tabGridContentHeight(0, metrics), 7 + 100);
  });

  it("puts a face's centre below its header", () => {
    assert.deepEqual(tabGridFaceCenter(3, metrics), { x: 24 + 170 + 14 + 85, y: 7 + stride + 45 + 185 });
  });

  it("mounts the rows on screen and one screen either side, never past the ends, and clamps stale offsets after shrinking", () => {
    assert.deepEqual(tabGridRowsShown(0, 800, 100, metrics), { first: 0, last: 3 });
    assert.deepEqual(tabGridRowsShown(stride * 20, 800, 100, metrics), { first: 18, last: 23 });
    assert.deepEqual(tabGridRowsShown(stride * 60, 800, 100, metrics), { first: 46, last: 49 });
    assert.deepEqual(tabGridRowsShown(stride * 20, 800, 3, metrics), { first: 0, last: 1 });
    assert.deepEqual(tabGridRowsShown(0, 800, 0, metrics), { first: 0, last: -1 });
  });

  it("finds the slot under a point, clamped to the tiles that exist", () => {
    assert.equal(tabGridIndexAt(30, 20, 5, metrics), 0);
    assert.equal(tabGridIndexAt(300, 20, 5, metrics), 1);
    assert.equal(tabGridIndexAt(300, stride + 100, 5, metrics), 3);
    assert.equal(tabGridIndexAt(300, stride * 10, 5, metrics), 4);
    assert.equal(tabGridIndexAt(-50, -50, 5, metrics), 0);
    assert.equal(tabGridIndexAt(10, 10, 0, metrics), -1);
  });
});

describe("swiping a tile closed", () => {
  it("closes past half the tile or on a flick along the swipe, and never on a flick back", () => {
    assert.equal(tabGridSwipeCloses(-60, -900, 170), true);
    assert.equal(tabGridSwipeCloses(60, 900, 170), true);
    assert.equal(tabGridSwipeCloses(-90, 0, 170), true);
    assert.equal(tabGridSwipeCloses(-60, 0, 170), false);
    assert.equal(tabGridSwipeCloses(-150, 400, 170), false);
    assert.equal(tabGridSwipeCloses(0, -2000, 170), false);
  });

  it("fades with distance and stops fading at the floor", () => {
    assert.equal(tabGridSwipeFade(0, 170), 1);
    assert.equal(tabGridSwipeFade(-500, 170), 0.35);
  });
});

describe("moving a tile while dragging", () => {
  it("takes the item out and puts it at the target slot", () => {
    assert.deepEqual(movedOrder(["a", "b", "c", "d"], 0, 2), ["b", "c", "a", "d"]);
    assert.deepEqual(movedOrder(["a", "b", "c", "d"], 3, 0), ["d", "a", "b", "c"]);
    assert.deepEqual(movedOrder(["a", "b"], 5, 0), ["a", "b"]);
  });

  it("maps a drop slot to the tab id it lands before, or null at the end", () => {
    assert.equal(tabGridDropBefore(["a", "b", "c", "d"], "a", 2), "d");
    assert.equal(tabGridDropBefore(["a", "b", "c", "d"], "a", 3), null);
    assert.equal(tabGridDropBefore(["a", "b", "c", "d"], "d", 0), "a");
    assert.equal(tabGridDropBefore(["a"], "a", 0), null);
    assert.equal(tabGridDropBefore(["a", "b", "c"], "a", 99), null);
    assert.equal(tabGridDropBefore(["a", "b", "c"], "c", -5), "a");
  });

  it("auto-scrolls near the top and bottom viewport edges and stops in the middle", () => {
    assert.equal(tabGridDragEdgeSpeed(200, 180, 600, 72, 14), -14);
    assert.equal(tabGridDragEdgeSpeed(450, 180, 600, 72, 14), 0);
    assert.equal(tabGridDragEdgeSpeed(750, 180, 600, 72, 14), 14);
  });

  it("reports whether a tile frame intersects the screen before zooming", () => {
    assert.equal(tabGridFrameVisible({ centerY: 400, height: 300 }, 852), true);
    assert.equal(tabGridFrameVisible({ centerY: -100, height: 300 }, 852), true);
    assert.equal(tabGridFrameVisible({ centerY: 950, height: 300 }, 852), true);
    assert.equal(tabGridFrameVisible({ centerY: -200, height: 300 }, 852), false);
    assert.equal(tabGridFrameVisible({ centerY: 1100, height: 300 }, 852), false);
  });
});
