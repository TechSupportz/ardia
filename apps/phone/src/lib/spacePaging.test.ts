import assert from "node:assert/strict";
import test from "node:test";
import { releaseSpaceDrag, spaceNeighbourShown, spacePageOffset, spacePageTarget, spaceShiftAfterEntering, spaceSwipeSlides } from "./spacePaging.ts";

const width = 400;

test("a horizontal bar release selects the adjacent Space by distance or velocity", () => {
  assert.equal(spacePageTarget(-240, 0, 1, 3, width), 2);
  assert.equal(spacePageTarget(240, 0, 1, 3, width), 0);
  assert.equal(spacePageTarget(-70, -800, 1, 3, width), 2);
  assert.equal(spacePageTarget(70, 800, 1, 3, width), 0);
  assert.equal(spacePageTarget(-70, 20, 1, 3, width), 1);
  assert.equal(spacePageTarget(-1_000, -4_000, 0, 4, width), 1);
});

test("the drag cannot reveal space outside the first, last or only page", () => {
  assert.equal(spacePageOffset(500, 0, 3, width), 0);
  assert.equal(spacePageOffset(-500, 2, 3, width), 0);
  for (const dx of [-500, 500]) {
    assert.equal(spacePageOffset(dx, 0, 1, width), 0);
    assert.equal(spacePageTarget(dx, dx, 0, 1, width), 0);
  }
  assert.equal(spacePageOffset(500, 1, 3, width), width);
  assert.equal(spacePageOffset(-500, 1, 3, width), -width);
  assert.equal(spacePageTarget(500, 900, 0, 3, width), 0);
  assert.equal(spacePageTarget(-500, -900, 2, 3, width), 2);
});

test("a cancelled drag returns to its own Space and a later end cannot commit it", () => {
  const dragging = { value: true };
  const event = { translationX: -240, velocityX: -800 };
  assert.equal(releaseSpaceDrag(dragging, 1, 3, width), 1);
  assert.equal(dragging.value, false);
  assert.equal(releaseSpaceDrag(dragging, 1, 3, width, event), null);

  dragging.value = true;
  assert.equal(releaseSpaceDrag(dragging, 1, 3, width, event), 2);
  assert.equal(dragging.value, false);
  assert.equal(releaseSpaceDrag(dragging, 1, 3, width), null);
});

test("the sliding deck reanchors the new Space within the same page bounds", () => {
  assert.equal(spaceNeighbourShown(-100, width, 1), 0.25);
  assert.equal(spaceNeighbourShown(-100, width, -1), 0);
  assert.equal(spaceNeighbourShown(800, width, -1), 1);
  assert.equal(spaceShiftAfterEntering(-100, width, 1, 2), 300);
  assert.equal(spaceShiftAfterEntering(100, width, 1, 0), -300);
  assert.equal(spaceShiftAfterEntering(-500, width, 1, 2), 0);
  assert.equal(spaceShiftAfterEntering(500, width, 1, 0), 0);
});

test("Grid and Reduce Motion switch on release without slide travel", () => {
  for (const [grid, reduceMotion, slides] of [[false, false, true], [true, false, false], [false, true, false], [true, true, false]] as const) {
    assert.equal(spaceSwipeSlides(grid, reduceMotion), slides);
    assert.equal(releaseSpaceDrag({ value: true }, 0, 2, width, { translationX: -250, velocityX: 0 }), 1);
  }
});
