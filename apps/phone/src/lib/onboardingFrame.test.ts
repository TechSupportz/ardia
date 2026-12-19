import assert from "node:assert/strict";
import test from "node:test";
import { ONBOARDING_MAX_WIDTH, ONBOARDING_MIN_WIDTH, onboardingContentWidth } from "./onboardingFrame.ts";

test("onboarding content fits narrow split windows, fills phones, and caps at 640 dp on foldables and tablets", () => {
  assert.equal(onboardingContentWidth(280, 0, 0), 280);
  assert.equal(onboardingContentWidth(ONBOARDING_MIN_WIDTH, 0, 0), ONBOARDING_MIN_WIDTH);
  assert.equal(onboardingContentWidth(412, 0, 0), 412);
  assert.equal(onboardingContentWidth(830, 0, 0), ONBOARDING_MAX_WIDTH);
  assert.equal(onboardingContentWidth(1280, 24, 24), ONBOARDING_MAX_WIDTH);
});
