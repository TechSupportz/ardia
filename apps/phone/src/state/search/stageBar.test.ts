import assert from "node:assert/strict";
import { test } from "node:test";
import { barUsesSystemGlass } from "../../components/browsing/barGlassRules.ts";
import { BACKDROP_TAP_SLOP, backdropTapCloses, barCentreShown, DECK_PLUS_MORPH_IDS, hasStageBarPill, reportBarPill, SEARCH_ANCHOR_ID, SEARCH_DECK_PLUS_ANCHOR_ID, SEARCH_DECK_PLUS_FACE_ID, SEARCH_FACE_ID, SEARCH_PLUS_ANCHOR_ID, SEARCH_PLUS_FACE_ID, SEARCH_START_PLUS_ANCHOR_ID, SEARCH_START_PLUS_FACE_ID, stageAnchorIds, stageExit, stageLeadMaterial, stageOpened, stagePanelSystemGlass, stagePresented, stageSettled, stageSourceHasPill, START_PLUS_MORPH_IDS, useStageBar } from "./stageBar.ts";

test("a tap on the backdrop closes search, and a drag past the slop does not", () => {
  assert.equal(backdropTapCloses(0), true);
  assert.equal(backdropTapCloses(BACKDROP_TAP_SLOP), true);
  assert.equal(backdropTapCloses(BACKDROP_TAP_SLOP + 1), false);
});

test("a backdrop tap with typed text cancels and folds back into its control", () => {
  assert.equal(stageExit("cancelled", true), "morph");
  assert.equal(stageExit("cancelled", false), "drop");
});

test("each open grows out of, and folds back into, the control that opened it", () => {
  assert.deepEqual(stageAnchorIds("plus"), { anchor: SEARCH_PLUS_ANCHOR_ID, face: SEARCH_PLUS_FACE_ID });
  assert.deepEqual(stageAnchorIds("address"), { anchor: SEARCH_ANCHOR_ID, face: SEARCH_FACE_ID });
  assert.deepEqual(stageAnchorIds("startPlus"), { anchor: SEARCH_START_PLUS_ANCHOR_ID, face: SEARCH_START_PLUS_FACE_ID });
  assert.deepEqual(stageAnchorIds("deckPlus"), { anchor: SEARCH_DECK_PLUS_ANCHOR_ID, face: SEARCH_DECK_PLUS_FACE_ID });
});

test("the start page + carries its own ids, so it never collides with the page bar's +", () => {
  assert.deepEqual(START_PLUS_MORPH_IDS, stageAnchorIds("startPlus"));
  assert.notEqual(START_PLUS_MORPH_IDS.anchor, stageAnchorIds("plus").anchor);
  assert.notEqual(START_PLUS_MORPH_IDS.face, stageAnchorIds("plus").face);
});

test("the deck + carries its own ids, so neither anchors nor faces collide across controls", () => {
  assert.deepEqual(DECK_PLUS_MORPH_IDS, stageAnchorIds("deckPlus"));
  const all = (["address", "plus", "startPlus", "deckPlus"] as const).map((from) => stageAnchorIds(from));
  assert.equal(new Set(all.map((ids) => ids.anchor)).size, 4);
  assert.equal(new Set(all.map((ids) => ids.face)).size, 4);
});

test("the anchor stays hidden while its panel is up and while it folds back in", () => {
  const bar = { onScreen: true, presented: true, morphs: true };
  assert.equal(barCentreShown(true, "cancelled", { ...bar, presented: false }), true);
  assert.equal(barCentreShown(true, "cancelled", bar), false);
  assert.equal(barCentreShown(false, "cancelled", bar), false);
  assert.equal(barCentreShown(false, "submitted", bar), true);
  assert.equal(barCentreShown(false, "cancelled", { ...bar, onScreen: false }), true);
});

test("the travelling shape is glass only when the docked field draws system glass", () => {
  const standardGlass = barUsesSystemGlass(true, "redesigned", "glass", 0.5);
  assert.equal(stagePanelSystemGlass(false, true, standardGlass), true);
  assert.equal(stageLeadMaterial(false, stagePanelSystemGlass(false, true, standardGlass), "frost"), "glass");

  for (const clarity of [0, 0.25, 0.75, 1]) {
    const customClarity = barUsesSystemGlass(true, "redesigned", "glass", clarity);
    assert.equal(stagePanelSystemGlass(false, true, customClarity), false);
    assert.equal(stageLeadMaterial(false, stagePanelSystemGlass(false, true, customClarity), "frost"), "frost");
  }

  const classic = barUsesSystemGlass(true, "redesigned", "classic", 0.5);
  assert.equal(stagePanelSystemGlass(true, true, classic), false);
  assert.equal(stageLeadMaterial(true, stagePanelSystemGlass(true, true, classic), "solid"), "solid");
  assert.equal(stageLeadMaterial(true, true, "frost"), "solid");

  const material = barUsesSystemGlass(true, "material", "glass", 0.5);
  assert.equal(stagePanelSystemGlass(false, true, material), false);
  assert.equal(stageLeadMaterial(false, stagePanelSystemGlass(false, true, material), "frost"), "frost");

  const android = barUsesSystemGlass(false, "redesigned", "glass", 0.5);
  assert.equal(stagePanelSystemGlass(false, true, android), false);
  assert.equal(stageLeadMaterial(false, stagePanelSystemGlass(false, true, android), "frost"), "frost");
});

test("stage bar state scopes reported pills per source across deck, start and page bars", () => {
  useStageBar.setState({ onScreen: false, presented: false, morphs: false, landed: false, pills: { address: 0, plus: 0, startPlus: 0, deckPlus: 0 }, from: "address" });
  const releaseDeck = reportBarPill("deckPlus");
  assert.equal(useStageBar.getState().pills.deckPlus, 1);
  assert.equal(hasStageBarPill("deckPlus"), true);
  assert.equal(hasStageBarPill("address"), false);
  assert.equal(hasStageBarPill("plus"), false);
  assert.equal(hasStageBarPill("startPlus"), false);

  stageOpened("deckPlus");
  assert.equal(useStageBar.getState().from, "deckPlus");
  assert.equal(useStageBar.getState().onScreen, true);
  assert.equal(useStageBar.getState().presented, false);
  stagePresented();
  assert.equal(useStageBar.getState().presented, true);
  stageSettled(true);
  assert.equal(useStageBar.getState().onScreen, false);
  assert.equal(useStageBar.getState().presented, false);
  assert.equal(useStageBar.getState().landed, true);

  const releaseStart = reportBarPill("startPlus");
  assert.equal(stageSourceHasPill(useStageBar.getState().pills, "startPlus"), true);
  assert.equal(stageSourceHasPill(useStageBar.getState().pills, "address"), false);
  stageOpened("startPlus");
  assert.equal(useStageBar.getState().from, "startPlus");
  assert.equal(useStageBar.getState().landed, false);

  const releasePage = reportBarPill("address", "plus");
  assert.equal(hasStageBarPill("address"), true);
  assert.equal(hasStageBarPill("plus"), true);
  releasePage();
  assert.equal(hasStageBarPill("address"), false);
  assert.equal(hasStageBarPill("plus"), false);

  const releaseDeckOther = reportBarPill("deckPlus");
  releaseDeck();
  releaseDeck();
  assert.equal(useStageBar.getState().pills.deckPlus, 1);
  releaseDeckOther();
  assert.equal(useStageBar.getState().pills.deckPlus, 0);
  releaseStart();
  assert.equal(useStageBar.getState().pills.startPlus, 0);
  stageSettled(false);
});
