import assert from "node:assert/strict";
import test from "node:test";
import { heldSwitchValue } from "./heldSwitchRules.ts";

test("a flipped switch shows its new side until the page's own value catches up, then follows the page", () => {
  assert.equal(heldSwitchValue(false, null), false);
  assert.equal(heldSwitchValue(false, { from: false, to: true }), true);
  assert.equal(heldSwitchValue(true, { from: false, to: true }), true);
  assert.equal(heldSwitchValue(true, { from: true, to: false }), false);
  assert.equal(heldSwitchValue(false, { from: true, to: false }), false);
});
